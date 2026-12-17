-- Employee salary history, bulk employee data tools and plan-specific feature catalogue entries.
CREATE TABLE IF NOT EXISTS private.employee_salary_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  employee_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  actor_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  event_type text NOT NULL CHECK (event_type IN ('initial_snapshot','salary_or_schedule_changed')),
  old_salary_kobo bigint,new_salary_kobo bigint,old_pay_frequency text,new_pay_frequency text,
  old_custom_interval_value integer,new_custom_interval_value integer,
  old_custom_interval_unit text,new_custom_interval_unit text,
  old_pay_schedule_anchor_date date,new_pay_schedule_anchor_date date,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS employee_salary_history_business_employee_created_idx ON private.employee_salary_history(business_id,employee_id,created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS employee_salary_history_initial_snapshot_idx ON private.employee_salary_history(employee_id) WHERE event_type='initial_snapshot';
ALTER TABLE private.employee_salary_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.employee_salary_history FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.capture_employee_salary_history()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid();
BEGIN
  IF TG_OP='INSERT' THEN
    INSERT INTO private.employee_salary_history(business_id,employee_id,actor_user_id,event_type,new_salary_kobo,new_pay_frequency,new_custom_interval_value,new_custom_interval_unit,new_pay_schedule_anchor_date,created_at)
    VALUES(NEW.business_id,NEW.id,v_actor,'initial_snapshot',NEW.salary_kobo,NEW.pay_frequency,NEW.custom_interval_value,NEW.custom_interval_unit,NEW.pay_schedule_anchor_date,coalesce(NEW.created_at,now()))
    ON CONFLICT DO NOTHING;
    RETURN NEW;
  END IF;
  IF ROW(OLD.salary_kobo,OLD.pay_frequency,OLD.custom_interval_value,OLD.custom_interval_unit,OLD.pay_schedule_anchor_date)
     IS DISTINCT FROM ROW(NEW.salary_kobo,NEW.pay_frequency,NEW.custom_interval_value,NEW.custom_interval_unit,NEW.pay_schedule_anchor_date) THEN
    INSERT INTO private.employee_salary_history(business_id,employee_id,actor_user_id,event_type,old_salary_kobo,new_salary_kobo,old_pay_frequency,new_pay_frequency,old_custom_interval_value,new_custom_interval_value,old_custom_interval_unit,new_custom_interval_unit,old_pay_schedule_anchor_date,new_pay_schedule_anchor_date)
    VALUES(NEW.business_id,NEW.id,v_actor,'salary_or_schedule_changed',OLD.salary_kobo,NEW.salary_kobo,OLD.pay_frequency,NEW.pay_frequency,OLD.custom_interval_value,NEW.custom_interval_value,OLD.custom_interval_unit,NEW.custom_interval_unit,OLD.pay_schedule_anchor_date,NEW.pay_schedule_anchor_date);
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.capture_employee_salary_history() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS employee_salary_history_capture_trigger ON public.employees;
CREATE TRIGGER employee_salary_history_capture_trigger AFTER INSERT OR UPDATE ON public.employees FOR EACH ROW EXECUTE FUNCTION private.capture_employee_salary_history();

INSERT INTO private.employee_salary_history(business_id,employee_id,actor_user_id,event_type,new_salary_kobo,new_pay_frequency,new_custom_interval_value,new_custom_interval_unit,new_pay_schedule_anchor_date,created_at)
SELECT e.business_id,e.id,NULL,'initial_snapshot',e.salary_kobo,e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.pay_schedule_anchor_date,coalesce(e.created_at,now())
FROM public.employees e
WHERE NOT EXISTS(SELECT 1 FROM private.employee_salary_history h WHERE h.employee_id=e.id AND h.event_type='initial_snapshot');

INSERT INTO public.feature_catalog(feature_key,display_name,value_type,unit,description,is_active,category,sort_order)
VALUES
 ('employees.salary_history','Employee salary history','boolean',NULL,'Historical salary and pay-frequency changes for each employee.',true,'workforce',180),
 ('employees.bulk_import_export','Bulk employee import, editing and export','boolean',NULL,'Import new employees, update employee pay details in bulk, and export employee records.',true,'workforce',181),
 ('reports.export_pdf_excel','PDF and Excel report exports','boolean',NULL,'Export advanced payroll and financial reports to PDF and Excel formats.',true,'analytics',182),
 ('notifications.advanced','Advanced payroll and workforce notifications','boolean',NULL,'Advanced payroll, employee and organisation activity notifications.',true,'notifications',183)
ON CONFLICT(feature_key) DO UPDATE SET display_name=EXCLUDED.display_name,value_type=EXCLUDED.value_type,unit=EXCLUDED.unit,description=EXCLUDED.description,is_active=EXCLUDED.is_active,category=EXCLUDED.category,sort_order=EXCLUDED.sort_order;

INSERT INTO public.subscription_plan_entitlements(plan_id,feature_key,is_enabled,limit_value,config)
SELECT p.id,f.feature_key,(p.plan_code IN ('professional','business')),NULL,'{}'::jsonb
FROM public.subscription_plans p CROSS JOIN (VALUES('employees.salary_history'),('employees.bulk_import_export'),('reports.export_pdf_excel'),('notifications.advanced')) AS f(feature_key)
WHERE p.is_active=true
ON CONFLICT(plan_id,feature_key) DO UPDATE SET is_enabled=EXCLUDED.is_enabled,limit_value=EXCLUDED.limit_value,config=EXCLUDED.config,updated_at=now();

CREATE OR REPLACE FUNCTION public.get_employee_salary_history(p_business_id uuid,p_employee_id uuid)
RETURNS TABLE(id uuid,event_type text,old_salary_kobo bigint,new_salary_kobo bigint,old_pay_frequency text,new_pay_frequency text,old_custom_interval_value integer,new_custom_interval_value integer,old_custom_interval_unit text,new_custom_interval_unit text,old_pay_schedule_anchor_date date,new_pay_schedule_anchor_date date,changed_by text,created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid();v_branch uuid;v_department uuid;v_cutoff timestamptz;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000';END IF;
 SELECT e.primary_branch_id,e.department_id INTO v_branch,v_department FROM public.employees e WHERE e.id=p_employee_id AND e.business_id=p_business_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Employee not found in this business' USING errcode='P0002';END IF;
 IF NOT private.user_has_business_permission(p_business_id,v_actor,'salary.view',v_branch,v_department) THEN RAISE EXCEPTION 'Salary viewing permission required' USING errcode='42501';END IF;
 PERFORM private.assert_business_entitlement(p_business_id,'employees.salary_history',1);
 v_cutoff:=private.payroll_history_cutoff(p_business_id);
 RETURN QUERY SELECT h.id,h.event_type,h.old_salary_kobo,h.new_salary_kobo,h.old_pay_frequency,h.new_pay_frequency,h.old_custom_interval_value,h.new_custom_interval_value,h.old_custom_interval_unit,h.new_custom_interval_unit,h.old_pay_schedule_anchor_date,h.new_pay_schedule_anchor_date,coalesce(p.full_name,'System / original record')::text,h.created_at
 FROM private.employee_salary_history h LEFT JOIN public.profiles p ON p.id=h.actor_user_id
 WHERE h.business_id=p_business_id AND h.employee_id=p_employee_id AND (v_cutoff IS NULL OR h.created_at>=v_cutoff)
 ORDER BY h.created_at DESC LIMIT 100;
END;
$function$;
REVOKE ALL ON FUNCTION public.get_employee_salary_history(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_employee_salary_history(uuid,uuid) TO authenticated;
