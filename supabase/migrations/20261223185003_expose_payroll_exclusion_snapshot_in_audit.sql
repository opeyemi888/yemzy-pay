CREATE OR REPLACE FUNCTION public.get_payroll_run_overview(p_business_id uuid,p_payroll_run_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_cutoff timestamptz; v_result jsonb;
BEGIN
  PERFORM private.assert_payroll_business_verified(p_business_id);
  IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF NOT private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null)
     OR NOT EXISTS (
       SELECT 1 FROM private.payroll_runs access_run
       WHERE access_run.id=p_payroll_run_id AND access_run.business_id=p_business_id
         AND private.user_can_manage_owned_business_work(p_business_id,access_run.created_by,'payroll.prepare',ARRAY['payroll.view'],null,null)
     ) THEN
    RAISE EXCEPTION 'Not authorised to view salary details' USING errcode='42501';
  END IF;
  v_cutoff:=private.payroll_history_cutoff(p_business_id);
  SELECT jsonb_build_object(
    'run',to_jsonb(r),
    'selected_employee_ids',coalesce((SELECT jsonb_agg(i.employee_id ORDER BY i.employee_name_snapshot,i.employee_id)
      FROM private.payroll_items i WHERE i.business_id=p_business_id AND i.payroll_run_id=r.id),'[]'::jsonb),
    'items_total',(SELECT count(*) FROM private.payroll_items i WHERE i.business_id=p_business_id AND i.payroll_run_id=r.id),
    'audit',coalesce((SELECT jsonb_agg(jsonb_build_object(
      'action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id,
      'before_data',a.before_data,'after_data',a.after_data
    ) ORDER BY a.created_at DESC)
    FROM private.payroll_audit_log a WHERE a.business_id=p_business_id AND a.payroll_run_id=r.id),'[]'::jsonb)
  ) INTO v_result
  FROM private.payroll_runs r
  WHERE r.id=p_payroll_run_id AND r.business_id=p_business_id
    AND (v_cutoff IS NULL OR r.period_end>=timezone('Africa/Lagos',v_cutoff)::date);
  IF v_result IS NULL THEN RAISE EXCEPTION 'Payroll record not found' USING errcode='P0002'; END IF;
  RETURN v_result;
END;
$function$;