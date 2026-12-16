create or replace function public.create_business_webhook_endpoint(p_business_id uuid,p_label text,p_endpoint_url text,p_event_types text[])
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid:=gen_random_uuid(); v_secret text; v_secret_id uuid; v_events text[];
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_label is null or char_length(btrim(p_label)) not between 2 and 80 then raise exception 'Webhook label must contain 2 to 80 characters' using errcode='22023'; end if;
 if p_endpoint_url is null or char_length(p_endpoint_url) not between 12 and 2048 or p_endpoint_url !~ '^https://[^/[:space:]]+([/][^[:space:]]*)?$'
   or p_endpoint_url ~ '^https://[^/@]+@' or lower(p_endpoint_url) ~ '^https://(localhost|[^/]*[.]localhost|[^/]*[.]local|[^/]*[.]internal|127[.]|10[.]|192[.]168[.]|172[.](1[6-9]|2[0-9]|3[01])[.]|0[.]0[.]0[.]0)(:|/|$)'
   or position('[' in p_endpoint_url)>0 then raise exception 'Webhook endpoint must be a public HTTPS URL without credentials or a local/private host' using errcode='22023'; end if;
 if p_event_types is null or cardinality(p_event_types) not between 1 and 30 then raise exception 'Choose at least one supported webhook event' using errcode='22023'; end if;
 select array_agg(distinct x order by x) into v_events from unnest(p_event_types) x;
 if not v_events <@ array['employee.created','employee.updated','employee.archived','employee.leave_requested','employee.leave_approved','employee.leave_rejected',
  'payroll.draft_created','payroll.submitted','payroll.approved','payroll.released','payroll.payment_recorded','business.branch_created','business.department_created']::text[] then
  raise exception 'One or more webhook event types are unsupported' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'webhooks.manage',null,null) then raise exception 'Webhook management permission required' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) and v_events && array['employee.created','employee.updated','employee.archived','employee.leave_requested','employee.leave_approved','employee.leave_rejected']::text[]
  and not private.user_has_business_permission(p_business_id,v_actor,'employees.view',null,null) then raise exception 'Employee-view permission is required for employee webhook events' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) and v_events && array['payroll.draft_created','payroll.submitted','payroll.approved','payroll.released','payroll.payment_recorded']::text[]
  and (not private.user_has_business_permission(p_business_id,v_actor,'payroll.view',null,null) or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null)) then
  raise exception 'Payroll and salary-view permissions are required for payroll webhook events' using errcode='42501'; end if;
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

create or replace function private.enqueue_webhook_for_event(p_business_id uuid,p_event_type text,p_payload jsonb)
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_count integer;
begin
 if p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>262144 then return 0; end if;
 insert into private.business_webhook_deliveries(business_id,endpoint_id,event_type,payload)
 select e.business_id,e.id,p_event_type,p_payload from private.business_webhook_endpoints e where e.business_id=p_business_id and e.status='active' and p_event_type=any(e.event_types);
 get diagnostics v_count=row_count; return v_count;
end;
$function$;

create or replace function private.enqueue_business_webhook_row_event()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_business_id uuid; v_event_type text; v_payload jsonb;
begin
 if tg_table_schema='public' and tg_table_name='employees' then
  v_business_id:=new.business_id;
  if tg_op='INSERT' then v_event_type:='employee.created';
  elsif old.archived_at is null and new.archived_at is not null then v_event_type:='employee.archived';
  else v_event_type:='employee.updated'; end if;
  v_payload:=jsonb_build_object('employee_id',new.id,'job_title',new.job_title,'status',new.status,'primary_branch_id',new.primary_branch_id,'department_id',new.department_id,'changed_at',now());
 elsif tg_table_schema='public' and tg_table_name='branches' then
  v_business_id:=new.business_id; v_event_type:='business.branch_created'; v_payload:=jsonb_build_object('branch_id',new.id,'name',new.name,'branch_code',new.branch_code,'created_at',new.created_at);
 elsif tg_table_schema='public' and tg_table_name='departments' then
  v_business_id:=new.business_id; v_event_type:='business.department_created'; v_payload:=jsonb_build_object('department_id',new.id,'branch_id',new.branch_id,'name',new.name,'created_at',new.created_at);
 elsif tg_table_schema='private' and tg_table_name='payroll_runs' then
  v_business_id:=new.business_id;
  if tg_op='INSERT' then if new.is_sandbox then return new; end if; v_event_type:='payroll.draft_created';
  elsif old.status is distinct from new.status then
   if new.is_sandbox then return new; end if;
   v_event_type:=case new.status when 'pending_approval' then 'payroll.submitted' when 'approved' then 'payroll.approved' when 'processing' then 'payroll.released' else null end;
  else return new; end if;
  if v_event_type is null then return new; end if;
  v_payload:=jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end,'changed_at',now());
 elsif tg_table_schema='private' and tg_table_name='payroll_payments' then
  v_business_id:=new.business_id; v_event_type:='payroll.payment_recorded';
  v_payload:=jsonb_build_object('payment_id',new.id,'payroll_run_id',new.payroll_run_id,'payroll_item_id',new.payroll_item_id,'payment_date',new.payment_date,'payment_method',new.payment_method,'recorded_at',new.created_at);
 elsif tg_table_schema='private' and tg_table_name='employee_leave_requests' then
  v_business_id:=new.business_id;
  if tg_op='INSERT' then v_event_type:='employee.leave_requested';
  elsif old.status is distinct from new.status and new.status='approved' then v_event_type:='employee.leave_approved';
  elsif old.status is distinct from new.status and new.status='rejected' then v_event_type:='employee.leave_rejected';
  else return new; end if;
  v_payload:=jsonb_build_object('leave_request_id',new.id,'employee_id',new.employee_id,'leave_type',new.leave_type,'starts_on',new.starts_on,'ends_on',new.ends_on,'status',new.status);
 else return new;
 end if;
 perform private.enqueue_webhook_for_event(v_business_id,v_event_type,v_payload);
 return new;
end;
$function$;

drop trigger if exists enqueue_employee_webhook_events on public.employees;
create trigger enqueue_employee_webhook_events after insert or update of status,archived_at,primary_branch_id,department_id,job_title on public.employees for each row execute function private.enqueue_business_webhook_row_event();
drop trigger if exists enqueue_branch_webhook_events on public.branches;
create trigger enqueue_branch_webhook_events after insert on public.branches for each row execute function private.enqueue_business_webhook_row_event();
drop trigger if exists enqueue_department_webhook_events on public.departments;
create trigger enqueue_department_webhook_events after insert on public.departments for each row execute function private.enqueue_business_webhook_row_event();
drop trigger if exists enqueue_payroll_run_webhook_events on private.payroll_runs;
create trigger enqueue_payroll_run_webhook_events after insert or update of status on private.payroll_runs for each row execute function private.enqueue_business_webhook_row_event();
drop trigger if exists enqueue_payroll_payment_webhook_events on private.payroll_payments;
create trigger enqueue_payroll_payment_webhook_events after insert on private.payroll_payments for each row execute function private.enqueue_business_webhook_row_event();
drop trigger if exists enqueue_employee_leave_webhook_events on private.employee_leave_requests;
create trigger enqueue_employee_leave_webhook_events after insert or update of status on private.employee_leave_requests for each row execute function private.enqueue_business_webhook_row_event();
