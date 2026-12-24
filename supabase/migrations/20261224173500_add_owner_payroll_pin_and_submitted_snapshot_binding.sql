-- Secure owner payroll PIN and bind approvals to the exact submitted payroll snapshot.
create table if not exists private.business_payroll_approval_pins (
  business_id uuid primary key references public.businesses(id) on delete cascade,
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  pin_hash text not null,
  failed_attempts smallint not null default 0 check (failed_attempts between 0 and 5),
  locked_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table private.business_payroll_approval_pins enable row level security;
revoke all on private.business_payroll_approval_pins from public,anon,authenticated,service_role;

alter table public.payroll_run_approval_steps
  add column if not exists submitted_version bigint,
  add column if not exists submitted_total_kobo bigint,
  add column if not exists submitted_fingerprint text;

create or replace function public.get_payroll_approval_pin_status(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_owner uuid; v_configured boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select user_id into v_owner from public.business_members
 where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null or v_owner<>v_user then raise exception 'Only the business owner can view payroll PIN setup' using errcode='42501'; end if;
 select exists(select 1 from private.business_payroll_approval_pins where business_id=p_business_id and owner_user_id=v_owner) into v_configured;
 return jsonb_build_object('configured',v_configured);
end;
$function$;

create or replace function public.set_payroll_approval_pin(
 p_business_id uuid,p_pin text,p_confirm_pin text
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_owner uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select user_id into v_owner from public.business_members
 where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null or v_owner<>v_user then raise exception 'Only the business owner can create the payroll approval PIN' using errcode='42501'; end if;
 if p_pin is null or p_confirm_pin is null or p_pin !~ '^[0-9]{6}$' or p_pin<>p_confirm_pin then
  raise exception 'Enter and confirm the same six-digit PIN' using errcode='22023';
 end if;
 if p_pin in ('000000','111111','123456','654321','121212','112233') then
  raise exception 'Choose a less predictable six-digit PIN' using errcode='22023';
 end if;
 if exists(select 1 from private.business_payroll_approval_pins where business_id=p_business_id) then
  raise exception 'A payroll PIN is already configured. Use the secure PIN recovery process to replace it.' using errcode='55000';
 end if;
 insert into private.business_payroll_approval_pins(business_id,owner_user_id,pin_hash)
 values(p_business_id,v_owner,extensions.crypt(p_pin,extensions.gen_salt('bf',12)));
 return jsonb_build_object('configured',true,'message','Payroll approval PIN created.');
end;
$function$;

create or replace function public.submit_payroll_for_approval(p_business_id uuid,p_payroll_run_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_user uuid:=auth.uid(); v_owner uuid; v_run private.payroll_runs%rowtype;
 v_step_id uuid; v_fingerprint text;
begin
 perform private.assert_payroll_business_verified(p_business_id);
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.submit',null,null) then
  raise exception 'Not authorised to submit payroll' using errcode='42501';
 end if;
 select user_id into v_owner from public.business_members
 where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null then raise exception 'This business has no active owner for payroll approval' using errcode='55000'; end if;
 select * into v_run from private.payroll_runs
 where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'draft' then raise exception 'Only an editable payroll draft can be submitted' using errcode='55000'; end if;
 if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then
  return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft',
   'message','Your current plan no longer supports this payroll draft. Review the employee selection and submit again.');
 end if;
 perform private.assert_business_entitlement(p_business_id,'payroll.approval_workflows',1);
 if v_run.is_sandbox then raise exception 'Development preview drafts cannot be submitted for real payroll approval' using errcode='42501'; end if;
 if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then
  raise exception 'Business verification is required' using errcode='42501';
 end if;
 select encode(extensions.digest(convert_to(
   v_run.id::text||'|'||v_run.version::text||'|'||v_run.total_obligation_kobo::text||'|'||
   coalesce((select jsonb_agg(to_jsonb(i) order by i.employee_id)::text
     from private.payroll_items i where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id),'[]'),
   'UTF8'),'sha256'),'hex') into v_fingerprint;
 insert into public.payroll_run_approval_steps(
  business_id,payroll_run_id,stage_id,stage_order,approval_round,status,assigned_user_id,
  required_approvals,submitted_version,submitted_total_kobo,submitted_fingerprint
 ) values(p_business_id,p_payroll_run_id,null,1,v_run.approval_round,'pending',v_owner,1,
  v_run.version,v_run.total_obligation_kobo,v_fingerprint)
 returning id into v_step_id;
 update private.payroll_runs set approval_workflow_id_snapshot=null,
  approval_allow_self_approval_snapshot=true,status='pending_approval',submitted_at=now(),
  reviewed_at=null,reviewed_by=null,review_note=null,updated_by=v_user,updated_at=now()
 where id=p_payroll_run_id and business_id=p_business_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'submitted',
  jsonb_build_object('approval_step_id',v_step_id,'approval_stage_count',1,
   'approver_user_id',v_owner,'approval_round',v_run.approval_round,
   'submitted_by',v_user,'submitted_version',v_run.version,
   'submitted_total_kobo',v_run.total_obligation_kobo,'submitted_fingerprint',v_fingerprint));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','pending_approval',
  'approval_stage_count',1,'approver_user_id',v_owner,'submitted_version',v_run.version);
end;
$function$;

create or replace function public.review_payroll(
 p_business_id uuid,p_payroll_run_id uuid,p_decision text,p_reason text,p_pin text
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_user uuid:=auth.uid(); v_owner uuid; v_run private.payroll_runs%rowtype;
 v_step public.payroll_run_approval_steps%rowtype;
 v_pin_row private.business_payroll_approval_pins%rowtype;
 v_fingerprint text;
begin
 perform private.assert_payroll_business_verified(p_business_id);
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_decision is null or p_decision not in ('approve','reject') then
  raise exception 'Decision must be approve or reject' using errcode='22023';
 end if;
 if p_decision='reject' and char_length(btrim(coalesce(p_reason,'')))<10 then
  raise exception 'Please provide a rejection reason of at least 10 characters' using errcode='22023';
 end if;
 select user_id into v_owner from public.business_members
 where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null or v_owner<>v_user then
  raise exception 'Only the business owner can approve or reject payroll' using errcode='42501';
 end if;
 if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then
  raise exception 'Business verification is required before reviewing payroll' using errcode='42501';
 end if;
 select * into v_run from private.payroll_runs
 where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'pending_approval' or v_run.is_sandbox then
  raise exception 'This payroll is not awaiting a live owner decision' using errcode='55000';
 end if;
 select * into v_step from public.payroll_run_approval_steps
 where business_id=p_business_id and payroll_run_id=p_payroll_run_id
  and approval_round=v_run.approval_round and status='pending'
 order by stage_order limit 1 for update;
 if not found or v_step.assigned_user_id is distinct from v_owner then
  raise exception 'The owner approval request is missing or no longer assigned correctly' using errcode='55000';
 end if;
 select encode(extensions.digest(convert_to(
   v_run.id::text||'|'||v_run.version::text||'|'||v_run.total_obligation_kobo::text||'|'||
   coalesce((select jsonb_agg(to_jsonb(i) order by i.employee_id)::text
     from private.payroll_items i where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id),'[]'),
   'UTF8'),'sha256'),'hex') into v_fingerprint;
 if v_step.submitted_version is distinct from v_run.version
    or v_step.submitted_total_kobo is distinct from v_run.total_obligation_kobo
    or v_step.submitted_fingerprint is distinct from v_fingerprint then
  raise exception 'This payroll changed after submission. It cannot be approved until it is reviewed and submitted again.' using errcode='40001';
 end if;
 if p_decision='approve' then
  if p_pin is null or p_pin !~ '^[0-9]{6}$' then
   return jsonb_build_object('status','pin_invalid','message','Enter your six-digit payroll approval PIN.');
  end if;
  select * into v_pin_row from private.business_payroll_approval_pins
  where business_id=p_business_id and owner_user_id=v_owner for update;
  if not found then
   return jsonb_build_object('status','pin_setup_required','message','Create your payroll approval PIN before approving payroll.');
  end if;
  if v_pin_row.locked_until is not null and v_pin_row.locked_until>now() then
   return jsonb_build_object('status','pin_locked','message','Too many incorrect PIN attempts. Try again after the temporary security lock expires.');
  end if;
  if extensions.crypt(p_pin,v_pin_row.pin_hash)<>v_pin_row.pin_hash then
   update private.business_payroll_approval_pins
    set failed_attempts=least(failed_attempts+1,5),
        locked_until=case when failed_attempts+1>=5 then now()+interval '15 minutes' else locked_until end,
        updated_at=now()
   where business_id=p_business_id;
   return jsonb_build_object('status','pin_invalid','message','The approval PIN is incorrect. Repeated attempts will temporarily lock approval.');
  end if;
  update private.business_payroll_approval_pins
   set failed_attempts=0,locked_until=null,updated_at=now()
   where business_id=p_business_id;
  if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then
   return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft',
    'message','Your current plan no longer supports this payroll. It was returned to Draft for review.');
  end if;
  perform private.assert_business_entitlement(p_business_id,'payroll.approval_workflows',1);
  perform private.assert_subscription_current_for_payroll(p_business_id);
 end if;
 insert into public.payroll_run_approval_decisions(
  business_id,payroll_run_id,approval_step_id,approver_user_id,decision,reason
 ) values(p_business_id,p_payroll_run_id,v_step.id,v_user,p_decision,nullif(btrim(p_reason),''));
 if p_decision='reject' then
  update public.payroll_run_approval_steps
   set status='rejected',decided_by=v_user,decided_at=now(),decision_note=btrim(p_reason)
   where id=v_step.id;
  update private.payroll_runs
   set status='draft',approval_round=approval_round+1,reviewed_at=now(),reviewed_by=v_user,
       review_note=btrim(p_reason),updated_by=v_user,updated_at=now(),version=version+1
   where id=p_payroll_run_id and business_id=p_business_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,reason,after_data)
  values(p_business_id,p_payroll_run_id,v_user,'rejected',btrim(p_reason),
   jsonb_build_object('approval_step_id',v_step.id,'approval_round',v_run.approval_round,
    'returned_to_draft',true,'submitted_by',v_run.created_by));
  if v_run.created_by is not null and v_run.created_by<>v_owner then
   perform private.create_user_notification(v_run.created_by,p_business_id,'payroll_rejected',
    'Payroll returned for changes',
    'The business owner returned your payroll for changes. Reason: '||btrim(p_reason),
    jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft','decision','rejected','reason',btrim(p_reason)),
    'payroll_audit',v_step.id);
  end if;
  return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft','decision','rejected',
   'message','Payroll returned to Draft. The preparer can make corrections and resubmit.');
 end if;
 update public.payroll_run_approval_steps
  set status='approved',decided_by=v_user,decided_at=now(),decision_note=null
  where id=v_step.id;
 update private.payroll_runs
  set status='approved',reviewed_at=now(),reviewed_by=v_user,review_note=null,
      updated_by=v_user,updated_at=now(),version=version+1
  where id=p_payroll_run_id and business_id=p_business_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'approved',
  jsonb_build_object('approval_step_id',v_step.id,'approval_round',v_run.approval_round,
   'approved_by',v_user,'submitted_by',v_run.created_by,'status','approved'));
 if v_run.created_by is not null and v_run.created_by<>v_owner then
  perform private.create_user_notification(v_run.created_by,p_business_id,'payroll_approved',
   'Payroll approved','The business owner approved the payroll you submitted.',
   jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','approved','decision','approved'),
   'payroll_audit',v_step.id);
 end if;
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','approved','decision','approved',
  'message','Payroll approved and locked for ordinary editing.');
end;
$function$;

revoke all on function public.review_payroll(uuid,uuid,text,text) from public,anon,authenticated;
revoke all on function public.review_payroll(uuid,uuid,text,text,text) from public,anon;
revoke all on function public.get_payroll_approval_pin_status(uuid) from public,anon;
revoke all on function public.set_payroll_approval_pin(uuid,text,text) from public,anon;
grant execute on function public.review_payroll(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.get_payroll_approval_pin_status(uuid) to authenticated;
grant execute on function public.set_payroll_approval_pin(uuid,text,text) to authenticated;
