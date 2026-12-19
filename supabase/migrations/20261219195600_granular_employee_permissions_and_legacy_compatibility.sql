-- Add fine-grained employee actions while keeping employees.manage as a
-- backwards-compatible umbrella permission for existing business roles.

insert into public.access_permissions(permission_key,category,description)
values
 ('employees.create','Employees','Register employees in the business.'),
 ('employees.edit','Employees','Edit employee profiles and employment status.'),
 ('employees.archive','Employees','Archive employees while preserving records and payroll history.'),
 ('employees.restore','Employees','Restore archived employees.'),
 ('employees.move','Employees','Move employees between permitted branches and departments.')
on conflict(permission_key) do update
set category=excluded.category,description=excluded.description;

create or replace function private.user_has_business_permission(
  p_business_id uuid,p_user_id uuid,p_permission_key text,
  p_branch_id uuid default null,p_department_id uuid default null
)
returns boolean language sql stable security definer set search_path=''
as $function$
select
  exists(select 1 from public.business_members bm
    where bm.business_id=p_business_id and bm.user_id=p_user_id and bm.role='owner')
  or exists(
    select 1 from public.business_member_role_assignments a
    join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
    join public.access_role_permissions rp on rp.role_id=r.id and rp.permission_key=p_permission_key
    where a.business_id=p_business_id and a.user_id=p_user_id
      and ((r.scope='business' and a.branch_id is null and a.department_id is null)
        or (r.scope='branch' and p_branch_id is not null and a.branch_id=p_branch_id and a.department_id is null)
        or (r.scope='department' and p_department_id is not null and a.department_id=p_department_id))
  )
  or (
    p_permission_key in ('employees.create','employees.edit','employees.archive','employees.restore','employees.move')
    and exists(
      select 1 from public.business_member_role_assignments a
      join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
      join public.access_role_permissions rp on rp.role_id=r.id and rp.permission_key='employees.manage'
      where a.business_id=p_business_id and a.user_id=p_user_id
        and ((r.scope='business' and a.branch_id is null and a.department_id is null)
          or (r.scope='branch' and p_branch_id is not null and a.branch_id=p_branch_id and a.department_id is null)
          or (r.scope='department' and p_department_id is not null and a.department_id=p_department_id))
    )
  );
$function$;

do $migration$
declare
  rec record; v_definition text; v_old text:=quote_literal('employees.manage');
  v_create text:=quote_literal('employees.create'); v_edit text:=quote_literal('employees.edit');
  v_archive text:=quote_literal('employees.archive'); v_restore text:=quote_literal('employees.restore');
  v_move text:=quote_literal('employees.move'); v_pos integer;
begin
  for rec in
    select p.oid,p.proname
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname in (
        'archive_employee','restore_employee','set_employee_department','set_employee_status',
        'assign_employee_to_branch','move_employees_to_group','update_employee_directory_details',
        'update_employee_job_title','update_employee_pay_schedule','create_employee',
        'create_employee_with_schedule','create_employee_with_structure','bulk_register_employees',
        'decide_bulk_employee_import_approval','save_bulk_employee_import_draft',
        'get_bulk_employee_import_draft','list_bulk_employee_import_batches',
        'list_bulk_employee_import_error_reports','list_bulk_employee_import_workbooks',
        'save_bulk_employee_import_error_report','submit_bulk_employee_import_for_approval'
      )
      and pg_get_functiondef(p.oid) like '%'||v_old||'%'
  loop
    v_definition:=pg_get_functiondef(rec.oid);
    if rec.proname='archive_employee' then
      v_definition:=replace(v_definition,v_old,v_archive);
    elsif rec.proname='restore_employee' then
      v_definition:=replace(v_definition,v_old,v_restore);
    elsif rec.proname in ('set_employee_department','assign_employee_to_branch','move_employees_to_group') then
      v_definition:=replace(v_definition,v_old,v_move);
    elsif rec.proname in ('set_employee_status','update_employee_job_title','update_employee_pay_schedule') then
      v_definition:=replace(v_definition,v_old,v_edit);
    elsif rec.proname in ('update_employee_directory_details','create_employee_with_structure') then
      v_pos:=strpos(v_definition,v_old);
      if v_pos=0 then raise exception 'Expected first employee permission check missing in %',rec.proname; end if;
      v_definition:=overlay(v_definition placing
        (case when rec.proname='update_employee_directory_details' then v_edit else v_create end)
        from v_pos for length(v_old));
      v_pos:=strpos(v_definition,v_old);
      if v_pos=0 then raise exception 'Expected second employee permission check missing in %',rec.proname; end if;
      v_definition:=overlay(v_definition placing v_move from v_pos for length(v_old));
    elsif rec.proname in (
      'create_employee','create_employee_with_schedule','bulk_register_employees',
      'decide_bulk_employee_import_approval','save_bulk_employee_import_draft',
      'get_bulk_employee_import_draft','list_bulk_employee_import_batches',
      'list_bulk_employee_import_error_reports','list_bulk_employee_import_workbooks',
      'save_bulk_employee_import_error_report','submit_bulk_employee_import_for_approval'
    ) then
      v_definition:=replace(v_definition,v_old,v_create);
    end if;
    execute v_definition;
  end loop;
end;
$migration$;
