-- A profile editor must not bypass branch-move permissions by moving an employee
-- to the unassigned branch (NULL branch_id).

do $migration$
declare
  v_signature regprocedure:='public.update_employee_directory_details(uuid,uuid,text,text,text,text,text,uuid,text,date)'::regprocedure;
  v_definition text; v_old text; v_new text;
begin
  v_definition:=pg_get_functiondef(v_signature);
  v_old:='  if p_branch_id is not null then'||chr(10)||
    '    perform private.assert_business_entitlement(p_business_id,''business.branches'',1);';
  v_new:='  if p_branch_id is distinct from v_current_branch and p_branch_id is null'||
    ' and not private.user_has_business_permission(p_business_id,v_actor,''employees.move'',v_current_branch,v_current_department) then'||chr(10)||
    '    raise exception ''Employee move permission required to move this employee to the unassigned branch'' using errcode=''42501'';'||chr(10)||
    '  end if;'||chr(10)||v_old;
  if position(v_old in v_definition)=0 then raise exception 'Employee profile branch-scope anchor missing'; end if;
  execute replace(v_definition,v_old,v_new);
end;
$migration$;
