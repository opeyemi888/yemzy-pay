alter table private.payroll_runs
  add column if not exists version bigint not null default 1;

do $constraint$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='private.payroll_runs'::regclass
      and conname='payroll_runs_version_positive_check'
  ) then
    alter table private.payroll_runs
      add constraint payroll_runs_version_positive_check check (version>=1);
  end if;
end;
$constraint$;

create or replace function public.update_payroll_draft_item_amounts_with_version(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_payroll_item_id uuid,
  p_base_salary_kobo bigint,
  p_allowances_kobo bigint,
  p_deductions_kobo bigint,
  p_expected_version bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_current bigint; v_result jsonb; v_new_version bigint;
begin
  select version into v_current from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  if p_expected_version is null or p_expected_version<>v_current then
    raise exception 'This payroll changed while you were editing. Reload the latest version before saving.'
      using errcode='40001';
  end if;
  v_result := public.update_payroll_draft_item_amounts(
    p_business_id,p_payroll_run_id,p_payroll_item_id,
    p_base_salary_kobo,p_allowances_kobo,p_deductions_kobo
  );
  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id
  returning version into v_new_version;
  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
end;
$function$;

create or replace function public.update_unified_payroll_item_period_with_version(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_payroll_item_id uuid,
  p_period_start date,
  p_period_end date,
  p_expected_version bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_current bigint; v_result jsonb; v_new_version bigint;
begin
  select version into v_current from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  if p_expected_version is null or p_expected_version<>v_current then
    raise exception 'This payroll changed while you were editing. Reload the latest version before saving.'
      using errcode='40001';
  end if;
  v_result := public.update_unified_payroll_item_period(
    p_business_id,p_payroll_run_id,p_payroll_item_id,p_period_start,p_period_end
  );
  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id
  returning version into v_new_version;
  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
end;
$function$;

create or replace function public.update_payroll_draft_employees_with_version(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_employee_ids uuid[],
  p_expected_version bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_current bigint; v_result jsonb; v_new_version bigint;
begin
  select version into v_current from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  if p_expected_version is null or p_expected_version<>v_current then
    raise exception 'This payroll changed while you were editing. Reload the latest version before saving.'
      using errcode='40001';
  end if;
  v_result := public.update_payroll_draft_employees(
    p_business_id,p_payroll_run_id,p_employee_ids
  );
  update private.payroll_runs set version=version+1,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id
  returning version into v_new_version;
  return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
end;
$function$;

revoke all on function public.update_payroll_draft_item_amounts(uuid,uuid,uuid,bigint,bigint,bigint) from public,anon,authenticated;
revoke all on function public.update_unified_payroll_item_period(uuid,uuid,uuid,date,date) from public,anon,authenticated;
revoke all on function public.update_payroll_draft_employees(uuid,uuid,uuid[]) from public,anon,authenticated;

revoke all on function public.update_payroll_draft_item_amounts_with_version(uuid,uuid,uuid,bigint,bigint,bigint,bigint) from public,anon;
revoke all on function public.update_unified_payroll_item_period_with_version(uuid,uuid,uuid,date,date,bigint) from public,anon;
revoke all on function public.update_payroll_draft_employees_with_version(uuid,uuid,uuid[],bigint) from public,anon;

grant execute on function public.update_payroll_draft_item_amounts_with_version(uuid,uuid,uuid,bigint,bigint,bigint,bigint) to authenticated;
grant execute on function public.update_unified_payroll_item_period_with_version(uuid,uuid,uuid,date,date,bigint) to authenticated;
grant execute on function public.update_payroll_draft_employees_with_version(uuid,uuid,uuid[],bigint) to authenticated;
