create table if not exists private.business_member_payment_pins (
 business_id uuid not null references public.businesses(id) on delete cascade, user_id uuid not null references auth.users(id) on delete cascade, pin_hash text not null,
 failed_attempts smallint not null default 0 check(failed_attempts between 0 and 5),
 locked_until timestamptz, activated_at timestamptz not null default now(),
 revoked_at timestamptz, created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), primary key(business_id,user_id)
);
alter table private.business_member_payment_pins enable row level security;
revoke all on private.business_member_payment_pins from anon,authenticated;
create table if not exists private.payment_security_audit_log (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 actor_user_id uuid references auth.users(id) on delete set null, subject_user_id uuid references auth.users(id) on delete set null, event_type text not null,
 metadata jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
create index if not exists payment_security_audit_business_created_idx on private.payment_security_audit_log(business_id,created_at desc);
alter table private.payment_security_audit_log enable row level security;
revoke all on private.payment_security_audit_log from anon,authenticated;
create or replace function private.reject_payment_audit_mutation() returns trigger
language plpgsql set search_path='' as $$ begin
 raise exception 'Payment security audit events are append-only' using errcode='42501';
end; $$;
drop trigger if exists payment_security_audit_immutable on private.payment_security_audit_log;
create trigger payment_security_audit_immutable before update or delete on private.payment_security_audit_log
for each row execute function private.reject_payment_audit_mutation();
insert into public.access_permissions(permission_key,category,description) values
 ('payments.authorise','Payments','Authorise salary payment actions after payroll approval.'),
 ('payments.manage_access','Payments','Manage delegated payment access and payment PIN status.'),
 ('payments.view_risk','Payments','View payment risk and security information.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;
create or replace function public.set_my_business_payment_pin(p_business_id uuid,p_pin text,p_confirm_pin text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 if not (public.is_business_owner(p_business_id) or private.user_has_business_permission(p_business_id,v_user,'payments.authorise',null,null)
  or private.user_has_business_permission(p_business_id,v_user,'payroll.record_payment',null,null)) then
  raise exception 'Payment authorisation access is required before setting a payment PIN' using errcode='42501'; end if;
 if p_pin is null or p_confirm_pin is null or p_pin !~ '^[0-9]{6}$' or p_pin<>p_confirm_pin then
  raise exception 'Enter and confirm the same six-digit PIN' using errcode='22023'; end if;
 if p_pin in ('000000','111111','123456','654321','121212','112233','222222','333333','444444','555555','666666','777777','888888','999999') then
  raise exception 'Choose a less predictable six-digit PIN' using errcode='22023'; end if;
 insert into private.business_member_payment_pins(business_id,user_id,pin_hash,failed_attempts,locked_until,activated_at,revoked_at,updated_at)
 values(p_business_id,v_user,extensions.crypt(p_pin,extensions.gen_salt('bf',12)),0,null,now(),null,now())
 on conflict(business_id,user_id) do update set pin_hash=excluded.pin_hash,failed_attempts=0,locked_until=null,activated_at=now(),revoked_at=null,updated_at=now();
 insert into private.payment_security_audit_log(business_id,actor_user_id,subject_user_id,event_type)
 values(p_business_id,v_user,v_user,'personnel_pin_activated');
 return jsonb_build_object('configured',true,'active',true);
end; $$;
create or replace function public.get_my_business_payment_pin_status(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_pin private.business_member_payment_pins%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 select * into v_pin from private.business_member_payment_pins where business_id=p_business_id and user_id=v_user;
 return jsonb_build_object('configured',found and v_pin.revoked_at is null,'active',found and v_pin.revoked_at is null);
end; $$;
create or replace function public.verify_my_business_payment_pin(p_business_id uuid,p_pin text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_row private.business_member_payment_pins%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 if not (public.is_business_owner(p_business_id) or private.user_has_business_permission(p_business_id,v_user,'payments.authorise',null,null)
  or private.user_has_business_permission(p_business_id,v_user,'payroll.record_payment',null,null)) then
  raise exception 'Payment authorisation access is not active' using errcode='42501'; end if;
 select * into v_row from private.business_member_payment_pins where business_id=p_business_id and user_id=v_user for update;
 if not found or v_row.revoked_at is not null then raise exception 'Set up your payment PIN before continuing' using errcode='42501'; end if;
 if v_row.locked_until is not null and v_row.locked_until>now() then raise exception 'Payment PIN is temporarily locked. Try again later.' using errcode='42501'; end if;
 if p_pin is null or p_pin !~ '^[0-9]{6}$' or extensions.crypt(p_pin,v_row.pin_hash)<>v_row.pin_hash then
  update private.business_member_payment_pins set failed_attempts=least(failed_attempts+1,5),
   locked_until=case when failed_attempts+1>=5 then now()+interval '15 minutes' else locked_until end,updated_at=now()
   where business_id=p_business_id and user_id=v_user;
  insert into private.payment_security_audit_log(business_id,actor_user_id,subject_user_id,event_type,metadata)
  values(p_business_id,v_user,v_user,'personnel_pin_failed',jsonb_build_object('lock_threshold_reached',v_row.failed_attempts+1>=5));
  return jsonb_build_object('verified',false,'message','The payment PIN is incorrect.');
 end if;
 update private.business_member_payment_pins set failed_attempts=0,locked_until=null,updated_at=now()
  where business_id=p_business_id and user_id=v_user;
 return jsonb_build_object('verified',true);
end; $$;
create or replace function public.get_business_payment_access(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_owner uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select user_id into v_owner from public.business_members where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null or v_owner<>v_user then raise exception 'Only the business owner can view personnel payment access' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('user_id',bm.user_id,
  'display_name',coalesce(nullif(btrim(bm.display_name),''),nullif(btrim(pr.full_name),''),'Team member'),
  'role',bm.role,'payment_authorisation_allowed',(private.user_has_business_permission(p_business_id,bm.user_id,'payments.authorise',null,null)
   or private.user_has_business_permission(p_business_id,bm.user_id,'payroll.record_payment',null,null)),
  'pin_active',(pin.user_id is not null and pin.revoked_at is null),'pin_activated_at',pin.activated_at) order by bm.created_at)
  from public.business_members bm left join public.profiles pr on pr.id=bm.user_id
  left join private.business_member_payment_pins pin on pin.business_id=bm.business_id and pin.user_id=bm.user_id
  where bm.business_id=p_business_id and bm.role<>'owner'),'[]'::jsonb);
end; $$;
create or replace function public.revoke_business_member_payment_pin(p_business_id uuid,p_user_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_auth_time bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Only the business owner can revoke payment access' using errcode='42501'; end if;
 v_auth_time:=nullif(auth.jwt()->>'auth_time','')::bigint;
 if v_auth_time is null or to_timestamp(v_auth_time)<now()-interval '5 minutes' then raise exception 'Fresh owner authentication is required. Sign in again before this sensitive action.' using errcode='42501'; end if;
 if p_user_id is null or p_user_id=v_user then raise exception 'Choose a team member to revoke' using errcode='22023'; end if;
 if length(btrim(coalesce(p_reason,'')))<8 then raise exception 'Provide a reason of at least 8 characters' using errcode='22023'; end if;
 update private.business_member_payment_pins set revoked_at=now(),updated_at=now()
  where business_id=p_business_id and user_id=p_user_id and revoked_at is null;
 insert into private.payment_security_audit_log(business_id,actor_user_id,subject_user_id,event_type,metadata)
 values(p_business_id,v_user,p_user_id,'personnel_payment_pin_revoked',jsonb_build_object('reason',btrim(p_reason)));
 return jsonb_build_object('revoked',true);
end; $$;
create or replace function public.get_business_payment_access(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_owner uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select user_id into v_owner from public.business_members where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null or v_owner<>v_user then raise exception 'Only the business owner can view personnel payment access' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('user_id',bm.user_id,'display_name',coalesce(nullif(btrim(bm.display_name),''),nullif(btrim(pr.full_name),''),'Team member'),
  'role',bm.role,'payment_authorisation_allowed',(private.user_has_business_permission(p_business_id,bm.user_id,'payments.authorise',null,null) or private.user_has_business_permission(p_business_id,bm.user_id,'payroll.record_payment',null,null)),
  'pin_active',(pin.user_id is not null and pin.revoked_at is null),'pin_activated_at',pin.activated_at) order by bm.created_at)
  from public.business_members bm left join public.profiles pr on pr.id=bm.user_id
  left join private.business_member_payment_pins pin on pin.business_id=bm.business_id and pin.user_id=bm.user_id
  where bm.business_id=p_business_id and bm.role<>'owner'),'[]'::jsonb);
end; $$;

create or replace function public.get_payment_security_events(p_business_id uuid,p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Only the business owner can view Risk & Security' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'event_type',e.event_type,'actor_user_id',e.actor_user_id,
  'subject_user_id',e.subject_user_id,'metadata',e.metadata,'created_at',e.created_at) order by e.created_at desc)
  from (select id,event_type,actor_user_id,subject_user_id,metadata,created_at from private.payment_security_audit_log
   where business_id=p_business_id order by created_at desc limit greatest(1,least(coalesce(p_limit,50),100))) e),'[]'::jsonb);
end; $$;
create or replace function public.acknowledge_payment_risk(p_business_id uuid,p_acknowledgement text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_auth_time bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Only the business owner can acknowledge payment risks' using errcode='42501'; end if;
 v_auth_time:=nullif(auth.jwt()->>'auth_time','')::bigint;
 if v_auth_time is null or to_timestamp(v_auth_time)<now()-interval '5 minutes' then
  raise exception 'Fresh owner authentication is required. Sign in again before acknowledging this risk.' using errcode='42501'; end if;
 if length(btrim(coalesce(p_acknowledgement,'')))<12 or length(p_acknowledgement)>1000 then
  raise exception 'Write an acknowledgement of at least 12 characters' using errcode='22023'; end if;
 insert into private.payment_security_audit_log(business_id,actor_user_id,event_type,metadata)
 values(p_business_id,v_user,'owner_risk_acknowledged',jsonb_build_object('acknowledgement',btrim(p_acknowledgement)));
 return jsonb_build_object('recorded',true);
end; $$;
create or replace function private.revoke_member_payment_pin_after_removal()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 update private.business_member_payment_pins set revoked_at=coalesce(revoked_at,now()),updated_at=now()
  where business_id=old.business_id and user_id=old.user_id and revoked_at is null;
 if found then
  insert into private.payment_security_audit_log(business_id,actor_user_id,subject_user_id,event_type)
  values(old.business_id,auth.uid(),old.user_id,'payment_access_revoked_member_removed');
 end if;
 return old;
end; $$;
drop trigger if exists revoke_member_payment_pin_after_removal on public.business_members;
create trigger revoke_member_payment_pin_after_removal after delete on public.business_members
for each row execute function private.revoke_member_payment_pin_after_removal();
revoke all on function public.set_my_business_payment_pin(uuid,text,text) from public,anon;
revoke all on function public.get_my_business_payment_pin_status(uuid) from public,anon;
revoke all on function public.verify_my_business_payment_pin(uuid,text) from public,anon;
revoke all on function public.get_business_payment_access(uuid) from public,anon;
revoke all on function public.revoke_business_member_payment_pin(uuid,uuid,text) from public,anon;
revoke all on function public.get_payment_security_events(uuid,integer) from public,anon;
revoke all on function public.acknowledge_payment_risk(uuid,text) from public,anon;
grant execute on function public.set_my_business_payment_pin(uuid,text,text) to authenticated;
grant execute on function public.get_my_business_payment_pin_status(uuid) to authenticated;
grant execute on function public.verify_my_business_payment_pin(uuid,text) to authenticated;
grant execute on function public.get_business_payment_access(uuid) to authenticated;
grant execute on function public.revoke_business_member_payment_pin(uuid,uuid,text) to authenticated;
grant execute on function public.get_payment_security_events(uuid,integer) to authenticated;
grant execute on function public.acknowledge_payment_risk(uuid,text) to authenticated;
