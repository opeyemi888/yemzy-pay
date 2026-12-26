create or replace function private.compute_salary_proration_kobo(
 p_salary_kobo bigint,p_working_days smallint[],p_period_start date,p_period_end date,p_calculation_type text,p_inputs jsonb
)
returns bigint language plpgsql immutable set search_path=''
as $$
declare v_total bigint;v_eligible bigint;v_before bigint;v_after bigint;v_effective date;v_previous_salary bigint;v_numerator numeric;v_denominator numeric;v_result bigint;
begin
 if p_salary_kobo is null or p_salary_kobo<0 or p_salary_kobo>9007199254740991 then raise exception 'Registered Fixed Salary is outside the supported amount range' using errcode='22003';end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Choose a valid payroll period' using errcode='22023';end if;
 if coalesce(array_length(p_working_days,1),0)=0 then raise exception 'Employee working-day schedule is not configured' using errcode='22023';end if;
 if jsonb_typeof(coalesce(p_inputs->'holidays','[]'::jsonb))<>'array' then raise exception 'Holiday dates must be a list' using errcode='22023';end if;
 with scheduled as(select d::date work_date from generate_series(p_period_start::timestamp,p_period_end::timestamp,interval '1 day') d
  where extract(isodow from d)::smallint=any(p_working_days)
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'holidays','[]'::jsonb)) h(value) where h.value=d::date::text))
 select count(*) into v_total from scheduled;
 if v_total=0 then raise exception 'There are no scheduled working days in this period after holidays' using errcode='22023';end if;
 if p_calculation_type in('joining_mid_period','leaving_mid_period','half_day','salary_change') then v_effective:=nullif(p_inputs->>'effective_date','')::date;if v_effective is null then raise exception 'A valid effective date is required' using errcode='22023';end if;end if;
 if p_calculation_type='joining_mid_period' then
  select count(*) into v_eligible from generate_series(p_period_start::timestamp,p_period_end::timestamp,interval '1 day') d
  where extract(isodow from d)::smallint=any(p_working_days) and d::date>=v_effective
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'holidays','[]'::jsonb)) h(value) where h.value=d::date::text);
  v_numerator:=p_salary_kobo::numeric*v_eligible;v_denominator:=v_total;
 elsif p_calculation_type='leaving_mid_period' then
  select count(*) into v_eligible from generate_series(p_period_start::timestamp,p_period_end::timestamp,interval '1 day') d
  where extract(isodow from d)::smallint=any(p_working_days) and d::date<=v_effective
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'holidays','[]'::jsonb)) h(value) where h.value=d::date::text);
  v_numerator:=p_salary_kobo::numeric*v_eligible;v_denominator:=v_total;
 elsif p_calculation_type='unpaid_absence' then
  if jsonb_typeof(coalesce(p_inputs->'unpaid_dates','[]'::jsonb))<>'array' then raise exception 'Unpaid absence dates must be a list' using errcode='22023';end if;
  select count(*) into v_eligible from generate_series(p_period_start::timestamp,p_period_end::timestamp,interval '1 day') d
  where extract(isodow from d)::smallint=any(p_working_days)
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'holidays','[]'::jsonb)) h(value) where h.value=d::date::text)
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'unpaid_dates','[]'::jsonb)) u(value) where u.value=d::date::text);
  v_numerator:=p_salary_kobo::numeric*v_eligible;v_denominator:=v_total;
 elsif p_calculation_type='half_day' then
  if not exists(select 1 from generate_series(p_period_start::timestamp,p_period_end::timestamp,interval '1 day') d where d::date=v_effective and extract(isodow from d)::smallint=any(p_working_days)
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'holidays','[]'::jsonb)) h(value) where h.value=d::date::text)) then
   raise exception 'Half-day date must be a scheduled working day in the selected period' using errcode='22023';end if;
  v_numerator:=p_salary_kobo::numeric*(v_total*2-1);v_denominator:=v_total*2;
 elsif p_calculation_type='salary_change' then
  v_previous_salary:=nullif(p_inputs->>'previous_salary_kobo','')::bigint;
  if v_previous_salary is null or v_previous_salary<0 or v_previous_salary>9007199254740991 then raise exception 'Enter a valid previous salary amount' using errcode='22023';end if;
  select count(*) into v_before from generate_series(p_period_start::timestamp,p_period_end::timestamp,interval '1 day') d where d::date<v_effective and extract(isodow from d)::smallint=any(p_working_days)
   and not exists(select 1 from jsonb_array_elements_text(coalesce(p_inputs->'holidays','[]'::jsonb)) h(value) where h.value=d::date::text);
  v_after:=v_total-v_before;v_numerator:=v_previous_salary::numeric*v_before+p_salary_kobo::numeric*v_after;v_denominator:=v_total;
 else raise exception 'Unsupported salary proration calculation type' using errcode='22023';end if;
 v_result:=floor(v_numerator/v_denominator+0.5)::bigint;
 if v_result<0 or v_result>9007199254740991 then raise exception 'Calculated salary is outside the supported amount range' using errcode='22003';end if;
 return v_result;
end;$$;

create or replace function public.save_salary_proration_calculation(p_business_id uuid,p_employee_id uuid,p_calculation_type text,p_period_start date,p_period_end date,p_inputs jsonb,p_result_details jsonb,p_result_salary_kobo bigint)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_employee public.employees%rowtype;v_id uuid;v_verified_result bigint;v_inputs jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_calculation_type not in('joining_mid_period','leaving_mid_period','unpaid_absence','half_day','salary_change') then raise exception 'Choose a valid calculation type' using errcode='22023';end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Choose a valid payroll period' using errcode='22023';end if;
 if p_result_salary_kobo is null or p_result_salary_kobo<0 or p_result_salary_kobo>9007199254740991 then raise exception 'The calculated salary is outside the supported amount range' using errcode='22003';end if;
 select * into v_employee from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null and status='active';
 if not found then raise exception 'This active employee could not be found' using errcode='P0002';end if;
 if not v_employee.pay_schedule_configured or coalesce(array_length(v_employee.working_days,1),0)=0 then raise exception 'Employee working-day schedule is not configured' using errcode='22023';end if;
 if not public.is_business_owner(p_business_id) and not(private.user_has_business_permission(p_business_id,v_user,'payroll.view',v_employee.primary_branch_id,v_employee.department_id) and private.user_has_business_permission(p_business_id,v_user,'salary.view',v_employee.primary_branch_id,v_employee.department_id)) then raise exception 'You do not have permission to calculate this employee salary' using errcode='42501';end if;
 v_inputs:=coalesce(p_inputs,'{}'::jsonb);
 v_verified_result:=private.compute_salary_proration_kobo(v_employee.salary_kobo,v_employee.working_days,p_period_start,p_period_end,p_calculation_type,v_inputs);
 if v_verified_result<>p_result_salary_kobo then raise exception 'The submitted result does not match the server-verified salary calculation. Recalculate and try again.' using errcode='22023';end if;
 insert into private.salary_proration_calculations(business_id,employee_id,employee_name_snapshot,fixed_salary_snapshot_kobo,calculation_type,period_start,period_end,inputs,result_details,result_salary_kobo,created_by)
 values(p_business_id,p_employee_id,v_employee.full_name,v_employee.salary_kobo,p_calculation_type,p_period_start,p_period_end,v_inputs,coalesce(p_result_details,'{}'::jsonb)||jsonb_build_object('working_days_snapshot',v_employee.working_days,'pay_frequency_snapshot',v_employee.pay_frequency),v_verified_result,v_user) returning id into v_id;
 return v_id;
end;$$;