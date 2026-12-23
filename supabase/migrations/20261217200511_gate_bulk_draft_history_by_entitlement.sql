do $migration$
declare v_def text; v_next text;
begin
 select pg_get_functiondef('public.get_bulk_employee_import_draft(uuid,uuid)'::regprocedure) into v_def;
 v_next := replace(v_def,
   $old$declare v_actor uuid := auth.uid(); v_row private.bulk_employee_import_batches%rowtype;$old$,
   $new$declare v_actor uuid := auth.uid(); v_plan text; v_enabled boolean; v_row private.bulk_employee_import_batches%rowtype;$new$);
 v_next := replace(v_next,
   $old$if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)$old$,
   $new$select plan_code,is_enabled into v_plan,v_enabled from private.resolve_business_entitlement(p_business_id,'employees.bulk_import_export');
  if not coalesce(v_enabled,false) or v_plan not in ('professional','business') then raise exception 'Bulk employee registration is not available on this plan' using errcode='42501'; end if;
  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)$new$);
 if v_next=v_def then raise exception 'Could not add entitlement check to draft retrieval'; end if;
 execute v_next;

 select pg_get_functiondef('public.list_bulk_employee_import_batches(uuid)'::regprocedure) into v_def;
 v_next := replace(v_def,
   $old$declare v_actor uuid := auth.uid();$old$,
   $new$declare v_actor uuid := auth.uid(); v_plan text; v_enabled boolean;$new$);
 v_next := replace(v_next,
   $old$if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)$old$,
   $new$select plan_code,is_enabled into v_plan,v_enabled from private.resolve_business_entitlement(p_business_id,'employees.bulk_import_export');
 if not coalesce(v_enabled,false) or v_plan not in ('professional','business') then raise exception 'Bulk employee registration is not available on this plan' using errcode='42501'; end if;
 if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)$new$);
 if v_next=v_def then raise exception 'Could not add entitlement check to import history'; end if;
 execute v_next;
end;
$migration$;