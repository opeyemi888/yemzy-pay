do $migration$
declare v_def text; v_next text;
begin
 select pg_get_functiondef('public.get_bulk_employee_import_draft(uuid,uuid)'::regprocedure) into v_def;
 v_next := replace(v_def,
   $old$declare v_actor uuid := auth.uid(); v_plan text; v_enabled boolean; v_row private.bulk_employee_import_batches%rowtype;$old$,
   $new$declare v_actor uuid := auth.uid(); v_plan text; v_enabled boolean; v_employee_limit bigint; v_employee_count bigint; v_row private.bulk_employee_import_batches%rowtype;$new$);
 v_next := replace(v_next,
   $old$if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)$old$,
   $new$select limit_value into v_employee_limit from private.resolve_business_entitlement(p_business_id,'workforce.employee_limit');
  select count(*) into v_employee_count from public.employees where business_id=p_business_id;
  if v_employee_limit is not null and v_employee_count>=v_employee_limit then raise exception 'You have reached your employee registration limit. Upgrade your plan to register more employees.' using errcode='P0001'; end if;
  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)$new$);
 if v_next=v_def then raise exception 'Could not add employee quota gate to draft retrieval'; end if;
 execute v_next;

 select pg_get_functiondef('public.save_bulk_employee_import_draft(uuid,uuid,jsonb)'::regprocedure) into v_def;
 v_next := replace(v_def,$old$ and e.archived_at is null$old$,$new$$new$);
 if v_next=v_def then
   if position('archived_at is null' in v_def)>0 then raise exception 'Could not align saved draft quota count'; end if;
 else execute v_next; end if;
end;
$migration$;