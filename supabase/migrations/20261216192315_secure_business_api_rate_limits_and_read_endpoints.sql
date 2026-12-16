alter table private.business_api_keys add column if not exists rate_limit_per_minute integer not null default 60 check(rate_limit_per_minute between 1 and 600);
create table if not exists private.business_api_key_usage(
 api_key_id uuid not null references private.business_api_keys(id) on delete cascade,
 window_start timestamptz not null,request_count integer not null default 0 check(request_count>=0),
 primary key(api_key_id,window_start)
);
alter table private.business_api_key_usage enable row level security;
revoke all on private.business_api_key_usage from public,anon,authenticated;
create index if not exists business_api_key_usage_window_idx on private.business_api_key_usage(window_start);

create or replace function public.create_business_api_key(p_business_id uuid,p_label text,p_scopes text[],p_expires_at timestamptz default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_key text; v_hash bytea; v_id uuid; v_scopes text[]; v_scope text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_label is null or char_length(btrim(p_label)) not between 2 and 80 then raise exception 'API key label must contain 2 to 80 characters' using errcode='22023'; end if;
 if p_scopes is null or cardinality(p_scopes) not between 1 and 25 then raise exception 'Choose between 1 and 25 API permission scopes' using errcode='22023'; end if;
 if p_expires_at is not null and (p_expires_at<=now() or p_expires_at>now()+interval '365 days') then raise exception 'API keys may expire within the next 365 days' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'api_keys.manage',null,null) then raise exception 'API key management permission required' using errcode='42501'; end if;
 select array_agg(distinct x order by x) into v_scopes from unnest(p_scopes) x;
 foreach v_scope in array v_scopes loop
  if not exists(select 1 from public.access_permissions where permission_key=v_scope) then raise exception 'Unknown API permission scope: %',v_scope using errcode='22023'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,v_scope,null,null) then raise exception 'You cannot create an API key with a permission you do not hold: %',v_scope using errcode='42501'; end if;
 end loop;
 v_key:='yp_live_'||encode(extensions.gen_random_bytes(32),'hex'); v_hash:=extensions.digest(convert_to(v_key,'UTF8'),'sha256');
 insert into private.business_api_keys(business_id,label,key_prefix,key_hash,scopes,created_by,expires_at,rate_limit_per_minute)
 values(p_business_id,btrim(p_label),left(v_key,16),v_hash,v_scopes,v_actor,p_expires_at,60) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'integration.api_key_created','business_api_key',v_id,jsonb_build_object('label',btrim(p_label),'prefix',left(v_key,16),'scopes',v_scopes,'expires_at',p_expires_at,'rate_limit_per_minute',60));
 return jsonb_build_object('id',v_id,'label',btrim(p_label),'api_key',v_key,'key_prefix',left(v_key,16),'scopes',v_scopes,'expires_at',p_expires_at,'rate_limit_per_minute',60);
end;
$function$;

create or replace function public.list_business_api_keys(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'api_keys.manage',null,null) then raise exception 'API key management permission required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'key_prefix',key_prefix,'scopes',scopes,'rate_limit_per_minute',rate_limit_per_minute,
 'created_at',created_at,'last_used_at',last_used_at,'expires_at',expires_at,'revoked_at',revoked_at) order by created_at desc),'[]'::jsonb)
 into v_result from private.business_api_keys where business_id=p_business_id;
 return v_result;
end;
$function$;

create or replace function public.authenticate_business_api_key(p_api_key text,p_required_scope text default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_key private.business_api_keys%rowtype; v_count integer; v_window timestamptz; v_retry integer;
begin
 if auth.uid() is not null or coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_api_key is null or char_length(p_api_key)<>72 or p_api_key not like 'yp_live_%' then return null; end if;
 select * into v_key from private.business_api_keys where key_hash=extensions.digest(convert_to(p_api_key,'UTF8'),'sha256') and revoked_at is null and (expires_at is null or expires_at>now()) limit 1;
 if not found then return null; end if;
 if p_required_scope is not null and not (p_required_scope=any(v_key.scopes)) then return null; end if;
 v_window:=date_trunc('minute',clock_timestamp());
 insert into private.business_api_key_usage(api_key_id,window_start,request_count) values(v_key.id,v_window,1)
 on conflict(api_key_id,window_start) do update set request_count=private.business_api_key_usage.request_count+1 returning request_count into v_count;
 if v_count>v_key.rate_limit_per_minute then
  v_retry:=greatest(1,60-extract(second from clock_timestamp())::integer);
  return jsonb_build_object('rate_limited',true,'retry_after_seconds',v_retry);
 end if;
 update private.business_api_keys set last_used_at=clock_timestamp() where id=v_key.id;
 return jsonb_build_object('business_id',v_key.business_id,'api_key_id',v_key.id,'scopes',v_key.scopes,'rate_limit_per_minute',v_key.rate_limit_per_minute,
  'rate_limit_remaining',greatest(0,v_key.rate_limit_per_minute-v_count));
end;
$function$;

create or replace function public.api_list_business_employees(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'full_name',e.full_name,'email',e.email,'phone',e.phone,'job_title',e.job_title,'department',e.department,
  'employment_type',e.employment_type,'start_date',e.start_date,'status',e.status,'primary_branch_id',e.primary_branch_id,'department_id',e.department_id) order by e.full_name)
  from public.employees e where e.business_id=p_business_id and e.archived_at is null),'[]'::jsonb);
end;
$function$;

create or replace function public.api_get_business_profile(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 return (select jsonb_build_object('id',b.id,'name',b.name,'currency',b.currency,'verification_status',b.verification_status,'city',b.city,'state',b.state,'created_at',b.created_at)
  from public.businesses b where b.id=p_business_id and b.archived_at is null);
end;
$function$;

create or replace function public.api_get_payroll_summary(p_business_id uuid,p_period_start date,p_period_end date)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end>p_period_start+interval '12 months' then raise exception 'Choose a valid payroll reporting period of no more than 12 months' using errcode='22023'; end if;
 return jsonb_build_object('period_start',p_period_start,'period_end',p_period_end,
  'payroll_runs',coalesce((select jsonb_agg(jsonb_build_object('id',pr.id,'period_start',pr.period_start,'period_end',pr.period_end,'status',pr.status,
    'total_obligation_kobo',pr.total_obligation_kobo,'executed_at',pr.executed_at,
    'amount_paid_kobo',(select coalesce(sum(pi.amount_paid_kobo),0) from private.payroll_items pi where pi.business_id=pr.business_id and pi.payroll_run_id=pr.id))
    order by pr.created_at desc) from private.payroll_runs pr where pr.business_id=p_business_id and pr.created_at::date between p_period_start and p_period_end),'[]'::jsonb));
end;
$function$;

revoke all on function public.api_list_business_employees(uuid) from public,anon,authenticated;
revoke all on function public.api_get_business_profile(uuid) from public,anon,authenticated;
revoke all on function public.api_get_payroll_summary(uuid,date,date) from public,anon,authenticated;
grant execute on function public.api_list_business_employees(uuid) to service_role;
grant execute on function public.api_get_business_profile(uuid) to service_role;
grant execute on function public.api_get_payroll_summary(uuid,date,date) to service_role;
