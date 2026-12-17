CREATE OR REPLACE FUNCTION public.bulk_import_employees(p_business_id uuid,p_rows jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid();v_item jsonb;v_employee_id uuid;v_existing public.employees%ROWTYPE;v_name text;v_salary bigint;v_created integer:=0;v_updated integer:=0;v_ids jsonb:='[]'::jsonb;v_rows integer;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000';END IF;
 IF p_business_id IS NULL OR NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Only the business owner can bulk import or update employees' USING errcode='42501';END IF;
 PERFORM private.assert_business_entitlement(p_business_id,'employees.bulk_import_export',1);
 IF jsonb_typeof(p_rows)<>'array' THEN RAISE EXCEPTION 'Employee import must be a CSV row array' USING errcode='22023';END IF;
 v_rows:=jsonb_array_length(p_rows);
 IF v_rows<1 OR v_rows>100 THEN RAISE EXCEPTION 'Import between 1 and 100 employee rows at a time' USING errcode='22023';END IF;
 FOR v_item IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
  v_employee_id:=nullif(btrim(coalesce(v_item->>'employee_id','')),'')::uuid;
  v_salary:=nullif(btrim(coalesce(v_item->>'salary_kobo','')),'')::bigint;
  IF v_employee_id IS NOT NULL THEN
   SELECT * INTO v_existing FROM public.employees WHERE id=v_employee_id AND business_id=p_business_id AND archived_at IS NULL FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Employee % was not found or is archived in this business',v_employee_id USING errcode='P0002';END IF;
   IF v_salary IS NOT NULL THEN
    IF v_salary<0 THEN RAISE EXCEPTION 'Salary must be zero or greater' USING errcode='22023';END IF;
    UPDATE public.employees SET salary_kobo=v_salary,updated_at=now() WHERE id=v_employee_id AND business_id=p_business_id AND archived_at IS NULL;
   END IF;
   v_updated:=v_updated+1;
  ELSE
   v_name:=nullif(btrim(coalesce(v_item->>'full_name','')),'');
   IF v_name IS NULL THEN RAISE EXCEPTION 'Every new employee row must include a full name' USING errcode='22023';END IF;
   v_salary:=coalesce(v_salary,0);
   IF v_salary<0 THEN RAISE EXCEPTION 'Salary must be zero or greater' USING errcode='22023';END IF;
   v_employee_id:=public.create_employee(p_business_id,v_name,nullif(btrim(v_item->>'email'),''),nullif(btrim(v_item->>'phone'),''),nullif(btrim(v_item->>'job_title'),''),nullif(btrim(v_item->>'department'),''),coalesce(nullif(btrim(v_item->>'employment_type'),''),'full-time'),v_salary,coalesce(nullif(btrim(v_item->>'pay_frequency'),''),'monthly'),nullif(btrim(v_item->>'custom_interval_value'),'')::integer,nullif(btrim(v_item->>'custom_interval_unit'),''),coalesce(nullif(btrim(v_item->>'start_date'),'')::date,current_date));
   v_created:=v_created+1;
  END IF;
  v_ids:=v_ids||jsonb_build_array(v_employee_id);
 END LOOP;
 RETURN jsonb_build_object('created_count',v_created,'updated_count',v_updated,'employee_ids',v_ids);
END;
$function$;
REVOKE ALL ON FUNCTION public.bulk_import_employees(uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.bulk_import_employees(uuid,jsonb) TO authenticated;
