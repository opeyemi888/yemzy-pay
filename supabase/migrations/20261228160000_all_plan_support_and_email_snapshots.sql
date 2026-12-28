-- All-plan support access, immutable plan snapshots, ticket references and email delivery tracking.
ALTER TABLE private.enterprise_service_requests
  ADD COLUMN IF NOT EXISTS support_reference text,
  ADD COLUMN IF NOT EXISTS plan_code text,
  ADD COLUMN IF NOT EXISTS submitter_email text,
  ADD COLUMN IF NOT EXISTS submitter_name text,
  ADD COLUMN IF NOT EXISTS business_name text,
  ADD COLUMN IF NOT EXISTS support_notification_status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS customer_ack_status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS support_notification_sent_at timestamptz,
  ADD COLUMN IF NOT EXISTS customer_ack_sent_at timestamptz,
  ADD COLUMN IF NOT EXISTS email_last_error text;

UPDATE private.enterprise_service_requests
SET support_reference = 'YP-' || upper(substr(replace(id::text, '-', ''), 1, 10))
WHERE support_reference IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS enterprise_service_requests_support_reference_uidx
  ON private.enterprise_service_requests(support_reference);

ALTER TABLE private.enterprise_service_requests
  ADD CONSTRAINT enterprise_service_requests_support_email_status_check
  CHECK (support_notification_status IN ('pending','sent','failed')
     AND customer_ack_status IN ('pending','sent','failed'));

CREATE OR REPLACE FUNCTION public.create_plan_support_request(
  p_business_id uuid, p_category text, p_subject text, p_description text
)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_entitlement record;
  v_plan_code text;
  v_support_level text;
  v_priority text;
  v_id uuid;
  v_reference text;
  v_submitter_email text;
  v_submitter_name text;
  v_business_name text;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Business owner access required' USING errcode='42501'; END IF;

  SELECT * INTO v_entitlement
  FROM private.resolve_business_entitlement(p_business_id, 'payroll.bulk_workspace');
  IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000'; END IF;

  v_plan_code := CASE WHEN v_entitlement.plan_code IN ('business','enterprise') THEN 'business' ELSE v_entitlement.plan_code END;
  v_support_level := coalesce(v_entitlement.config->>'support_level', 'standard');
  v_priority := CASE
    WHEN v_plan_code = 'business' THEN 'urgent'
    WHEN v_plan_code = 'professional' THEN 'high'
    ELSE 'normal'
  END;

  IF p_category NOT IN ('account_management','onboarding','training','data_migration','technical_support','billing','other') THEN
    RAISE EXCEPTION 'Unsupported support request category' USING errcode='22023';
  END IF;
  IF p_subject IS NULL OR char_length(btrim(p_subject)) NOT BETWEEN 4 AND 150 THEN
    RAISE EXCEPTION 'Subject must contain 4 to 150 characters' USING errcode='22023';
  END IF;
  IF p_description IS NULL OR char_length(btrim(p_description)) NOT BETWEEN 10 AND 5000 THEN
    RAISE EXCEPTION 'Description must contain 10 to 5000 characters' USING errcode='22023';
  END IF;

  SELECT coalesce(nullif(u.email,''), nullif(p.email,'')),
         coalesce(nullif(p.full_name,''), nullif(u.raw_user_meta_data->>'full_name',''), 'YEMZY PAY customer'),
         b.name
    INTO v_submitter_email, v_submitter_name, v_business_name
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  JOIN public.businesses b ON b.id = p_business_id
  WHERE u.id = v_actor;

  IF v_submitter_email IS NULL THEN
    RAISE EXCEPTION 'A verified account email is required to submit support requests' USING errcode='22023';
  END IF;

  v_reference := 'YP-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));

  INSERT INTO private.enterprise_service_requests(
    business_id, created_by, category, subject, description, priority,
    support_reference, plan_code, submitter_email, submitter_name, business_name
  )
  VALUES (
    p_business_id, v_actor, p_category, btrim(p_subject), btrim(p_description), v_priority,
    v_reference, v_plan_code, v_submitter_email, v_submitter_name, v_business_name
  )
  RETURNING id INTO v_id;

  INSERT INTO private.business_platform_audit_log(
    business_id, actor_user_id, action, entity_type, entity_id, after_data
  )
  VALUES (
    p_business_id, v_actor, 'plan.support_request_created', 'support_request', v_id,
    jsonb_build_object(
      'ticket_reference', v_reference, 'category', p_category,
      'subject', btrim(p_subject), 'priority', v_priority,
      'plan_code', v_plan_code, 'support_level', v_support_level
    )
  );
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_plan_support_requests(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_entitlement record;
  v_support_level text;
  v_plan_code text;
  v_requests jsonb;
  v_enterprise jsonb := NULL;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Business owner access required' USING errcode='42501'; END IF;

  SELECT * INTO v_entitlement
  FROM private.resolve_business_entitlement(p_business_id, 'payroll.bulk_workspace');
  IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000'; END IF;

  v_plan_code := CASE WHEN v_entitlement.plan_code IN ('business','enterprise') THEN 'business' ELSE v_entitlement.plan_code END;
  v_support_level := coalesce(v_entitlement.config->>'support_level', 'standard');

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',s.id,'support_reference',s.support_reference,'plan_code',s.plan_code,
    'category',s.category,'subject',s.subject,'description',s.description,
    'priority',s.priority,'status',s.status,'resolution_summary',s.resolution_summary,
    'created_at',s.created_at,'updated_at',s.updated_at,
    'support_notification_status',s.support_notification_status,
    'customer_ack_status',s.customer_ack_status
  ) ORDER BY s.created_at DESC),'[]'::jsonb)
  INTO v_requests
  FROM private.enterprise_service_requests s
  WHERE s.business_id=p_business_id AND s.created_by=v_actor;

  IF v_plan_code = 'business' THEN
    v_enterprise := public.get_enterprise_service_workspace(p_business_id);
  END IF;

  RETURN jsonb_build_object(
    'support_level',v_support_level,'plan_code',v_plan_code,
    'requests',v_requests,'enterprise_workspace',v_enterprise
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_support_request_email_payload(p_request_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_payload jsonb;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  SELECT jsonb_build_object(
    'id',s.id,'support_reference',s.support_reference,'plan_code',s.plan_code,
    'submitter_email',s.submitter_email,'submitter_name',s.submitter_name,
    'business_name',s.business_name,'category',s.category,'subject',s.subject,
    'description',s.description,'priority',s.priority,'created_at',s.created_at,
    'support_notification_status',s.support_notification_status,
    'customer_ack_status',s.customer_ack_status
  )
  INTO v_payload
  FROM private.enterprise_service_requests s
  WHERE s.id=p_request_id AND s.created_by=v_actor
    AND public.is_business_owner(s.business_id);

  IF v_payload IS NULL THEN RAISE EXCEPTION 'Support request not found' USING errcode='P0002'; END IF;
  RETURN v_payload;
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_support_email_delivery(
  p_request_id uuid, p_email_kind text, p_status text, p_error text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_actor uuid := auth.uid(); v_updated integer;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF p_email_kind NOT IN ('support_notification','customer_acknowledgement')
     OR p_status NOT IN ('sent','failed') THEN
    RAISE EXCEPTION 'Invalid email delivery update' USING errcode='22023';
  END IF;

  IF p_email_kind='support_notification' THEN
    UPDATE private.enterprise_service_requests
      SET support_notification_status=p_status,
          support_notification_sent_at=CASE WHEN p_status='sent' THEN now() ELSE support_notification_sent_at END,
          email_last_error=CASE WHEN p_status='failed' THEN left(coalesce(p_error,'Email delivery failed'),500) ELSE email_last_error END,
          updated_at=now()
    WHERE id=p_request_id AND created_by=v_actor
      AND public.is_business_owner(business_id);
  ELSE
    UPDATE private.enterprise_service_requests
      SET customer_ack_status=p_status,
          customer_ack_sent_at=CASE WHEN p_status='sent' THEN now() ELSE customer_ack_sent_at END,
          email_last_error=CASE WHEN p_status='failed' THEN left(coalesce(p_error,'Email delivery failed'),500) ELSE email_last_error END,
          updated_at=now()
    WHERE id=p_request_id AND created_by=v_actor
      AND public.is_business_owner(business_id);
  END IF;
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated=1;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_plan_support_request(uuid,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_plan_support_request(uuid,text,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.get_my_plan_support_requests(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_plan_support_requests(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.get_support_request_email_payload(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_support_request_email_payload(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.record_support_email_delivery(uuid,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_support_email_delivery(uuid,text,text,text) TO authenticated;
