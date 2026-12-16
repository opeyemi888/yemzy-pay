create or replace function public.create_business_api_key(p_business_id uuid,p_label text,p_scopes text[],p_expires_at timestamptz default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_key text; v_hash bytea; v_id uuid; v_scopes text[]; v_scope text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'platform.secure_api',null);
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
 insert into private.business_api_keys(business_id,label,key_prefix,key_hash,scopes,created_by,expires_at,rate_limit_per_minute) values(p_business_id,btrim(p_label),left(v_key,16),v_hash,v_scopes,v_actor,p_expires_at,60) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'integration.api_key_created','business_api_key',v_id,jsonb_build_object('label',btrim(p_label),'prefix',left(v_key,16),'scopes',v_scopes,'expires_at',p_expires_at,'rate_limit_per_minute',60));
 return jsonb_build_object('id',v_id,'label',btrim(p_label),'api_key',v_key,'key_prefix',left(v_key,16),'scopes',v_scopes,'expires_at',p_expires_at,'rate_limit_per_minute',60);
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
 begin perform private.assert_business_entitlement(v_key.business_id,'platform.secure_api',null); exception when insufficient_privilege then return null; end;
 if p_required_scope is not null and not (p_required_scope=any(v_key.scopes)) then return null; end if;
 v_window:=date_trunc('minute',clock_timestamp());
 insert into private.business_api_key_usage(api_key_id,window_start,request_count) values(v_key.id,v_window,1)
 on conflict(api_key_id) do update set request_count=case when private.business_api_key_usage.window_start=excluded.window_start then private.business_api_key_usage.request_count+1 else 1 end,
  window_start=excluded.window_start returning request_count into v_count;
 if v_count>v_key.rate_limit_per_minute then v_retry:=greatest(1,60-extract(second from clock_timestamp())::integer); return jsonb_build_object('rate_limited',true,'retry_after_seconds',v_retry); end if;
 update private.business_api_keys set last_used_at=clock_timestamp() where id=v_key.id;
 return jsonb_build_object('business_id',v_key.business_id,'api_key_id',v_key.id,'scopes',v_key.scopes,'rate_limit_per_minute',v_key.rate_limit_per_minute,'rate_limit_remaining',greatest(0,v_key.rate_limit_per_minute-v_count));
end;
$function$;

create or replace function public.create_business_webhook_endpoint(p_business_id uuid,p_label text,p_endpoint_url text,p_event_types text[])
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid:=gen_random_uuid(); v_secret text; v_secret_id uuid; v_events text[];
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'platform.webhooks',null);
 if p_label is null or char_length(btrim(p_label)) not between 2 and 80 then raise exception 'Webhook label must contain 2 to 80 characters' using errcode='22023'; end if;
 if p_endpoint_url is null or char_length(p_endpoint_url) not between 12 and 2048 or p_endpoint_url !~ '^https://[^/[:space:]]+([/][^[:space:]]*)?$'
  or p_endpoint_url ~ '^https://[^/@]+@' or lower(p_endpoint_url) ~ '^https://(localhost|[^/]*[.]localhost|[^/]*[.]local|[^/]*[.]internal|127[.]|10[.]|192[.]168[.]|172[.](1[6-9]|2[0-9]|3[01])[.]|0[.]0[.]0[.]0)(:|/|$)' or position('[' in p_endpoint_url)>0 then
  raise exception 'Webhook endpoint must be a public HTTPS URL without credentials or a local/private host' using errcode='22023'; end if;
 if p_event_types is null or cardinality(p_event_types) not between 1 and 30 then raise exception 'Choose at least one supported webhook event' using errcode='22023'; end if;
 select array_agg(distinct x order by x) into v_events from unnest(p_event_types) x;
 if not v_events <@ array['employee.created','employee.updated','employee.archived','employee.leave_requested','employee.leave_approved','employee.leave_rejected',
  'payroll.draft_created','payroll.submitted','payroll.approved','payroll.released','payroll.payment_recorded','business.branch_created','business.department_created']::text[] then raise exception 'One or more webhook event types are unsupported' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'webhooks.manage',null,null) then raise exception 'Webhook management permission required' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) and v_events && array['employee.created','employee.updated','employee.archived','employee.leave_requested','employee.leave_approved','employee.leave_rejected']::text[]
  and not private.user_has_business_permission(p_business_id,v_actor,'employees.view',null,null) then raise exception 'Employee-view permission is required for employee webhook events' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) and v_events && array['payroll.draft_created','payroll.submitted','payroll.approved','payroll.released','payroll.payment_recorded']::text[]
  and (not private.user_has_business_permission(p_business_id,v_actor,'payroll.view',null,null) or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null)) then raise exception 'Payroll and salary-view permissions are required for payroll webhook events' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) and 'business.branch_created'=any(v_events) and not private.user_has_business_permission(p_business_id,v_actor,'branches.view',null,null) then raise exception 'Branch-view permission is required for branch webhook events' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) and 'business.department_created'=any(v_events) and not private.user_has_business_permission(p_business_id,v_actor,'departments.view',null,null) then raise exception 'Department-view permission is required for department webhook events' using errcode='42501'; end if;
 v_secret:='yemzy_whsec_'||encode(extensions.gen_random_bytes(32),'hex');
 v_secret_id:=vault.create_secret(v_secret,'yemzy_webhook_'||v_id::text,'YEMZY PAY webhook signing secret for endpoint '||v_id::text,null);
 insert into private.business_webhook_endpoints(id,business_id,label,endpoint_url,event_types,signing_secret_id,created_by) values(v_id,p_business_id,btrim(p_label),p_endpoint_url,v_events,v_secret_id,v_actor);
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'integration.webhook_created','business_webhook_endpoint',v_id,jsonb_build_object('label',btrim(p_label),'endpoint_host',split_part(split_part(p_endpoint_url,'/',3),':',1),'event_types',v_events));
 return jsonb_build_object('id',v_id,'label',btrim(p_label),'endpoint_url',p_endpoint_url,'event_types',v_events,'signing_secret',v_secret);
end;
$function$;

create or replace function public.get_business_webhook_signing_secret(p_secret_id uuid)
returns text language plpgsql stable security definer set search_path=''
as $function$
declare v_secret text; v_business_id uuid;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 select business_id into v_business_id from private.business_webhook_endpoints where signing_secret_id=p_secret_id and status='active';
 if not found then return null; end if;
 begin perform private.assert_business_entitlement(v_business_id,'platform.webhooks',null); exception when insufficient_privilege then return null; end;
 select decrypted_secret into v_secret from vault.decrypted_secrets where id=p_secret_id;
 return v_secret;
end;
$function$;

create or replace function private.enqueue_webhook_for_event(p_business_id uuid,p_event_type text,p_payload jsonb)
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_count integer;
begin
 if p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>262144 then return 0; end if;
 begin perform private.assert_business_entitlement(p_business_id,'platform.webhooks',null); exception when insufficient_privilege then return 0; end;
 insert into private.business_webhook_deliveries(business_id,endpoint_id,event_type,payload)
 select e.business_id,e.id,p_event_type,p_payload from private.business_webhook_endpoints e where e.business_id=p_business_id and e.status='active' and p_event_type=any(e.event_types);
 get diagnostics v_count=row_count; return v_count;
end;
$function$;

create or replace function public.get_enterprise_service_workspace(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'enterprise.account_management',null);
 select jsonb_build_object(
  'account_manager',(select jsonb_build_object('user_id',a.account_manager_user_id,'full_name',p.full_name,'support_tier',a.support_tier,'status',a.status,'assigned_at',a.assigned_at) from private.enterprise_account_assignments a left join public.profiles p on p.id=a.account_manager_user_id where a.business_id=p_business_id),
  'onboarding',(select to_jsonb(o) from private.enterprise_onboarding_projects o where o.business_id=p_business_id),
  'training_sessions',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'topic',t.topic,'scheduled_at',t.scheduled_at,'duration_minutes',t.duration_minutes,'status',t.status,'attendees',t.attendees,'notes',t.notes) order by t.scheduled_at desc) from private.enterprise_training_sessions t where t.business_id=p_business_id),'[]'::jsonb),
  'migration_projects',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'source_system',m.source_system,'scope_summary',m.scope_summary,'status',m.status,'source_record_count',m.source_record_count,'imported_record_count',m.imported_record_count,'rejected_record_count',m.rejected_record_count,'validation_summary',m.validation_summary,'created_at',m.created_at,'completed_at',m.completed_at) order by m.created_at desc) from private.enterprise_migration_projects m where m.business_id=p_business_id),'[]'::jsonb),
  'service_requests',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'category',s.category,'subject',s.subject,'description',s.description,'priority',s.priority,'status',s.status,'resolution_summary',s.resolution_summary,'created_at',s.created_at,'updated_at',s.updated_at) order by s.created_at desc) from private.enterprise_service_requests s where s.business_id=p_business_id and s.created_by=v_actor),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;

create or replace function public.create_enterprise_service_request(p_business_id uuid,p_category text,p_subject text,p_description text,p_priority text default 'normal')
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'enterprise.account_management',null);
 if p_category not in ('account_management','onboarding','training','data_migration','technical_support','billing','other') then raise exception 'Unsupported service request category' using errcode='22023'; end if;
 if p_subject is null or char_length(btrim(p_subject)) not between 4 and 150 then raise exception 'Subject must contain 4 to 150 characters' using errcode='22023'; end if;
 if p_description is null or char_length(btrim(p_description)) not between 10 and 5000 then raise exception 'Description must contain 10 to 5000 characters' using errcode='22023'; end if;
 if p_priority not in ('low','normal','high','urgent') then raise exception 'Unsupported service request priority' using errcode='22023'; end if;
 insert into private.enterprise_service_requests(business_id,created_by,category,subject,description,priority) values(p_business_id,v_actor,p_category,btrim(p_subject),btrim(p_description),p_priority) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data) values(p_business_id,v_actor,'enterprise.service_request_created','enterprise_service_request',v_id,jsonb_build_object('category',p_category,'subject',btrim(p_subject),'priority',p_priority));
 return v_id;
end;
$function$;

create or replace function public.get_payroll_intelligence_context(p_business_id uuid,p_period_start date,p_period_end date)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end>p_period_start+interval '24 months' then raise exception 'Choose a valid payroll intelligence period of no more than 24 months' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and (not private.user_has_business_permission(p_business_id,v_actor,'payroll.view',null,null) or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null) or not private.user_has_business_permission(p_business_id,v_actor,'payroll.intelligence.view',null,null)) then raise exception 'Payroll intelligence, payroll and salary-view permissions are required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'payroll.intelligence_assistant',null);
 select jsonb_build_object('business_id',p_business_id,'period_start',p_period_start,'period_end',p_period_end,
  'workforce',jsonb_build_object('active_employees',(select count(*) from public.employees e where e.business_id=p_business_id and e.archived_at is null and e.status='active'),
   'employees_by_pay_frequency',coalesce((select jsonb_object_agg(pay_frequency,total) from (select e.pay_frequency,count(*) total from public.employees e where e.business_id=p_business_id and e.archived_at is null and e.status='active' group by e.pay_frequency) x),'{}'::jsonb)),
  'payroll',jsonb_build_object('run_count',(select count(*) from private.payroll_runs r where r.business_id=p_business_id and r.created_at::date between p_period_start and p_period_end),
   'pending_approval_count',(select count(*) from private.payroll_runs r where r.business_id=p_business_id and r.status='pending_approval'),
   'released_obligation_kobo',(select coalesce(sum(r.total_obligation_kobo),0) from private.payroll_runs r where r.business_id=p_business_id and r.executed_at is not null and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end and r.status in ('processing','partially_paid','paid')),
   'paid_amount_kobo',(select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i join private.payroll_runs r on r.business_id=i.business_id and r.id=i.payroll_run_id where i.business_id=p_business_id and r.executed_at is not null and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end and r.status in ('processing','partially_paid','paid')),
   'outstanding_amount_kobo',(select coalesce(sum(greatest(i.net_pay_kobo-i.amount_paid_kobo,0)),0) from private.payroll_items i join private.payroll_runs r on r.business_id=i.business_id and r.id=i.payroll_run_id where i.business_id=p_business_id and r.executed_at is not null and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end and r.status in ('processing','partially_paid','paid')),
   'payment_failure_count',(select count(*) from private.payroll_payment_failures f where f.business_id=p_business_id and f.created_at::date between p_period_start and p_period_end),
   'monthly_trend',coalesce((select jsonb_agg(jsonb_build_object('month',m.month_start,'run_count',coalesce(x.run_count,0),'obligation_kobo',coalesce(x.obligation_kobo,0),'paid_kobo',coalesce(x.paid_kobo,0)) order by m.month_start)
    from generate_series(date_trunc('month',p_period_start::timestamp),date_trunc('month',p_period_end::timestamp),interval '1 month') m(month_start)
    left join lateral (select count(*) run_count,sum(r.total_obligation_kobo) obligation_kobo,sum((select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i where i.business_id=r.business_id and i.payroll_run_id=r.id)) paid_kobo
     from private.payroll_runs r where r.business_id=p_business_id and r.executed_at is not null and r.status in ('processing','partially_paid','paid') and date_trunc('month',r.executed_at at time zone 'Africa/Lagos')=m.month_start
      and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end) x on true),'[]'::jsonb)),
  'guardian',jsonb_build_object('open_critical_findings',(select count(*) from private.payroll_guardian_findings f join private.payroll_runs r on r.id=f.payroll_run_id and r.business_id=f.business_id where f.business_id=p_business_id and f.status='open' and f.severity='critical' and r.created_at::date between p_period_start and p_period_end),
   'open_warning_findings',(select count(*) from private.payroll_guardian_findings f join private.payroll_runs r on r.id=f.payroll_run_id and r.business_id=f.business_id where f.business_id=p_business_id and f.status='open' and f.severity='warning' and r.created_at::date between p_period_start and p_period_end))
 ) into v_result;
 return v_result;
end;
$function$;

create or replace function private.enforce_employee_leave_entitlement()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin perform private.assert_business_entitlement(new.business_id,'employees.leave_management',null); return new; end;
$function$;
drop trigger if exists enforce_employee_leave_entitlement on private.employee_leave_requests;
create trigger enforce_employee_leave_entitlement before insert or update on private.employee_leave_requests for each row execute function private.enforce_employee_leave_entitlement();

create or replace function public.update_employee_job_title(p_business_id uuid,p_employee_id uuid,p_new_job_title text,p_effective_date date,p_reason text)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_old_title text; v_branch uuid; v_department uuid; v_event_id uuid;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'employees.lifecycle_management',null);
 if p_new_job_title is null or char_length(btrim(p_new_job_title)) not between 2 and 120 then raise exception 'Job title must contain 2 to 120 characters' using errcode='22023'; end if;
 if p_effective_date is null then raise exception 'An effective date is required' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>1000 then raise exception 'A promotion or role-change reason of at least 8 characters is required' using errcode='22023'; end if;
 select job_title,primary_branch_id,department_id into v_old_title,v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null for update;
 if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department) and not private.user_has_business_permission(p_business_id,v_actor,'employees.lifecycle.manage',v_branch,v_department) then raise exception 'Employee lifecycle management permission required' using errcode='42501'; end if;
 if coalesce(v_old_title,'')=btrim(p_new_job_title) then raise exception 'The employee already has this job title' using errcode='22023'; end if;
 update public.employees set job_title=btrim(p_new_job_title),updated_at=now() where id=p_employee_id and business_id=p_business_id;
 insert into private.employee_lifecycle_events(business_id,employee_id,event_type,effective_date,details,created_by) values(p_business_id,p_employee_id,'promotion',p_effective_date,jsonb_build_object('previous_job_title',v_old_title,'new_job_title',btrim(p_new_job_title),'reason',btrim(p_reason)),v_actor) returning id into v_event_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data) values(p_business_id,v_actor,'employee.promoted','employee_lifecycle_event',v_event_id,jsonb_build_object('employee_id',p_employee_id,'previous_job_title',v_old_title,'new_job_title',btrim(p_new_job_title),'effective_date',p_effective_date));
end;
$function$;

create or replace function public.list_employee_lifecycle_events(p_business_id uuid,p_employee_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'employees.lifecycle_management',null);
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'employees.lifecycle.manage',null,null) then raise exception 'Business-wide employee lifecycle permission required to view lifecycle history' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',ev.id,'employee_id',ev.employee_id,'employee_name',e.full_name,'event_type',ev.event_type,'effective_date',ev.effective_date,'details',ev.details,'created_by',ev.created_by,'created_at',ev.created_at) order by ev.effective_date desc,ev.created_at desc),'[]'::jsonb)
 into v_result from private.employee_lifecycle_events ev join public.employees e on e.id=ev.employee_id and e.business_id=ev.business_id
 where ev.business_id=p_business_id and (p_employee_id is null or ev.employee_id=p_employee_id);
 return v_result;
end;
$function$;
