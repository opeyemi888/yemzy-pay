do $migration$
declare
  v_definition text;
  v_old text;
  v_new text;
begin
  v_definition:=pg_get_functiondef('private.bulk_register_employees_unchecked(uuid,uuid,jsonb)'::regprocedure);
  v_old:='if v_account is not null then if not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then raise exception ''Salary and bank-detail viewing permission is required to register bank details'' using errcode=''42501''; end if;';
  v_new:='if v_account is not null then
     if not public.is_business_owner(p_business_id) and not exists(
       select 1 from public.employees bank_employee
       where bank_employee.id=v_employee_id and bank_employee.business_id=p_business_id
         and private.user_has_business_permission(p_business_id,v_actor,''employees.bank_details.manage'',bank_employee.primary_branch_id,bank_employee.department_id)
     ) then
       raise exception ''Employee bank-details permission is required for this branch and department'' using errcode=''42501'';
     end if;';
  if position(v_old in v_definition)=0 then raise exception 'Bulk bank-details permission guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.get_bulk_employee_import_draft(uuid,uuid)'::regprocedure);
  v_old:='  v_row private.bulk_employee_import_batches%rowtype;';
  v_new:='  v_row private.bulk_employee_import_batches%rowtype;
  v_rows jsonb;
  v_can_view_salary boolean;
  v_can_manage_bank_details boolean;';
  if position(v_old in v_definition)=0 then raise exception 'Bulk draft row declaration not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  return pg_catalog.jsonb_build_object(
    ''batch_id'', v_row.id,';
  v_new:='  v_rows:=private.decrypt_bank_payload(v_row.encrypted_payload,v_row.encryption_key_version)::jsonb;
  v_can_view_salary:=private.user_has_any_business_permission(p_business_id,v_actor,''salary.view'')
    and private.user_has_any_business_permission(p_business_id,v_actor,''salary.manage'');
  v_can_manage_bank_details:=private.user_has_any_business_permission(p_business_id,v_actor,''employees.bank_details.manage'');
  if not v_can_view_salary then
    select coalesce(jsonb_agg(x.row_value - array[''salary_kobo'',''pay_frequency'',''custom_interval_value'',''custom_interval_unit'',''payday_weekday'',''payday_day_of_month'',''payday_month_end'',''working_days'',''payday_time'',''payday_timezone'']::text[]),''[]''::jsonb)
      into v_rows from jsonb_array_elements(v_rows) as x(row_value);
  end if;
  if not v_can_manage_bank_details then
    select coalesce(jsonb_agg(x.row_value - ''bank_details''),''[]''::jsonb)
      into v_rows from jsonb_array_elements(v_rows) as x(row_value);
  end if;

  return pg_catalog.jsonb_build_object(
    ''batch_id'', v_row.id,';
  if position(v_old in v_definition)=0 then raise exception 'Bulk draft return object insertion point not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''rows'', private.decrypt_bank_payload(v_row.encrypted_payload, v_row.encryption_key_version)::jsonb';
  v_new:='''rows'', v_rows';
  if position(v_old in v_definition)=0 then raise exception 'Bulk draft row payload expression not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;
