create or replace function public.create_employee_leave_request(p_business_id uuid,p_employee_id uuid,p_leave_type text,p_starts_on date,p_ends_on date,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_leave_type not in ('annual','sick','casual','maternity','paternity','compassionate','unpaid','study','other') then raise exception 'Unsupported leave type' using errcode='22023'; end if;
  if p_starts_on is null or p_ends_on is null or p_ends_on<p_starts_on then raise exception 'A valid leave date range is required' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 1 and 2000 then raise exception 'A leave reason between 1 and 2000 characters is required' using errcode='22023'; end if;
  select e.primary_branch_id,e.department_id into v_branch,v_department
  from public.employees e where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null and e.status='active' for update;
  if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.leave.manage',v_branch,v_department) then
    raise exception 'Employee leave-management permission required' using errcode='42501';
  end if;
  if exists(select 1 from private.employee_leave_requests r where r.business_id=p_business_id and r.employee_id=p_employee_id
    and r.status in ('pending','approved') and daterange(r.starts_on,r.ends_on,'[]') && daterange(p_starts_on,p_ends_on,'[]')) then
    raise exception 'This leave period overlaps an existing pending or approved request' using errcode='23505';
  end if;
  insert into private.employee_leave_requests(business_id,employee_id,leave_type,starts_on,ends_on,reason,created_by)
  values(p_business_id,p_employee_id,p_leave_type,p_starts_on,p_ends_on,btrim(p_reason)) returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.leave_requested','employee_leave_request',v_id,jsonb_build_object('employee_id',p_employee_id,'leave_type',p_leave_type,'starts_on',p_starts_on,'ends_on',p_ends_on));
  return v_id;
end;
$function$;

create or replace function public.cancel_employee_leave_request(p_business_id uuid,p_request_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_request private.employee_leave_requests%rowtype; v_branch uuid; v_department uuid; v_rows integer;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A cancellation reason of at least 8 characters is required' using errcode='22023'; end if;
  select * into v_request from private.employee_leave_requests where id=p_request_id and business_id=p_business_id for update;
  if not found then raise exception 'Leave request not found' using errcode='P0002'; end if;
  if v_request.status not in ('pending','approved') then raise exception 'Only pending or approved leave can be cancelled' using errcode='55000'; end if;
  if v_request.status='approved' and v_request.starts_on<=timezone('Africa/Lagos',now())::date then raise exception 'Approved leave that has already started cannot be cancelled here' using errcode='55000'; end if;
  select primary_branch_id,department_id into v_branch,v_department from public.employees where id=v_request.employee_id and business_id=p_business_id;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.leave.manage',v_branch,v_department) then
    raise exception 'Employee leave-management permission required' using errcode='42501';
  end if;
  update private.employee_leave_requests set status='cancelled',decision_reason=btrim(p_reason),decided_by=v_actor,decided_at=now(),updated_at=now()
  where id=p_request_id and business_id=p_business_id;
  get diagnostics v_rows=row_count;
  if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason,after_data)
    values(p_business_id,v_actor,'employee.leave_cancelled','employee_leave_request',p_request_id,btrim(p_reason),jsonb_build_object('previous_status',v_request.status)); end if;
  return v_rows=1;
end;
$function$;

create or replace function public.update_employee_job_title(p_business_id uuid,p_employee_id uuid,p_new_job_title text,p_effective_date date,p_reason text)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_old_title text; v_branch uuid; v_department uuid; v_event_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_new_job_title is null or char_length(btrim(p_new_job_title)) not between 2 and 120 then raise exception 'Job title must contain 2 to 120 characters' using errcode='22023'; end if;
  if p_effective_date is null then raise exception 'An effective date is required' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>1000 then raise exception 'A promotion or role-change reason of at least 8 characters is required' using errcode='22023'; end if;
  select job_title,primary_branch_id,department_id into v_old_title,v_branch,v_department from public.employees
  where id=p_employee_id and business_id=p_business_id and archived_at is null for update;
  if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.lifecycle.manage',v_branch,v_department) then
    raise exception 'Employee lifecycle management permission required' using errcode='42501';
  end if;
  if coalesce(v_old_title,'')=btrim(p_new_job_title) then raise exception 'The employee already has this job title' using errcode='22023'; end if;
  update public.employees set job_title=btrim(p_new_job_title),updated_at=now() where id=p_employee_id and business_id=p_business_id;
  insert into private.employee_lifecycle_events(business_id,employee_id,event_type,effective_date,details,created_by)
  values(p_business_id,p_employee_id,'promotion',p_effective_date,jsonb_build_object('previous_job_title',v_old_title,'new_job_title',btrim(p_new_job_title),'reason',btrim(p_reason)),v_actor)
  returning id into v_event_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.promoted','employee_lifecycle_event',v_event_id,jsonb_build_object('employee_id',p_employee_id,'previous_job_title',v_old_title,'new_job_title',btrim(p_new_job_title),'effective_date',p_effective_date));
end;
$function$;

create or replace function public.list_employee_lifecycle_events(p_business_id uuid,p_employee_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'employees.lifecycle.manage',null,null) then
    raise exception 'Business-wide employee lifecycle permission required to view lifecycle history' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',ev.id,'employee_id',ev.employee_id,'employee_name',e.full_name,'event_type',ev.event_type,
    'effective_date',ev.effective_date,'details',ev.details,'created_by',ev.created_by,'created_at',ev.created_at)
    order by ev.effective_date desc,ev.created_at desc),'[]'::jsonb)
  into v_result from private.employee_lifecycle_events ev
  join public.employees e on e.id=ev.employee_id and e.business_id=ev.business_id
  where ev.business_id=p_business_id and (p_employee_id is null or ev.employee_id=p_employee_id);
  return v_result;
end;
$function$;

create or replace function private.capture_employee_lifecycle_events()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid; v_event_type text; v_details jsonb;
begin
  v_actor:=coalesce(auth.uid(),new.created_by);
  if tg_op='INSERT' then
    insert into private.employee_lifecycle_events(business_id,employee_id,event_type,effective_date,details,created_by)
    values(new.business_id,new.id,'onboarding',coalesce(new.start_date,timezone('Africa/Lagos',now())::date),
      jsonb_build_object('job_title',new.job_title,'employment_type',new.employment_type,'department_id',new.department_id,'primary_branch_id',new.primary_branch_id),v_actor);
    return new;
  end if;
  if old.archived_at is null and new.archived_at is not null then
    v_event_type:='offboarding'; v_details:=jsonb_build_object('reason',new.archived_reason);
  elsif old.archived_at is not null and new.archived_at is null then
    v_event_type:='rehire'; v_details:=jsonb_build_object('previous_archive_reason',old.archived_reason);
  elsif old.primary_branch_id is distinct from new.primary_branch_id or old.department_id is distinct from new.department_id then
    v_event_type:='transfer';
    v_details:=jsonb_build_object('from_branch_id',old.primary_branch_id,'to_branch_id',new.primary_branch_id,'from_department_id',old.department_id,'to_department_id',new.department_id);
  else return new;
  end if;
  insert into private.employee_lifecycle_events(business_id,employee_id,event_type,effective_date,details,created_by)
  values(new.business_id,new.id,v_event_type,timezone('Africa/Lagos',now())::date,v_details,v_actor);
  return new;
end;
$function$;

drop trigger if exists capture_employee_lifecycle_events on public.employees;
create trigger capture_employee_lifecycle_events
after insert or update of archived_at,primary_branch_id,department_id on public.employees
for each row execute function private.capture_employee_lifecycle_events();

revoke all on function public.cancel_employee_leave_request(uuid,uuid,text) from public,anon;
revoke all on function public.update_employee_job_title(uuid,uuid,text,date,text) from public,anon;
revoke all on function public.list_employee_lifecycle_events(uuid,uuid) from public,anon;
grant execute on function public.cancel_employee_leave_request(uuid,uuid,text) to authenticated;
grant execute on function public.update_employee_job_title(uuid,uuid,text,date,text) to authenticated;
grant execute on function public.list_employee_lifecycle_events(uuid,uuid) to authenticated;
