create or replace function public.update_payroll_draft_employees_with_version(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_employee_ids uuid[],
  p_expected_version bigint
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
begin
  return public.update_payroll_draft_employees_with_version(
    p_business_id,p_payroll_run_id,p_employee_ids,p_expected_version,null::text
  );
end;
$function$;

create or replace function public.update_payroll_draft_employees_with_version(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_employee_ids uuid[],
  p_expected_version bigint,
  p_exclusion_reason text
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_current bigint;
  v_result jsonb;
  v_new_version bigint;
  v_excluded uuid[];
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

  select coalesce(array_agg(i.employee_id order by i.employee_id),array[]::uuid[])
  into v_excluded
  from private.payroll_items i
  where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
    and not (i.employee_id=any(coalesce(p_employee_ids,array[]::uuid[])));

  if cardinality(v_excluded)>0 and length(btrim(coalesce(p_exclusion_reason,'')))<10 then
    raise exception 'Provide a reason of at least 10 characters for excluding employees from this payroll.' using errcode='22023';
  end if;

  v_result:=public.update_payroll_draft_employees(p_business_id,p_payroll_run_id,p_employee_ids);

  if cardinality(v_excluded)>0 then
    insert into private.payroll_audit_log(
      business_id,payroll_run_id,actor_user_id,action,before_data,after_data,reason
    )
    select p_business_id,p_payroll_run_id,v_user,'employee_excluded_from_draft',
      jsonb_build_object('employee_id',x),
      jsonb_build_object('excluded',true,'selected_employee_count',cardinality(p_employee_ids)),
      btrim(p_exclusion_reason)
    from unnest(v_excluded) x;
  end if;

  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id returning version into v_new_version;

  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object(
    'version',v_new_version,
    'excluded_employee_count',cardinality(v_excluded)
  );
end;
$function$;

revoke all on function public.update_payroll_draft_employees_with_version(uuid,uuid,uuid[],bigint,text) from public;
grant execute on function public.update_payroll_draft_employees_with_version(uuid,uuid,uuid[],bigint,text) to authenticated;
