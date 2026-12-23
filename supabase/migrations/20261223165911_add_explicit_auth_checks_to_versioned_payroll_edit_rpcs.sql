create or replace function public.update_payroll_draft_item_amounts_with_version(
  p_business_id uuid,p_payroll_run_id uuid,p_payroll_item_id uuid,
  p_base_salary_kobo bigint,p_allowances_kobo bigint,p_deductions_kobo bigint,
  p_expected_version bigint
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_current bigint; v_result jsonb; v_new_version bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.edit_amounts',null,null) then
    raise exception 'You do not have permission to edit payroll salary details' using errcode='42501';
  end if;
  select version into v_current from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  if p_expected_version is null or p_expected_version<>v_current then
    raise exception 'This payroll changed while you were editing. Reload the latest version before saving.' using errcode='40001';
  end if;
  v_result:=public.update_payroll_draft_item_amounts(p_business_id,p_payroll_run_id,p_payroll_item_id,p_base_salary_kobo,p_allowances_kobo,p_deductions_kobo);
  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id returning version into v_new_version;
  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
end;
$function$;

create or replace function public.update_unified_payroll_item_period_with_version(
  p_business_id uuid,p_payroll_run_id uuid,p_payroll_item_id uuid,
  p_period_start date,p_period_end date,p_expected_version bigint
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_current bigint; v_result jsonb; v_new_version bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can edit payroll periods' using errcode='42501';
  end if;
  select version into v_current from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  if p_expected_version is null or p_expected_version<>v_current then
    raise exception 'This payroll changed while you were editing. Reload the latest version before saving.' using errcode='40001';
  end if;
  v_result:=public.update_unified_payroll_item_period(p_business_id,p_payroll_run_id,p_payroll_item_id,p_period_start,p_period_end);
  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id returning version into v_new_version;
  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
end;
$function$;

create or replace function public.update_payroll_draft_employees_with_version(
  p_business_id uuid,p_payroll_run_id uuid,p_employee_ids uuid[],p_expected_version bigint
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_current bigint; v_result jsonb; v_new_version bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null)
     or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'You do not have permission to edit this payroll employee selection' using errcode='42501';
  end if;
  select version into v_current from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  if p_expected_version is null or p_expected_version<>v_current then
    raise exception 'This payroll changed while you were editing. Reload the latest version before saving.' using errcode='40001';
  end if;
  v_result:=public.update_payroll_draft_employees(p_business_id,p_payroll_run_id,p_employee_ids);
  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id returning version into v_new_version;
  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
end;
$function$;
