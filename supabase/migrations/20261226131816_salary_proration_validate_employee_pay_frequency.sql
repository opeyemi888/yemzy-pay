create or replace function public.save_salary_proration_calculation(p_business_id uuid,p_employee_id uuid,p_calculation_type text,p_period_start date,p_period_end date,p_inputs jsonb,p_result_details jsonb,p_result_salary_kobo bigint)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_employee public.employees%rowtype;v_id uuid;v_verified_result bigint;v_inputs jsonb;v_period_days integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_calculation_type not in('joining_mid_period','leaving_mid_period','unpaid_absence','half_day','salary_change') then raise exception 'Choose a valid calculation type' using errcode='22023';end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Choose a valid payroll period' using errcode='22023';end if;
 if p_result_salary_kobo is null or p_result_salary_kobo<0 or p_result_salary_kobo>9007199254740991 then raise exception 'The calculated salary is outside the supported amount range' using errcode='22003';end if;
 select * into v_employee from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null and status='active';
 if not found then raise exception 'This active employee could not be found' using errcode='P0002';end if;
 if not v_employee.pay_schedule_configured or coalesce(array_length(v_employee.working_days,1),0)=0 then raise exception 'Employee working-day schedule is not configured' using errcode='22023';end if;
 v_period_days:=p_period_end-p_period_start+1;
 if v_employee.pay_frequency='daily' and v_period_days<>1 then raise exception 'Daily-paid employees require a one-day payroll period.' using errcode='22023';end if;
 if v_employee.pay_frequency='weekly' and v_period_days<>7 then raise exception 'Weekly-paid employees require a seven-day payroll period.' using errcode='22023';end if;
 if v_employee.pay_frequency='monthly' and v_period_days not between 28 and 31 then raise exception 'Monthly-paid employees require a full monthly payroll period.' using errcode='22023';end if;
 if v_employee.pay_frequency='quarterly' and v_period_days not between 89 and 92 then raise exception 'Quarterly-paid employees require a full quarterly payroll period.' using errcode='22023';end if;
 if v_employee.pay_frequency not in('daily','weekly','monthly','quarterly') then raise exception 'Custom pay schedules are not supported by this calculator release.' using errcode='22023';end if;
 if not public.is_business_owner(p_business_id) and not (((private.user_has_business_permission(p_business_id,v_user,'payroll.view',v_employee.primary_branch_id,v_employee.department_id) or private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',v_employee.primary_branch_id,v_employee.department_id))) and private.user_has_business_permission(p_business_id,v_user,'salary.view',v_employee.primary_branch_id,v_employee.department_id)) then raise exception 'You do not have permission to calculate this employee salary' using errcode='42501';end if;
 v_inputs:=coalesce(p_inputs,'{}'::jsonb);v_verified_result:=private.compute_salary_proration_kobo(v_employee.salary_kobo,v_employee.working_days,p_period_start,p_period_end,p_calculation_type,v_inputs);
 if v_verified_result<>p_result_salary_kobo then raise exception 'The submitted result does not match the server-verified salary calculation. Recalculate and try again.' using errcode='22023';end if;
 insert into private.salary_proration_calculations(business_id,employee_id,employee_name_snapshot,fixed_salary_snapshot_kobo,calculation_type,period_start,period_end,inputs,result_details,result_salary_kobo,created_by) values(p_business_id,p_employee_id,v_employee.full_name,v_employee.salary_kobo,p_calculation_type,p_period_start,p_period_end,v_inputs,coalesce(p_result_details,'{}'::jsonb)||jsonb_build_object('working_days_snapshot',v_employee.working_days,'pay_frequency_snapshot',v_employee.pay_frequency),v_verified_result,v_user) returning id into v_id;return v_id;
end;$$;