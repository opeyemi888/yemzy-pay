CREATE OR REPLACE FUNCTION public.update_payroll_draft_employees_with_version(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_employee_ids uuid[],
  p_expected_version bigint,
  p_exclusion_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_current bigint;
  v_result jsonb;
  v_new_version bigint;
  v_excluded uuid[];
  v_excluded_snapshots jsonb := '[]'::jsonb;
  v_snapshot jsonb;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING errcode='28000';
  END IF;

  IF NOT private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null)
     OR NOT private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) THEN
    RAISE EXCEPTION 'You do not have permission to edit this payroll employee selection' USING errcode='42501';
  END IF;

  SELECT version INTO v_current
  FROM private.payroll_runs
  WHERE id=p_payroll_run_id AND business_id=p_business_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payroll record not found' USING errcode='P0002';
  END IF;

  IF p_expected_version IS NULL OR p_expected_version<>v_current THEN
    RAISE EXCEPTION 'This payroll changed while you were editing. Reload the latest version before saving.' USING errcode='40001';
  END IF;

  SELECT coalesce(array_agg(i.employee_id ORDER BY i.employee_id),array[]::uuid[])
  INTO v_excluded
  FROM private.payroll_items i
  WHERE i.business_id=p_business_id
    AND i.payroll_run_id=p_payroll_run_id
    AND NOT (i.employee_id=ANY(coalesce(p_employee_ids,array[]::uuid[])));

  IF cardinality(v_excluded)>0 AND length(btrim(coalesce(p_exclusion_reason,'')))<10 THEN
    RAISE EXCEPTION 'Provide a reason of at least 10 characters for excluding employees from this payroll.' USING errcode='22023';
  END IF;

  -- Retain the full immutable item snapshot before the legacy selection routine removes the row.
  SELECT coalesce(
    jsonb_agg(to_jsonb(i) ORDER BY i.employee_name_snapshot,i.employee_id),
    '[]'::jsonb
  )
  INTO v_excluded_snapshots
  FROM private.payroll_items i
  WHERE i.business_id=p_business_id
    AND i.payroll_run_id=p_payroll_run_id
    AND i.employee_id=ANY(v_excluded);

  v_result := public.update_payroll_draft_employees(
    p_business_id,p_payroll_run_id,p_employee_ids
  );

  IF cardinality(v_excluded)>0 THEN
    FOR v_snapshot IN
      SELECT value FROM jsonb_array_elements(v_excluded_snapshots)
    LOOP
      INSERT INTO private.payroll_audit_log(
        business_id,payroll_run_id,actor_user_id,action,before_data,after_data,reason
      )
      VALUES(
        p_business_id,p_payroll_run_id,v_user,'employee_excluded_from_draft',
        jsonb_build_object(
          'employee_id',v_snapshot->'employee_id',
          'payroll_item_snapshot',v_snapshot
        ),
        jsonb_build_object(
          'excluded',true,
          'selected_employee_count',cardinality(p_employee_ids),
          'snapshot_retained',true
        ),
        btrim(p_exclusion_reason)
      );
    END LOOP;
  END IF;

  UPDATE private.payroll_runs
  SET version=version+1,updated_at=now()
  WHERE id=p_payroll_run_id AND business_id=p_business_id
  RETURNING version INTO v_new_version;

  RETURN coalesce(v_result,'{}'::jsonb)||jsonb_build_object(
    'version',v_new_version,
    'excluded_employee_count',cardinality(v_excluded),
    'excluded_snapshots_retained',cardinality(v_excluded)
  );
END;
$function$;
