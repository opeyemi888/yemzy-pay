create or replace function public.list_salary_proration_employees(p_business_id uuid,p_page integer default 0,p_page_size integer default 25,p_search text default null,p_branch_id uuid default null,p_department_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if p_business_id is null or not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then raise exception 'Choose a valid employee page' using errcode='22023';end if;
 with all_visible as materialized(select e.id,e.full_name,e.job_title,e.department,e.department_id,e.primary_branch_id,br.name branch_name,e.salary_kobo,e.pay_frequency,e.working_days,e.pay_schedule_configured,e.start_date,e.status from public.employees e left join public.branches br on br.id=e.primary_branch_id and br.business_id=e.business_id where e.business_id=p_business_id and e.archived_at is null and e.status='active' and (public.is_business_owner(p_business_id) or (((private.user_has_business_permission(p_business_id,v_user,'payroll.view',e.primary_branch_id,e.department_id) or private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',e.primary_branch_id,e.department_id))) and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id)))),
 filtered as materialized(select * from all_visible where (p_branch_id is null or primary_branch_id=p_branch_id) and (p_department_id is null or department_id=p_department_id) and (nullif(btrim(p_search),'') is null or full_name ilike '%'||btrim(p_search)||'%' or coalesce(job_title,'') ilike '%'||btrim(p_search)||'%' or coalesce(department,'') ilike '%'||btrim(p_search)||'%' or coalesce(branch_name,'') ilike '%'||btrim(p_search)||'%')),
 page_rows as(select * from filtered order by full_name,id limit p_page_size offset(p_page*p_page_size)),
 branches as(select distinct primary_branch_id id,branch_name name from all_visible where primary_branch_id is not null and branch_name is not null),
 departments as(select distinct department_id id,department name from all_visible where department_id is not null and department is not null)
 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(p) order by p.full_name,p.id) from page_rows p),'[]'::jsonb),'total_count',(select count(*) from filtered),'page',p_page,'page_size',p_page_size,'branch_options',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from branches),'[]'::jsonb),'department_options',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from departments),'[]'::jsonb)) into v_result;
 return v_result;
end;$$;
create or replace function public.get_salary_proration_history(p_business_id uuid,p_limit integer default 30,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_limit not between 1 and 100 or p_offset<0 then raise exception 'Choose a valid history page' using errcode='22023';end if;
 with visible as(select c.*,coalesce(a.applied_count,0) applied_count from private.salary_proration_calculations c left join lateral(select count(*)::integer applied_count from private.salary_proration_applications x where x.calculation_id=c.id)a on true join public.employees e on e.id=c.employee_id and e.business_id=c.business_id where c.business_id=p_business_id and (public.is_business_owner(p_business_id) or (((private.user_has_business_permission(p_business_id,v_user,'payroll.view',e.primary_branch_id,e.department_id) or private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',e.primary_branch_id,e.department_id))) and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id))))
 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from(select * from visible order by created_at desc limit p_limit offset p_offset)x),'[]'::jsonb),'total_count',(select count(*) from visible)) into v_result;return v_result;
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
 if not public.is_business_owner(p_business_id) and not (((private.user_has_business_permission(p_business_id,v_user,'payroll.view',v_employee.primary_branch_id,v_employee.department_id) or private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',v_employee.primary_branch_id,v_employee.department_id))) and private.user_has_business_permission(p_business_id,v_user,'salary.view',v_employee.primary_branch_id,v_employee.department_id)) then raise exception 'You do not have permission to calculate this employee salary' using errcode='42501';end if;
 v_inputs:=coalesce(p_inputs,'{}'::jsonb);v_verified_result:=private.compute_salary_proration_kobo(v_employee.salary_kobo,v_employee.working_days,p_period_start,p_period_end,p_calculation_type,v_inputs);
 if v_verified_result<>p_result_salary_kobo then raise exception 'The submitted result does not match the server-verified salary calculation. Recalculate and try again.' using errcode='22023';end if;
 insert into private.salary_proration_calculations(business_id,employee_id,employee_name_snapshot,fixed_salary_snapshot_kobo,calculation_type,period_start,period_end,inputs,result_details,result_salary_kobo,created_by) values(p_business_id,p_employee_id,v_employee.full_name,v_employee.salary_kobo,p_calculation_type,p_period_start,p_period_end,v_inputs,coalesce(p_result_details,'{}'::jsonb)||jsonb_build_object('working_days_snapshot',v_employee.working_days,'pay_frequency_snapshot',v_employee.pay_frequency),v_verified_result,v_user) returning id into v_id;return v_id;
end;$$;
create or replace function public.apply_salary_proration_to_payroll_draft(p_business_id uuid,p_calculation_id uuid,p_payroll_run_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_calc private.salary_proration_calculations%rowtype;v_run private.payroll_runs%rowtype;v_item private.payroll_items%rowtype;v_employee public.employees%rowtype;v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 select * into v_calc from private.salary_proration_calculations where id=p_calculation_id and business_id=p_business_id;if not found then raise exception 'Saved calculation not found' using errcode='P0002';end if;
 select * into v_employee from public.employees where id=v_calc.employee_id and business_id=p_business_id;if not found then raise exception 'Employee record not found' using errcode='P0002';end if;
 if not public.is_business_owner(p_business_id) and not (((private.user_has_business_permission(p_business_id,v_user,'payroll.view',v_employee.primary_branch_id,v_employee.department_id) or private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',v_employee.primary_branch_id,v_employee.department_id))) and private.user_has_business_permission(p_business_id,v_user,'salary.view',v_employee.primary_branch_id,v_employee.department_id)) then raise exception 'You do not have permission to apply this employee calculation' using errcode='42501';end if;
 if exists(select 1 from private.salary_proration_applications where calculation_id=p_calculation_id and payroll_run_id=p_payroll_run_id) then raise exception 'This saved calculation has already been applied to that payroll draft' using errcode='23505';end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;if not found then raise exception 'Payroll draft not found' using errcode='P0002';end if;
 if v_run.status<>'draft' then raise exception 'Only an editable payroll draft can receive a salary calculation' using errcode='55000';end if;
 if v_run.period_start<>v_calc.period_start or v_run.period_end<>v_calc.period_end then raise exception 'The saved calculation period must match the payroll draft period exactly' using errcode='22023';end if;
 select * into v_item from private.payroll_items where business_id=p_business_id and payroll_run_id=p_payroll_run_id and employee_id=v_calc.employee_id for update;if not found then raise exception 'This employee is not included in the selected payroll draft. Add the employee to the draft first.' using errcode='P0002';end if;
 v_result:=public.update_payroll_draft_item_amounts_with_version(p_business_id,p_payroll_run_id,v_item.id,v_calc.result_salary_kobo,v_item.allowances_kobo,v_item.deductions_kobo,v_run.version,'Applied saved salary proration calculation '||v_calc.id::text);
 insert into private.salary_proration_applications(business_id,calculation_id,payroll_run_id,payroll_item_id,applied_by) values(p_business_id,p_calculation_id,v_run.id,v_item.id,v_user);
 return coalesce(v_result,'{}'::jsonb)||jsonb_build_object('calculation_id',v_calc.id,'payroll_item_id',v_item.id);
end;$$;