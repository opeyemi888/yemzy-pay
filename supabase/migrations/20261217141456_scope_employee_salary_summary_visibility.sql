-- Scope the monthly salary summary to users who have salary.view permission.
CREATE OR REPLACE FUNCTION public.get_employee_summary(p_business_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid:=auth.uid();
 v_invalid_count integer;
 v_can_view_salary boolean;
 v_result jsonb;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000';END IF;
 IF p_business_id IS NULL OR NOT private.user_has_any_business_permission(p_business_id,v_actor,'employees.view') THEN RAISE EXCEPTION 'Employee viewing permission required' USING errcode='42501';END IF;
 v_can_view_salary:=private.user_has_any_business_permission(p_business_id,v_actor,'salary.view');

 WITH visible AS (
  SELECT e.id,e.status,e.archived_at,e.salary_kobo,e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.working_days,
   (private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id)
    OR EXISTS(SELECT 1 FROM public.employee_branch_assignments a WHERE a.employee_id=e.id AND a.business_id=p_business_id AND (a.valid_to IS NULL OR a.valid_to>=current_date) AND a.valid_from<=current_date AND private.user_has_business_permission(p_business_id,v_actor,'salary.view',a.branch_id,e.department_id))) AS salary_visible
  FROM public.employees e WHERE e.business_id=p_business_id AND (
   private.user_has_business_permission(p_business_id,v_actor,'employees.view',e.primary_branch_id,e.department_id)
   OR EXISTS(SELECT 1 FROM public.employee_branch_assignments a WHERE a.employee_id=e.id AND a.business_id=p_business_id AND (a.valid_to IS NULL OR a.valid_to>=current_date) AND a.valid_from<=current_date AND private.user_has_business_permission(p_business_id,v_actor,'employees.view',a.branch_id,e.department_id))
  )
 )
 SELECT count(*) FILTER(WHERE archived_at IS NULL AND status NOT IN ('active','inactive')) INTO v_invalid_count FROM visible;
 IF coalesce(v_invalid_count,0)>0 THEN RAISE EXCEPTION 'Unsupported employee status found. Summary was not calculated.' USING errcode='55000';END IF;

 WITH visible AS (
  SELECT e.status,e.archived_at,e.salary_kobo,e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.working_days,
   (private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id)
    OR EXISTS(SELECT 1 FROM public.employee_branch_assignments a WHERE a.employee_id=e.id AND a.business_id=p_business_id AND (a.valid_to IS NULL OR a.valid_to>=current_date) AND a.valid_from<=current_date AND private.user_has_business_permission(p_business_id,v_actor,'salary.view',a.branch_id,e.department_id))) AS salary_visible
  FROM public.employees e WHERE e.business_id=p_business_id AND (
   private.user_has_business_permission(p_business_id,v_actor,'employees.view',e.primary_branch_id,e.department_id)
   OR EXISTS(SELECT 1 FROM public.employee_branch_assignments a WHERE a.employee_id=e.id AND a.business_id=p_business_id AND (a.valid_to IS NULL OR a.valid_to>=current_date) AND a.valid_from<=current_date AND private.user_has_business_permission(p_business_id,v_actor,'employees.view',a.branch_id,e.department_id))
  )
 )
 SELECT jsonb_build_object(
  'total_count',count(*),
  'active_count',count(*) FILTER(WHERE archived_at IS NULL AND status='active'),
  'inactive_count',count(*) FILTER(WHERE archived_at IS NULL AND status='inactive'),
  'archived_count',count(*) FILTER(WHERE archived_at IS NOT NULL),
  'monthly_salary_kobo',CASE WHEN v_can_view_salary THEN coalesce(round(sum(CASE
   WHEN NOT salary_visible OR archived_at IS NOT NULL OR status<>'active' THEN 0::numeric
   WHEN pay_frequency='monthly' THEN coalesce(salary_kobo,0)::numeric
   WHEN pay_frequency='weekly' THEN coalesce(salary_kobo,0)::numeric*52/12
   WHEN pay_frequency='daily' THEN coalesce(salary_kobo,0)::numeric*coalesce(cardinality(working_days),5)*52/12
   WHEN pay_frequency='quarterly' THEN coalesce(salary_kobo,0)::numeric/3
   WHEN pay_frequency='custom' AND custom_interval_value>0 THEN CASE custom_interval_unit
    WHEN 'hours' THEN coalesce(salary_kobo,0)::numeric*730.5/custom_interval_value
    WHEN 'days' THEN coalesce(salary_kobo,0)::numeric*30.4375/custom_interval_value
    WHEN 'weeks' THEN coalesce(salary_kobo,0)::numeric*52/(12*custom_interval_value)
    WHEN 'months' THEN coalesce(salary_kobo,0)::numeric/custom_interval_value
    WHEN 'years' THEN coalesce(salary_kobo,0)::numeric/(12*custom_interval_value)
    ELSE 0::numeric END
   ELSE 0::numeric END)),0)::bigint ELSE NULL END
 ) INTO v_result FROM visible;
 RETURN coalesce(v_result,jsonb_build_object('total_count',0,'active_count',0,'inactive_count',0,'archived_count',0,'monthly_salary_kobo',CASE WHEN v_can_view_salary THEN 0 ELSE NULL END));
END;
$function$
REVOKE ALL ON FUNCTION public.get_employee_summary(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_employee_summary(uuid) TO authenticated;
