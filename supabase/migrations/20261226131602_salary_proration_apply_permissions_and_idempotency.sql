create unique index if not exists salary_proration_application_once_per_run on private.salary_proration_applications(calculation_id,payroll_run_id);
create or replace function public.apply_salary_proration_to_payroll_draft(p_business_id uuid,p_calculation_id uuid,p_payroll_run_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_calc private.salary_proration_calculations%rowtype;v_run private.payroll_runs%rowtype;v_item private.payroll_items%rowtype;v_employee public.employees%rowtype;v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 select * into v_calc from private.salary_proration_calculations where id=p_calculation_id and business_id=p_business_id;
 if not found then raise exception 'Saved calculation not found' using errcode='P0002';end if;
 select * into v_employee from public.employees where id=v_calc.employee_id and business_id=p_business_id;
 if not found then raise exception 'Employee record not found' using errcode='P0002';end if;
 if not public.is_business_owner(p_business_id) and not(private.user_has_business_permission(p_business_id,v_user,'payroll.view',v_employee.primary_branch_id,v_employee.department_id) and private.user_has_business_permission(p_business_id,v_user,'salary.view',v_employee.primary_branch_id,v_employee.department_id)) then raise exception 'You do not have permission to apply this employee calculation' using errcode='42501';end if;
 if exists(select 1 from private.salary_proration_applications where calculation_id=p_calculation_id and payroll_run_id=p_payroll_run_id) then raise exception 'This saved calculation has already been applied to that payroll draft' using errcode='23505';end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found then raise exception 'Payroll draft not found' using errcode='P0002';end if;
 if v_run.status<>'draft' then raise exception 'Only an editable payroll draft can receive a salary calculation' using errcode='55000';end if;
 if v_run.period_start<>v_calc.period_start or v_run.period_end<>v_calc.period_end then raise exception 'The saved calculation period must match the payroll draft period exactly' using errcode='22023';end if;
 select * into v_item from private.payroll_items where business_id=p_business_id and payroll_run_id=p_payroll_run_id and employee_id=v_calc.employee_id for update;
 if not found then raise exception 'This employee is not included in the selected payroll draft. Add the employee to the draft first.' using errcode='P0002';end if;
 v_result:=public.update_payroll_draft_item_amounts_with_version(p_business_id,p_payroll_run_id,v_item.id,v_calc.result_salary_kobo,v_item.allowances_kobo,v_item.deductions_kobo,v_run.version,'Applied saved salary proration calculation '||v_calc.id::text);
 insert into private.salary_proration_applications(business_id,calculation_id,payroll_run_id,payroll_item_id,applied_by) values(p_business_id,v_calc.id,v_run.id,v_item.id,v_user);
 return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('calculation_id',v_calc.id,'payroll_item_id',v_item.id);
end;$$;