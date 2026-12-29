CREATE OR REPLACE FUNCTION private.enforce_owner_pin_recovery_hold_on_employee_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_business_id uuid;
BEGIN
 IF TG_TABLE_NAME='businesses' THEN
  v_business_id:=CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END;
 ELSE
  v_business_id:=CASE WHEN TG_OP='DELETE' THEN OLD.business_id ELSE NEW.business_id END;
 END IF;
 PERFORM private.assert_owner_sensitive_actions_available(v_business_id);
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_owner_pin_hold_business_sensitive_update ON public.businesses;
CREATE TRIGGER trg_owner_pin_hold_business_sensitive_update
BEFORE UPDATE OF name,email,phone,address,city,state,industry,company_size
ON public.businesses FOR EACH ROW EXECUTE FUNCTION private.enforce_owner_pin_recovery_hold_on_employee_change();