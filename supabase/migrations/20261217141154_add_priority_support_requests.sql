-- Priority support for Professional and Business/Enterprise subscriptions.
CREATE OR REPLACE FUNCTION public.create_plan_support_request(p_business_id uuid,p_category text,p_subject text,p_description text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid();v_entitlement record;v_support_level text;v_priority text;v_id uuid;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000';END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Business owner access required' USING errcode='42501';END IF;
 SELECT * INTO v_entitlement FROM private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
 IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000';END IF;
 v_support_level:=v_entitlement.config->>'support_level';
 IF v_support_level NOT IN ('high_priority','dedicated_account_management') THEN RAISE EXCEPTION 'Priority support is available on Professional and Business/Enterprise plans' USING errcode='42501';END IF;
 IF p_category NOT IN ('account_management','onboarding','training','data_migration','technical_support','billing','other') THEN RAISE EXCEPTION 'Unsupported support request category' USING errcode='22023';END IF;
 IF p_subject IS NULL OR char_length(btrim(p_subject)) NOT BETWEEN 4 AND 150 THEN RAISE EXCEPTION 'Subject must contain 4 to 150 characters' USING errcode='22023';END IF;
 IF p_description IS NULL OR char_length(btrim(p_description)) NOT BETWEEN 10 AND 5000 THEN RAISE EXCEPTION 'Description must contain 10 to 5000 characters' USING errcode='22023';END IF;
 v_priority:=CASE WHEN v_support_level='dedicated_account_management' THEN 'urgent' ELSE 'high' END;
 INSERT INTO private.enterprise_service_requests(business_id,created_by,category,subject,description,priority) VALUES(p_business_id,v_actor,p_category,btrim(p_subject),btrim(p_description),v_priority) RETURNING id INTO v_id;
 INSERT INTO private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data) VALUES(p_business_id,v_actor,'plan.support_request_created','support_request',v_id,jsonb_build_object('category',p_category,'subject',btrim(p_subject),'priority',v_priority,'support_level',v_support_level));
 RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_plan_support_request(uuid,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.create_plan_support_request(uuid,text,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_plan_support_requests(p_business_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid();v_entitlement record;v_support_level text;v_requests jsonb;v_enterprise jsonb:=NULL;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000';END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Business owner access required' USING errcode='42501';END IF;
 SELECT * INTO v_entitlement FROM private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
 IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000';END IF;
 v_support_level:=v_entitlement.config->>'support_level';
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'category',s.category,'subject',s.subject,'description',s.description,'priority',s.priority,'status',s.status,'resolution_summary',s.resolution_summary,'created_at',s.created_at,'updated_at',s.updated_at) ORDER BY s.created_at DESC),'[]'::jsonb)
 INTO v_requests FROM private.enterprise_service_requests s WHERE s.business_id=p_business_id AND s.created_by=v_actor;
 IF v_support_level='dedicated_account_management' THEN v_enterprise:=public.get_enterprise_service_workspace(p_business_id);END IF;
 RETURN jsonb_build_object('support_level',v_support_level,'requests',v_requests,'enterprise_workspace',v_enterprise);
END;
$function$;
REVOKE ALL ON FUNCTION public.get_my_plan_support_requests(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_my_plan_support_requests(uuid) TO authenticated;
