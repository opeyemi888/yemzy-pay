-- Scoped employees.create members may open/save a bulk sheet even when their
-- permission is limited to a department or branch. Every row is still validated
-- by create_employee_with_schedule -> private.user_can_create_employee before insert.
do $migration$
declare v_definition text; v_old text; v_new text;
begin
  v_definition:=pg_get_functiondef('public.save_bulk_employee_import_draft(uuid,uuid,jsonb)'::regprocedure);
  v_old:='not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null)';
  v_new:='not private.user_has_any_business_permission(p_business_id,v_actor,''employees.create'')';
  if position(v_old in v_definition)=0 then raise exception 'Bulk draft scoped-create guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.bulk_register_employees(uuid,uuid,jsonb)'::regprocedure);
  if position(v_old in v_definition)=0 then raise exception 'Bulk registration scoped-create guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('private.bulk_register_employees_unchecked(uuid,uuid,jsonb)'::regprocedure);
  if position(v_old in v_definition)=0 then raise exception 'Internal bulk registration scoped-create guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;
