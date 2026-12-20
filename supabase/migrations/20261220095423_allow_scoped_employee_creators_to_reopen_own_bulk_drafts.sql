-- Bulk import history and encrypted draft reopening belong to the member who
-- created the draft. A department/branch-scoped employees.create grant is enough;
-- salary and bank data remain protected by the row creation RPC and separate permissions.
do $migration$
declare v_definition text; v_old text; v_new text;
begin
  v_definition:=pg_get_functiondef('public.get_bulk_employee_import_draft(uuid,uuid)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id, v_actor, ''employees.create'', null, null)
     or not private.user_has_business_permission(p_business_id, v_actor, ''salary.manage'', null, null)
     or not private.user_has_business_permission(p_business_id, v_actor, ''salary.view'', null, null) then';
  v_new:='if not private.user_has_any_business_permission(p_business_id,v_actor,''employees.create'') then';
  if position(v_old in v_definition)=0 then raise exception 'Bulk draft read permission guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.list_bulk_employee_import_batches(uuid)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null)
    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null) then';
  v_new:='if not private.user_has_any_business_permission(p_business_id,v_actor,''employees.create'') then';
  if position(v_old in v_definition)=0 then raise exception 'Bulk import history permission guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;
