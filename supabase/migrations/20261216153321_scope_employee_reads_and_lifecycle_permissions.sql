-- Apply branch/department scope to employee reads and employee lifecycle actions.
-- Development only.

create or replace function public.list_employees_safe(p_business_id uuid,p_include_archived boolean default false)
returns table(id uuid,business_id uuid,full_name text,email text,phone text,job_title text,department text,employment_type text,start_date date,status text,archived_at timestamptz,created_at timestamptz,updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null then raise exception 'Business is required' using errcode='22023'; end if;
 if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',null,null) then raise exception 'Employee viewing permission required' using errcode='42501'; end if;
 return query select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,e.employment_type,e.start_date,e.status,e.archived_at,e.created_at,e.updated_at
 from public.employees e where e.business_id=p_business_id and (p_include_archived or e.archived_at is null)
  and (private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',e.primary_branch_id,e.department_id)
   or exists(select 1 from public.employee_branch_assignments a where a.employee_id=e.id and a.business_id=p_business_id
    and (a.valid_to is null or a.valid_to>=current_date) and a.valid_from<=current_date
    and private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',a.branch_id,e.department_id)))
 order by e.created_at desc,e.id asc;
end; $$;

create or replace function public.list_employees(p_business_id uuid)
returns table(id uuid,business_id uuid,full_name text,email text,phone text,job_title text,department text,employment_type text,salary_kobo bigint,pay_frequency text,custom_interval_value integer,custom_interval_unit text,start_date date,status text,created_at timestamptz,updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',null,null) then raise exception 'Employee viewing permission required' using errcode='42501'; end if;
 return query select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,e.employment_type,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.salary_kobo else null::bigint end,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.pay_frequency else null::text end,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.custom_interval_value else null::integer end,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.custom_interval_unit else null::text end,
  e.start_date,e.status,e.created_at,e.updated_at
 from public.employees e where e.business_id=p_business_id and e.archived_at is null
  and (private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',e.primary_branch_id,e.department_id)
   or exists(select 1 from public.employee_branch_assignments a where a.employee_id=e.id and a.business_id=p_business_id
    and a.valid_from<=current_date and (a.valid_to is null or a.valid_to>=current_date)
    and private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',a.branch_id,e.department_id)))
 order by e.created_at desc,e.id asc;
end; $$;

create or replace function public.list_archived_employees(p_business_id uuid)
returns table(id uuid,business_id uuid,full_name text,email text,phone text,job_title text,department text,employment_type text,salary_kobo bigint,pay_frequency text,custom_interval_value integer,custom_interval_unit text,start_date date,status text,archived_at timestamptz,archived_reason text,created_at timestamptz,updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',null,null) then raise exception 'Employee viewing permission required' using errcode='42501'; end if;
 return query select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,e.employment_type,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.salary_kobo else null::bigint end,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.pay_frequency else null::text end,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.custom_interval_value else null::integer end,
  case when private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',e.primary_branch_id,e.department_id) then e.custom_interval_unit else null::text end,
  e.start_date,e.status,e.archived_at,e.archived_reason,e.created_at,e.updated_at
 from public.employees e where e.business_id=p_business_id and e.archived_at is not null
  and private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',e.primary_branch_id,e.department_id)
 order by e.archived_at desc,e.id asc;
end; $$;

create or replace function public.archive_employee(p_business_id uuid,p_employee_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_archived_at timestamptz; v_branch_id uuid; v_department_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_reason is null or char_length(btrim(p_reason))<10 then raise exception 'Please provide an archive reason of at least 10 characters' using errcode='22023'; end if;
 select archived_at,primary_branch_id,department_id into v_archived_at,v_branch_id,v_department_id from public.employees where id=p_employee_id and business_id=p_business_id for update;
 if not found then raise exception 'Employee not found in this business' using errcode='P0002'; end if;
 if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',v_branch_id,v_department_id) then raise exception 'Employee management permission required for this employee' using errcode='42501'; end if;
 if v_archived_at is not null then raise exception 'This employee is already archived' using errcode='22023'; end if;
 update public.employees set status='inactive',archived_at=now(),archived_reason=btrim(p_reason),updated_at=now() where id=p_employee_id and business_id=p_business_id;
end; $$;

create or replace function public.restore_employee(p_business_id uuid,p_employee_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_archived_at timestamptz; v_branch_id uuid; v_department_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select archived_at,primary_branch_id,department_id into v_archived_at,v_branch_id,v_department_id from public.employees where id=p_employee_id and business_id=p_business_id for update;
 if not found then raise exception 'Employee not found in this business' using errcode='P0002'; end if;
 if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',v_branch_id,v_department_id) then raise exception 'Employee management permission required for this employee' using errcode='42501'; end if;
 if v_archived_at is null then raise exception 'This employee is not archived' using errcode='22023'; end if;
 update public.employees set status='inactive',archived_at=null,archived_reason=null,updated_at=now() where id=p_employee_id and business_id=p_business_id;
end; $$;

create or replace function public.set_employee_status(p_business_id uuid,p_employee_id uuid,p_status text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_archived_at timestamptz; v_branch_id uuid; v_department_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_status not in ('active','inactive') then raise exception 'Status must be active or inactive' using errcode='22023'; end if;
 select archived_at,primary_branch_id,department_id into v_archived_at,v_branch_id,v_department_id from public.employees where id=p_employee_id and business_id=p_business_id for update;
 if not found then raise exception 'Employee not found in this business' using errcode='P0002'; end if;
 if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',v_branch_id,v_department_id) then raise exception 'Employee management permission required for this employee' using errcode='42501'; end if;
 if v_archived_at is not null then raise exception 'Restore this archived employee before changing status' using errcode='22023'; end if;
 if p_status='active' then perform private.assert_business_entitlement(p_business_id,'workforce.employee_limit',(select count(*)+1 from public.employees where business_id=p_business_id and status='active' and archived_at is null)); end if;
 update public.employees set status=p_status,updated_at=now() where id=p_employee_id and business_id=p_business_id;
end; $$;

do $$
declare v_def text; v_new text;
begin
 v_def:=pg_get_functiondef('public.update_employee_pay_schedule(uuid,uuid,bigint,text,integer,text,smallint,smallint,boolean,smallint[],time,text,date)'::regprocedure);
 v_new:=replace(v_def,'private.user_has_business_permission(p_business_id,auth.uid(),''employees.manage'',NULL,NULL)',
  'private.user_has_business_permission(p_business_id,auth.uid(),''employees.manage'',(select primary_branch_id from public.employees where id=p_employee_id and business_id=p_business_id),(select department_id from public.employees where id=p_employee_id and business_id=p_business_id))');
 v_new:=replace(v_new,'private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL)',
  'private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',(select primary_branch_id from public.employees where id=p_employee_id and business_id=p_business_id),(select department_id from public.employees where id=p_employee_id and business_id=p_business_id))');
 if v_new=v_def then raise exception 'Pay schedule scope guard not found'; end if;
 execute v_new;
end $$;
