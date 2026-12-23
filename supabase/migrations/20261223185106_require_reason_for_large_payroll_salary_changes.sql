CREATE OR REPLACE FUNCTION public.update_payroll_draft_item_amounts_with_version(
  p_business_id uuid,p_payroll_run_id uuid,p_payroll_item_id uuid,
  p_base_salary_kobo bigint,p_allowances_kobo bigint,p_deductions_kobo bigint,
  p_expected_version bigint,p_reason text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_user uuid:=auth.uid(); v_current bigint; v_result jsonb; v_new_version bigint;
  v_old_salary bigint; v_requires_reason boolean:=false;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF NOT private.user_has_business_permission(p_business_id,v_user,'payroll.edit_amounts',null,null) THEN
    RAISE EXCEPTION 'You do not have permission to edit payroll salary details' USING errcode='42501';
  END IF;
  SELECT version INTO v_current FROM private.payroll_runs
  WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payroll record not found' USING errcode='P0002'; END IF;
  IF p_expected_version IS NULL OR p_expected_version<>v_current THEN
    RAISE EXCEPTION 'This payroll changed while you were editing. Reload the latest version before saving.' USING errcode='40001';
  END IF;
  SELECT base_salary_kobo INTO v_old_salary FROM private.payroll_items
  WHERE id=p_payroll_item_id AND payroll_run_id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payroll employee record not found' USING errcode='P0002'; END IF;
  v_requires_reason:=CASE
    WHEN coalesce(v_old_salary,0)=0 THEN coalesce(p_base_salary_kobo,0)>0
    ELSE abs(coalesce(p_base_salary_kobo,0)-v_old_salary)::numeric/v_old_salary::numeric>=0.20
  END;
  IF v_requires_reason AND length(btrim(coalesce(p_reason,'')))<10 THEN
    RAISE EXCEPTION 'A salary change of 20 percent or more requires a reason of at least 10 characters.' USING errcode='22023';
  END IF;
  IF p_reason IS NOT NULL AND length(btrim(p_reason))>500 THEN
    RAISE EXCEPTION 'The salary change reason must not exceed 500 characters.' USING errcode='22023';
  END IF;
  v_result:=public.update_payroll_draft_item_amounts(
    p_business_id,p_payroll_run_id,p_payroll_item_id,
    p_base_salary_kobo,p_allowances_kobo,p_deductions_kobo
  );
  IF v_requires_reason THEN
    INSERT INTO private.payroll_audit_log(
      business_id,payroll_run_id,actor_user_id,action,before_data,after_data,reason
    ) VALUES(
      p_business_id,p_payroll_run_id,v_user,'salary_change_reason',
      jsonb_build_object('base_salary_kobo',v_old_salary),
      jsonb_build_object(
        'base_salary_kobo',p_base_salary_kobo,
        'change_percent',CASE WHEN v_old_salary=0 THEN NULL
          ELSE round(abs(p_base_salary_kobo-v_old_salary)::numeric/v_old_salary::numeric*100,2) END
      ),btrim(p_reason)
    );
  END IF;
  UPDATE private.payroll_runs SET version=version+1,updated_at=now()
  WHERE id=p_payroll_run_id AND business_id=p_business_id RETURNING version INTO v_new_version;
  RETURN coalesce(v_result,'{}'::jsonb)||jsonb_build_object('version',v_new_version);
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_payroll_draft_item_amounts_with_version(
  p_business_id uuid,p_payroll_run_id uuid,p_payroll_item_id uuid,
  p_base_salary_kobo bigint,p_allowances_kobo bigint,p_deductions_kobo bigint,
  p_expected_version bigint
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
  RETURN public.update_payroll_draft_item_amounts_with_version(
    p_business_id,p_payroll_run_id,p_payroll_item_id,
    p_base_salary_kobo,p_allowances_kobo,p_deductions_kobo,p_expected_version,NULL::text
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.update_payroll_draft_item_amounts_with_version(uuid,uuid,uuid,bigint,bigint,bigint,bigint,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_payroll_draft_item_amounts_with_version(uuid,uuid,uuid,bigint,bigint,bigint,bigint,text) TO authenticated;