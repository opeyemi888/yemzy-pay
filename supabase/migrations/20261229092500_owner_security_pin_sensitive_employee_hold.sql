CREATE OR REPLACE FUNCTION private.enforce_owner_pin_recovery_hold_on_employee_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_business_id uuid;
BEGIN
 v_business_id:=CASE WHEN TG_OP='DELETE' THEN OLD.business_id ELSE NEW.business_id END;
 PERFORM private.assert_owner_sensitive_actions_available(v_business_id);
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_owner_pin_hold_employee_sensitive_update ON public.employees;
CREATE TRIGGER trg_owner_pin_hold_employee_sensitive_update
BEFORE UPDATE OF salary_kobo,pay_frequency,status,archived_at,job_title,department,employment_type,start_date,
 custom_interval_value,custom_interval_unit,payday_weekday,payday_day_of_month,payday_month_end,
 pay_schedule_anchor_date,pay_schedule_configured
ON public.employees FOR EACH ROW EXECUTE FUNCTION private.enforce_owner_pin_recovery_hold_on_employee_change();

DROP TRIGGER IF EXISTS trg_owner_pin_hold_employee_bank_details ON public.employee_bank_details;
CREATE TRIGGER trg_owner_pin_hold_employee_bank_details
BEFORE INSERT OR UPDATE OR DELETE ON public.employee_bank_details
FOR EACH ROW EXECUTE FUNCTION private.enforce_owner_pin_recovery_hold_on_employee_change();