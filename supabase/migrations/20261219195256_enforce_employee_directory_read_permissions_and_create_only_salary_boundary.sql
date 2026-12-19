-- Restrict direct employee-row reads to members with both employee and salary visibility.
-- Registration-only members may create employees without receiving salary access.
do $migration$
declare
  v_definition text;
  v_old text := 'OR NOT private.user_has_business_permission(p_business_id,auth.uid(),''employees.create'',NULL,NULL) OR NOT private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL) THEN';
  v_new text := 'OR NOT private.user_has_business_permission(p_business_id,auth.uid(),''employees.create'',NULL,NULL) OR (coalesce(p_salary_kobo,0)>0 AND NOT private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL)) THEN';
begin
  v_definition := pg_get_functiondef('public.create_employee(uuid,text,text,text,text,text,text,bigint,text,integer,text,date)'::regprocedure);
  if position(v_old in v_definition)=0 then
    raise exception 'Expected create_employee permission guard was not found; migration stopped without changing it.';
  end if;
  v_definition := replace(v_definition,v_old,v_new);
  execute v_definition;
end
$migration$;

drop policy if exists employees_select_member on public.employees;
drop policy if exists employees_select_authorized on public.employees;
create policy employees_select_authorized
on public.employees
for select
to authenticated
using (
  public.is_business_owner(business_id)
  or (
    private.user_has_business_permission(
      business_id, auth.uid(), 'employees.view',
      primary_branch_id, department_id
    )
    and private.user_has_business_permission(
      business_id, auth.uid(), 'salary.view',
      primary_branch_id, department_id
    )
  )
);
