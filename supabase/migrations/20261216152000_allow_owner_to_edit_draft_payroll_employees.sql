CREATE OR REPLACE FUNCTION public.update_payroll_draft_employees(
  p_business_id uuid, p_payroll_run_id uuid, p_employee_ids uuid[]
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_user uuid := auth.uid(); v_run private.payroll_runs%rowtype;
  v_expected integer; v_found integer; v_before jsonb; v_after jsonb; v_total bigint;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF p_business_id IS NULL OR NOT public.is_business_owner(p_business_id) THEN
    RAISE EXCEPTION 'Only the business owner can edit payroll employees' USING errcode='42501';
  END IF;
  IF p_employee_ids IS NULL OR cardinality(p_employee_ids)=0 OR array_position(p_employee_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'Select at least one employee' USING errcode='22023';
  END IF;
  SELECT count(DISTINCT x) INTO v_expected FROM unnest(p_employee_ids) x;
  IF v_expected <> cardinality(p_employee_ids) THEN RAISE EXCEPTION 'An employee can only appear once in a payroll' USING errcode='22023'; END IF;
  SELECT * INTO v_run FROM private.payroll_runs WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
  IF NOT FOUND OR v_run.status <> 'draft' THEN RAISE EXCEPTION 'Only a saved draft payroll can have its employee list changed' USING errcode='55000'; END IF;
  IF EXISTS (SELECT 1 FROM private.payroll_payments p WHERE p.business_id=p_business_id AND p.payroll_run_id=p_payroll_run_id) THEN
    RAISE EXCEPTION 'A payroll with payment records cannot have its employee list changed' USING errcode='55000';
  END IF;
  SELECT count(DISTINCT s.employee_id) INTO v_found
  FROM public.get_payroll_schedule(p_business_id,v_run.period_start,v_run.period_end) s
  WHERE s.period_start=v_run.period_start AND s.period_end=v_run.period_end
    AND s.pay_frequency=v_run.pay_frequency
    AND s.custom_interval_value IS NOT DISTINCT FROM v_run.custom_interval_value
    AND s.custom_interval_unit IS NOT DISTINCT FROM v_run.custom_interval_unit
    AND s.employee_id=ANY(p_employee_ids);
  IF v_found <> v_expected THEN RAISE EXCEPTION 'One or more selected employees are not scheduled for this payroll period' USING errcode='22023'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id',i.employee_id,'base_salary_kobo',i.base_salary_kobo,
    'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo) ORDER BY i.employee_name_snapshot),'[]'::jsonb)
  INTO v_before FROM private.payroll_items i WHERE i.business_id=p_business_id AND i.payroll_run_id=p_payroll_run_id;
  DELETE FROM private.payroll_items i WHERE i.business_id=p_business_id AND i.payroll_run_id=p_payroll_run_id
    AND NOT (i.employee_id=ANY(p_employee_ids));
  INSERT INTO private.payroll_items(business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,
    department_snapshot,pay_frequency_snapshot,base_salary_kobo,allowances_kobo,deductions_kobo,net_pay_kobo,
    payday_date_snapshot,payday_time_snapshot,payday_timezone_snapshot)
  SELECT p_business_id,p_payroll_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,e.salary_kobo,0,0,e.salary_kobo,
    s.payday_date,s.payday_time,s.payday_timezone
  FROM public.employees e JOIN public.get_payroll_schedule(p_business_id,v_run.period_start,v_run.period_end) s ON s.employee_id=e.id
  WHERE e.business_id=p_business_id AND e.archived_at IS NULL AND e.status='active'
    AND s.period_start=v_run.period_start AND s.period_end=v_run.period_end AND s.pay_frequency=v_run.pay_frequency
    AND s.custom_interval_value IS NOT DISTINCT FROM v_run.custom_interval_value
    AND s.custom_interval_unit IS NOT DISTINCT FROM v_run.custom_interval_unit AND e.id=ANY(p_employee_ids)
    AND NOT EXISTS (SELECT 1 FROM private.payroll_items existing WHERE existing.payroll_run_id=p_payroll_run_id AND existing.employee_id=e.id);
  SELECT coalesce(sum(i.net_pay_kobo),0) INTO v_total FROM private.payroll_items i WHERE i.payroll_run_id=p_payroll_run_id;
  UPDATE private.payroll_runs SET total_obligation_kobo=v_total,updated_by=v_user,updated_at=now() WHERE id=p_payroll_run_id;
  SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id',i.employee_id,'base_salary_kobo',i.base_salary_kobo,
    'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo) ORDER BY i.employee_name_snapshot),'[]'::jsonb)
  INTO v_after FROM private.payroll_items i WHERE i.business_id=p_business_id AND i.payroll_run_id=p_payroll_run_id;
  INSERT INTO private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data)
  VALUES(p_business_id,p_payroll_run_id,v_user,'item_updated',jsonb_build_object('employee_list',v_before),
    jsonb_build_object('employee_list',v_after,'total_obligation_kobo',v_total));
  RETURN jsonb_build_object('payroll_run_id',p_payroll_run_id,'employee_count',v_expected,'total_obligation_kobo',v_total);
END;
$function$;
REVOKE ALL ON FUNCTION public.update_payroll_draft_employees(uuid,uuid,uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.update_payroll_draft_employees(uuid,uuid,uuid[]) TO authenticated;
