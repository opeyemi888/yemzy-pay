do $migration$
declare v_def text; v_next text;
begin
 select pg_get_functiondef('public.get_bulk_employee_import_draft(uuid,uuid)'::regprocedure) into v_def;
 v_next := replace(v_def,
   $old$or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null) then$old$,
   $new$or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null) or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null) then$new$);
 if v_next=v_def then
   if position('salary.view' in v_def)=0 then raise exception 'Could not harden draft bank-detail permission check'; end if;
 else execute v_next; end if;
 select pg_get_functiondef('public.bulk_register_employees(uuid,uuid,jsonb)'::regprocedure) into v_def;
 v_next := replace(v_def,
   $old$if v_account is not null then$old$,
   $new$if v_account is not null then if not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null) then raise exception 'Salary and bank-detail viewing permission is required to register bank details' using errcode='42501'; end if;$new$);
 if v_next=v_def then
   if position('salary.view' in v_def)=0 then raise exception 'Could not harden bank-detail registration permission check'; end if;
 else execute v_next; end if;
end;
$migration$;