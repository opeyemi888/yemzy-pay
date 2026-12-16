-- Development plan enforcement hardening: core limits, draft modes and history windows.
-- Function definitions are the exact deployed Development versions.

CREATE OR REPLACE FUNCTION private.resolve_business_entitlement(p_business_id uuid, p_feature_key text)
 RETURNS TABLE(plan_code text, entitlements_enforced boolean, is_enabled boolean, limit_value bigint, config jsonb, configured boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    p.plan_code,
    p.entitlements_enforced,
    coalesce(o.is_enabled, e.is_enabled, false),
    coalesce(o.limit_value, e.limit_value),
    coalesce(o.config, e.config, '{}'::jsonb),
    (e.plan_id is not null or o.id is not null)
  from public.business_subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  left join public.subscription_plan_entitlements e
    on e.plan_id = p.id and e.feature_key = p_feature_key
  left join lateral (
    select x.*
    from public.business_entitlement_overrides x
    where x.business_id = p_business_id
      and x.feature_key = p_feature_key
      and x.starts_at <= now()
      and (x.ends_at is null or x.ends_at > now())
    order by x.starts_at desc, x.created_at desc
    limit 1
  ) o on true
  where s.business_id = p_business_id
    and s.status in ('trialing','active','past_due','paused')
  order by s.created_at desc
  limit 1;
$function$


CREATE OR REPLACE FUNCTION private.assert_business_entitlement(p_business_id uuid, p_feature_key text, p_requested_quantity bigint DEFAULT NULL::bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_entitlement record;
begin
  select * into v_entitlement
  from private.resolve_business_entitlement(p_business_id,p_feature_key);

  if not found then
    raise exception 'Business subscription is not configured'
      using errcode = '55000';
  end if;

  if not coalesce(v_entitlement.entitlements_enforced,false) then
    return;
  end if;

  if not coalesce(v_entitlement.configured,false) then
    raise exception 'This feature has not been configured for the current subscription plan'
      using errcode = '42501';
  end if;

  if not coalesce(v_entitlement.is_enabled,false) then
    raise exception 'This feature is not included in the current subscription plan'
      using errcode = '42501';
  end if;

  if v_entitlement.limit_value is not null
     and p_requested_quantity is not null
     and p_requested_quantity > v_entitlement.limit_value then
    raise exception 'This action exceeds the current subscription plan limit'
      using errcode = '54000';
  end if;
end;
$function$


CREATE OR REPLACE FUNCTION private.assert_payroll_workspace(p_business_id uuid, p_expected_draft_mode text, p_employee_count bigint DEFAULT NULL::bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_entitlement record;
  v_run_limit bigint;
begin
  select * into v_entitlement
  from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');

  if not found then
    raise exception 'Business subscription is not configured'
      using errcode = '55000';
  end if;

  if not coalesce(v_entitlement.entitlements_enforced,false) then
    return;
  end if;

  perform private.assert_business_entitlement(p_business_id,'payroll.bulk_workspace',1);

  if v_entitlement.config->>'draft_mode' is distinct from p_expected_draft_mode then
    raise exception 'This payroll draft mode is not available on the current subscription plan'
      using errcode = '42501';
  end if;

  if p_employee_count is not null then
    if p_expected_draft_mode = 'per_employee' and p_employee_count <> 1 then
      raise exception 'The Free plan requires one employee per payroll draft'
        using errcode = '54000';
    end if;

    if v_entitlement.config->>'payroll_run_employee_limit' is not null then
      begin
        v_run_limit := (v_entitlement.config->>'payroll_run_employee_limit')::bigint;
      exception when others then
        raise exception 'Payroll employee limit configuration is invalid'
          using errcode = '55000';
      end;

      if v_run_limit < 1 then
        raise exception 'Payroll employee limit configuration is invalid'
          using errcode = '55000';
      end if;

      if p_employee_count > v_run_limit then
        raise exception 'This payroll exceeds the employee limit for the current subscription plan'
          using errcode = '54000';
      end if;
    end if;
  end if;
end;
$function$


CREATE OR REPLACE FUNCTION private.payroll_history_cutoff(p_business_id uuid)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_entitlement record;
  v_months integer;
begin
  select * into v_entitlement
  from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');

  if not found then
    raise exception 'Business subscription is not configured'
      using errcode = '55000';
  end if;

  if not coalesce(v_entitlement.entitlements_enforced,false) then
    return null;
  end if;

  perform private.assert_business_entitlement(p_business_id,'payroll.bulk_workspace',1);

  begin
    v_months := nullif(v_entitlement.config->>'payroll_history_months','')::integer;
  exception when others then
    raise exception 'Payroll history configuration is invalid'
      using errcode = '55000';
  end;

  if v_months is null or v_months < 1 or v_months > 120 then
    raise exception 'Payroll history configuration is incomplete or invalid'
      using errcode = '55000';
  end if;

  return now() - make_interval(months => v_months);
end;
$function$


CREATE OR REPLACE FUNCTION public.create_employee(p_business_id uuid, p_full_name text, p_email text, p_phone text, p_job_title text, p_department text, p_employment_type text, p_salary_kobo bigint, p_pay_frequency text, p_custom_interval_value integer, p_custom_interval_unit text, p_start_date date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

                                                DECLARE
                                                    v_user_id UUID;
                                                        v_employee_id UUID;
                                                            v_email TEXT;
                                                                v_constraint_name TEXT;

                                                                BEGIN

                                                                    -- Authentication
                                                                        v_user_id := auth.uid();

                                                                            IF v_user_id IS NULL THEN
                                                                                    RAISE EXCEPTION 'Authentication required'
                                                                                                USING ERRCODE = '28000';
                                                                                                    END IF;

                                                                                                        -- Business ownership
                                                                                                            IF p_business_id IS NULL
                                                                                                                   OR NOT private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',NULL,NULL) OR NOT private.user_has_business_permission(p_business_id,auth.uid(),'salary.manage',NULL,NULL) THEN
                                                                                                                           RAISE EXCEPTION
                                                                                                                                       'You are not authorised to add employees to this business'
                                                                                                                                                   USING ERRCODE = '42501';
                                                                                                                                                       END IF;

                                                                                                                                                           PERFORM 1 FROM public.businesses WHERE id=p_business_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Business not found' USING ERRCODE='P0002'; END IF;
PERFORM private.assert_business_entitlement(p_business_id,'workforce.employee_limit',(SELECT count(*)+1 FROM public.employees WHERE business_id=p_business_id));
-- Required full name
                                                                                                                                                               IF p_full_name IS NULL OR BTRIM(p_full_name) = '' THEN
                                                                                                                                                                       RAISE EXCEPTION 'Employee full name is required'
                                                                                                                                                                                   USING ERRCODE = '22023';
                                                                                                                                                                                       END IF;

                                                                                                                                                                                           -- Employment type
                                                                                                                                                                                               IF p_employment_type IS NULL
                                                                                                                                                                                                      OR p_employment_type NOT IN (
                                                                                                                                                                                                                 'full-time',
                                                                                                                                                                                                                            'part-time',
                                                                                                                                                                                                                                       'contract'
                                                                                                                                                                                                                                              ) THEN
                                                                                                                                                                                                                                                      RAISE EXCEPTION 'Invalid employment type'
                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                      END IF;

                                                                                                                                                                                                                                                                          -- Salary validation
                                                                                                                                                                                                                                                                              IF p_salary_kobo IS NULL OR p_salary_kobo < 0 THEN
                                                                                                                                                                                                                                                                                      RAISE EXCEPTION 'Salary must be zero or greater'
                                                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                      END IF;

                                                                                                                                                                                                                                                                                                          -- Salary frequency validation
                                                                                                                                                                                                                                                                                                              IF p_pay_frequency IS NULL
                                                                                                                                                                                                                                                                                                                     OR p_pay_frequency NOT IN (
                                                                                                                                                                                                                                                                                                                                'daily',
                                                                                                                                                                                                                                                                                                                                           'weekly',
                                                                                                                                                                                                                                                                                                                                                      'monthly',
                                                                                                                                                                                                                                                                                                                                                                 'quarterly',
                                                                                                                                                                                                                                                                                                                                                                            'custom'
                                                                                                                                                                                                                                                                                                                                                                                   ) THEN
                                                                                                                                                                                                                                                                                                                                                                                           RAISE EXCEPTION 'Invalid salary frequency'
                                                                                                                                                                                                                                                                                                                                                                                                       USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                           END IF;

                                                                                                                                                                                                                                                                                                                                                                                                               -- Custom interval validation
                                                                                                                                                                                                                                                                                                                                                                                                                   IF p_pay_frequency = 'custom' THEN

                                                                                                                                                                                                                                                                                                                                                                                                                           IF p_custom_interval_value IS NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                      OR p_custom_interval_unit IS NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE EXCEPTION 'Custom salary interval is required'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  IF NOT (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              CASE p_custom_interval_unit
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              WHEN 'hours' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_custom_interval_value BETWEEN 24 AND 17520
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  WHEN 'days' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_custom_interval_value BETWEEN 1 AND 730
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      WHEN 'weeks' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          p_custom_interval_value BETWEEN 1 AND 104
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          WHEN 'months' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_custom_interval_value BETWEEN 1 AND 24
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              WHEN 'years' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_custom_interval_value BETWEEN 1 AND 2
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  ELSE FALSE
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              END
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      ) THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  'Custom interval must be between 24 hours and 2 years'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              ELSE

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      IF p_custom_interval_value IS NOT NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 OR p_custom_interval_unit IS NOT NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             'Custom interval is only allowed for custom frequency'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             -- Normalize email
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 v_email := NULLIF(LOWER(BTRIM(p_email)), '');

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     -- Validate email when provided
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         IF v_email IS NOT NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                AND v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        RAISE EXCEPTION 'Please provide a valid email address'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            -- Friendly duplicate email check
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                IF v_email IS NOT NULL AND EXISTS (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        SELECT 1
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                FROM public.employees e
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        WHERE e.business_id = p_business_id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  AND LOWER(BTRIM(e.email)) = v_email
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      ) THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          'An employee with this email already exists in this business'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      USING ERRCODE = '23505';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              -- Insert employee
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  BEGIN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          INSERT INTO public.employees (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  full_name,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              email,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          phone,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      job_title,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  department,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              employment_type,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          salary_kobo,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      pay_frequency,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  custom_interval_value,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              custom_interval_unit,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          start_date,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      status,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  created_by
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  VALUES (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          BTRIM(p_full_name),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      v_email,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  NULLIF(BTRIM(p_phone), ''),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              NULLIF(BTRIM(p_job_title), ''),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          NULLIF(BTRIM(p_department), ''),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_employment_type,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_salary_kobo,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_pay_frequency,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          p_custom_interval_value,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_custom_interval_unit,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_start_date,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              'active',
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          v_user_id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          RETURNING id INTO v_employee_id;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      WHEN unique_violation THEN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  GET STACKED DIAGNOSTICS
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  v_constraint_name = CONSTRAINT_NAME;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              IF v_constraint_name =
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              'employees_business_email_unique_idx' THEN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  'An employee with this email already exists in this business'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      USING ERRCODE = '23505';

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  ELSE
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  END;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      RETURN v_employee_id;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      $function$


CREATE OR REPLACE FUNCTION public.set_employee_status(p_business_id uuid, p_employee_id uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_archived_at timestamptz; v_branch_id uuid; v_department_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_status not in ('active','inactive') then raise exception 'Status must be active or inactive' using errcode='22023'; end if;
 select archived_at,primary_branch_id,department_id into v_archived_at,v_branch_id,v_department_id
 from public.employees where id=p_employee_id and business_id=p_business_id for update;
 if not found then raise exception 'Employee not found in this business' using errcode='P0002'; end if;
 if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',v_branch_id,v_department_id) then
  raise exception 'Employee management permission required for this employee' using errcode='42501';
 end if;
 if v_archived_at is not null then raise exception 'Restore this archived employee before changing status' using errcode='22023'; end if;
 
 update public.employees set status=p_status,updated_at=now() where id=p_employee_id and business_id=p_business_id;
end; $function$


CREATE OR REPLACE FUNCTION public.create_payroll_draft(p_business_id uuid, p_period_start date, p_period_end date, p_pay_frequency text DEFAULT 'monthly'::text, p_custom_interval_value integer DEFAULT NULL::integer, p_custom_interval_unit text DEFAULT NULL::text, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_sandbox boolean := false;
  v_run_id uuid;
  v_selected_count integer;
  v_total bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid business and payroll period are required' using errcode='22023';
  end if;
  if coalesce(p_pay_frequency, '') not in ('daily','weekly','monthly','quarterly','custom') then
    raise exception 'Invalid payroll frequency' using errcode='22023';
  end if;
  if p_pay_frequency='custom' then
    if p_custom_interval_value is null or p_custom_interval_value<1 or p_custom_interval_value>17520
       or p_custom_interval_unit not in ('hours','days','weeks','months','years') then
      raise exception 'A valid custom payroll interval is required' using errcode='22023';
    end if;
  elsif p_custom_interval_value is not null or p_custom_interval_unit is not null then
    raise exception 'Custom interval values are only valid for custom payroll frequency' using errcode='22023';
  end if;
  select bm.role into v_role from public.business_members bm
   where bm.business_id=p_business_id and bm.user_id=v_user;
  if coalesce(v_role,'') <> 'owner' then
    raise exception 'Only the business owner can prepare payroll until team salary permissions are configured' using errcode='42501';
  end if;
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    if coalesce(public.is_dev_payroll_preview(p_business_id),false) then
      v_sandbox := true;
    else
      raise exception 'Business verification is required before payroll can be prepared' using errcode='42501';
    end if;
  end if;
  if p_employee_ids is not null and cardinality(p_employee_ids)=0 then
    raise exception 'Select at least one employee' using errcode='22023';
  end if;
  select count(*) into v_selected_count
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids));
  if v_selected_count=0 then raise exception 'No eligible active employees match this payroll frequency' using errcode='22023'; end if;
  if p_employee_ids is not null and v_selected_count <> cardinality(p_employee_ids) then
    raise exception 'One or more selected employees are inactive, archived, or use a different pay frequency' using errcode='22023';
  end if;

  perform private.assert_payroll_workspace(p_business_id,'per_employee',v_selected_count);
insert into private.payroll_runs(
    business_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,p_period_start,p_period_end,p_pay_frequency,p_custom_interval_value,p_custom_interval_unit,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,
    department_snapshot,pay_frequency_snapshot,base_salary_kobo,net_pay_kobo
  )
  select p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,e.salary_kobo,e.salary_kobo
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids));

  select coalesce(sum(net_pay_kobo),0) into v_total from private.payroll_items where payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total where id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',jsonb_build_object('employee_count',v_selected_count,'total_obligation_kobo',v_total,'sandbox',v_sandbox,'pay_frequency',p_pay_frequency));
  return v_run_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.create_unified_payroll_draft(p_business_id uuid, p_window_start date, p_window_end date, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid:=auth.uid();
  v_sandbox boolean:=false;
  v_run_id uuid;
  v_expected integer;
  v_found integer;
  v_total bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_window_start is null or p_window_end is null or p_window_end<p_window_start then
    raise exception 'A valid business and payroll window are required' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'Only the business owner can prepare payroll until team salary permissions are configured' using errcode='42501';
  end if;
  perform private.assert_payroll_workspace(p_business_id,'combined',null);
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    if coalesce(public.is_dev_payroll_preview(p_business_id),false) then
      v_sandbox:=true;
    else
      raise exception 'Business verification is required before payroll can be prepared' using errcode='42501';
    end if;
  end if;

  if p_employee_ids is not null then
    if cardinality(p_employee_ids)=0 or array_position(p_employee_ids,null) is not null then
      raise exception 'Select at least one employee' using errcode='22023';
    end if;
    select count(distinct x) into v_expected from unnest(p_employee_ids) x;
    if v_expected<>cardinality(p_employee_ids) then raise exception 'An employee can only appear once in a payroll' using errcode='22023'; end if;
    select count(*) into v_found
    from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active'
      and e.id=any(p_employee_ids);
    if v_found<>v_expected then raise exception 'One or more selected employees are inactive, archived or belong to another business' using errcode='22023'; end if;
  else
    select count(*) into v_expected from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active';
  end if;

  if v_expected=0 then raise exception 'There are no active employees to include in this payroll' using errcode='22023'; end if;
perform private.assert_payroll_workspace(p_business_id,'combined',v_expected);

  if exists (
    select 1
    from private.payroll_items i
    join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    where i.business_id=p_business_id
      and r.status not in ('cancelled','rejected')
      and (p_employee_ids is null or i.employee_id=any(p_employee_ids))
      and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),
                    coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
          && daterange(p_window_start,p_window_end,'[]')
  ) then
    raise exception 'One or more selected employees already appear in a payroll covering this window. Review the existing draft or choose a different window.' using errcode='23505';
  end if;

  insert into private.payroll_runs(
    business_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,p_window_start,p_window_end,'mixed',null,null,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,department_snapshot,
    pay_frequency_snapshot,base_salary_kobo,allowances_kobo,deductions_kobo,net_pay_kobo,
    payday_date_snapshot,payday_time_snapshot,payday_timezone_snapshot,
    pay_period_start_snapshot,pay_period_end_snapshot,pay_schedule_configured_snapshot,
    branch_id_snapshot,department_id_snapshot,branch_allocations_snapshot
  )
  select
    p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,
    e.salary_kobo,0,0,e.salary_kobo,s.payday_date,s.payday_time,s.payday_timezone,
    coalesce(s.period_start,p_window_start),coalesce(s.period_end,p_window_end),e.pay_schedule_configured,
    e.primary_branch_id,e.department_id,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'branch_id',a.branch_id,'allocation_percent',a.allocation_percent,'is_primary',a.is_primary,
        'valid_from',a.valid_from,'valid_to',a.valid_to
      ) order by a.is_primary desc,a.valid_from)
      from public.employee_branch_assignments a
      where a.employee_id=e.id and a.valid_from<=p_window_end
        and coalesce(a.valid_to,'infinity'::date)>=p_window_start
    ),'[]'::jsonb)
  from public.employees e
  left join lateral (
    select s1.period_start,s1.period_end,s1.payday_date,s1.payday_time,s1.payday_timezone
    from public.get_payroll_schedule(p_business_id,p_window_start,p_window_end) s1
    where s1.employee_id=e.id order by s1.payday_date limit 1
  ) s on true
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
    and (p_employee_ids is null or e.id=any(p_employee_ids));

  select coalesce(sum(net_pay_kobo),0) into v_total
  from private.payroll_items where business_id=p_business_id and payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total,updated_at=now()
  where business_id=p_business_id and id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',
    jsonb_build_object('employee_count',v_expected,'total_obligation_kobo',v_total,'sandbox',v_sandbox,'unified_batch',true,
      'window_start',p_window_start,'window_end',p_window_end));
  return v_run_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.get_unified_payroll_candidates(p_business_id uuid, p_window_start date, p_window_end date)
 RETURNS TABLE(employee_id uuid, full_name text, job_title text, department_id uuid, department_name text, primary_branch_id uuid, branch_name text, salary_kobo bigint, pay_frequency text, custom_interval_value integer, custom_interval_unit text, schedule_configured boolean, suggested_period_start date, suggested_period_end date, suggested_payday_date date, suggested_payday_time time without time zone, suggested_payday_timezone text, branch_allocations jsonb, already_in_open_payroll boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',null,null) then
    raise exception 'Only the business owner can view salary and payroll preparation data' using errcode='42501';
  end if;
  if p_window_start is null or p_window_end is null or p_window_end<p_window_start then
    raise exception 'A valid payroll window is required' using errcode='22023';
  end if;

  perform private.assert_payroll_workspace(p_business_id,'combined',null);

  return query
  select
    e.id,e.full_name,e.job_title,e.department_id,d.name,e.primary_branch_id,b.name,e.salary_kobo,
    e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.pay_schedule_configured,
    coalesce(s.period_start,p_window_start),coalesce(s.period_end,p_window_end),
    s.payday_date,s.payday_time,s.payday_timezone,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'branch_id',a.branch_id,'allocation_percent',a.allocation_percent,'is_primary',a.is_primary,
        'valid_from',a.valid_from,'valid_to',a.valid_to
      ) order by a.is_primary desc,a.valid_from)
      from public.employee_branch_assignments a
      where a.employee_id=e.id and a.valid_from<=p_window_end
        and coalesce(a.valid_to,'infinity'::date)>=p_window_start
    ),'[]'::jsonb),
    exists(
      select 1
      from private.payroll_items i
      join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
      where i.business_id=p_business_id and i.employee_id=e.id
        and r.status not in ('cancelled','rejected')
        and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),
                      coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
            && daterange(p_window_start,p_window_end,'[]')
    )
  from public.employees e
  left join public.departments d on d.id=e.department_id and d.business_id=e.business_id
  left join public.branches b on b.id=e.primary_branch_id and b.business_id=e.business_id
  left join lateral (
    select s1.period_start,s1.period_end,s1.payday_date,s1.payday_time,s1.payday_timezone
    from public.get_payroll_schedule(p_business_id,p_window_start,p_window_end) s1
    where s1.employee_id=e.id
    order by s1.payday_date
    limit 1
  ) s on true
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
  order by e.full_name,e.id;
end;
$function$


CREATE OR REPLACE FUNCTION public.update_payroll_draft_employees(p_business_id uuid, p_payroll_run_id uuid, p_employee_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid();
 v_run private.payroll_runs%rowtype;
 v_expected integer;
 v_found integer;
 v_before jsonb;
 v_after jsonb;
 v_total bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then raise exception 'Only the business owner can edit payroll employees' using errcode='42501'; end if;
 perform private.assert_payroll_workspace(p_business_id,'combined',null);
  if p_employee_ids is null or cardinality(p_employee_ids)=0 or array_position(p_employee_ids,null) is not null then
  raise exception 'Select at least one employee' using errcode='22023';
 end if;
 select count(distinct x) into v_expected from unnest(p_employee_ids) x;
 if v_expected<>cardinality(p_employee_ids) then raise exception 'An employee can only appear once in a payroll' using errcode='22023'; end if;
perform private.assert_payroll_workspace(p_business_id,'combined',v_expected);

 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'draft' then raise exception 'Only a saved draft payroll can have its employee list changed' using errcode='55000'; end if;
 if exists(select 1 from private.payroll_payments p where p.business_id=p_business_id and p.payroll_run_id=p_payroll_run_id) then
  raise exception 'A payroll with payment records cannot have its employee list changed' using errcode='55000';
 end if;

 select count(*) into v_found from public.employees e
 where e.business_id=p_business_id and e.archived_at is null and e.status='active' and e.id=any(p_employee_ids);
 if v_found<>v_expected then raise exception 'One or more selected employees are inactive, archived or belong to another business' using errcode='22023'; end if;

 if v_run.pay_frequency<>'mixed' then
  select count(distinct s.employee_id) into v_found
  from public.get_payroll_schedule(p_business_id,v_run.period_start,v_run.period_end) s
  where s.period_start=v_run.period_start and s.period_end=v_run.period_end
    and s.pay_frequency=v_run.pay_frequency
    and s.custom_interval_value is not distinct from v_run.custom_interval_value
    and s.custom_interval_unit is not distinct from v_run.custom_interval_unit
    and s.employee_id=any(p_employee_ids);
  if v_found<>v_expected then raise exception 'One or more selected employees are not scheduled for this payroll period' using errcode='22023'; end if;
 end if;

 select coalesce(jsonb_agg(jsonb_build_object(
  'employee_id',i.employee_id,'base_salary_kobo',i.base_salary_kobo,
  'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,
  'period_start',i.pay_period_start_snapshot,'period_end',i.pay_period_end_snapshot
 ) order by i.employee_name_snapshot),'[]'::jsonb)
 into v_before from private.payroll_items i
 where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id;

 delete from private.payroll_items i
 where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
   and not (i.employee_id=any(p_employee_ids));

 insert into private.payroll_items(
  business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,department_snapshot,
  pay_frequency_snapshot,base_salary_kobo,allowances_kobo,deductions_kobo,net_pay_kobo,
  payday_date_snapshot,payday_time_snapshot,payday_timezone_snapshot,
  pay_period_start_snapshot,pay_period_end_snapshot,pay_schedule_configured_snapshot,
  branch_id_snapshot,department_id_snapshot,branch_allocations_snapshot
 )
 select p_business_id,p_payroll_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,
  e.salary_kobo,0,0,e.salary_kobo,s.payday_date,s.payday_time,s.payday_timezone,
  coalesce(s.period_start,v_run.period_start),coalesce(s.period_end,v_run.period_end),e.pay_schedule_configured,
  e.primary_branch_id,e.department_id,
  coalesce((
    select jsonb_agg(jsonb_build_object('branch_id',a.branch_id,'allocation_percent',a.allocation_percent,'is_primary',a.is_primary,
      'valid_from',a.valid_from,'valid_to',a.valid_to) order by a.is_primary desc,a.valid_from)
    from public.employee_branch_assignments a
    where a.employee_id=e.id and a.valid_from<=v_run.period_end
      and coalesce(a.valid_to,'infinity'::date)>=v_run.period_start
  ),'[]'::jsonb)
 from public.employees e
 left join lateral (
  select s1.period_start,s1.period_end,s1.payday_date,s1.payday_time,s1.payday_timezone
  from public.get_payroll_schedule(p_business_id,v_run.period_start,v_run.period_end) s1
  where s1.employee_id=e.id
    and (v_run.pay_frequency='mixed' or (
      s1.period_start=v_run.period_start and s1.period_end=v_run.period_end
      and s1.pay_frequency=v_run.pay_frequency
      and s1.custom_interval_value is not distinct from v_run.custom_interval_value
      and s1.custom_interval_unit is not distinct from v_run.custom_interval_unit
    ))
  order by s1.payday_date limit 1
 ) s on true
 where e.business_id=p_business_id and e.archived_at is null and e.status='active'
  and e.id=any(p_employee_ids)
  and not exists(select 1 from private.payroll_items existing where existing.business_id=p_business_id
    and existing.payroll_run_id=p_payroll_run_id and existing.employee_id=e.id);

 select coalesce(sum(i.net_pay_kobo),0) into v_total from private.payroll_items i
 where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id;
 update private.payroll_runs set total_obligation_kobo=v_total,updated_by=v_user,updated_at=now()
 where id=p_payroll_run_id and business_id=p_business_id;

 select coalesce(jsonb_agg(jsonb_build_object(
  'employee_id',i.employee_id,'base_salary_kobo',i.base_salary_kobo,
  'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,
  'period_start',i.pay_period_start_snapshot,'period_end',i.pay_period_end_snapshot
 ) order by i.employee_name_snapshot),'[]'::jsonb)
 into v_after from private.payroll_items i
 where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id;

 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'item_updated',
  jsonb_build_object('employee_list',v_before),
  jsonb_build_object('employee_list',v_after,'total_obligation_kobo',v_total));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'employee_count',v_expected,'total_obligation_kobo',v_total);
end;
$function$


CREATE OR REPLACE FUNCTION public.get_payroll_history(p_business_id uuid, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_cutoff timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Not authorised to view payroll history' using errcode='42501'; end if;
 if p_limit is null or p_offset is null or p_limit<1 or p_limit>100 or p_offset<0 then raise exception 'Invalid history pagination' using errcode='22023'; end if;
v_cutoff := private.payroll_history_cutoff(p_business_id);
 return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'period_start',r.period_start,'period_end',r.period_end,'status',r.status,'pay_frequency',r.pay_frequency,'custom_interval_value',r.custom_interval_value,'custom_interval_unit',r.custom_interval_unit,'total_obligation_kobo',r.total_obligation_kobo,'created_at',r.created_at,'is_sandbox',r.is_sandbox) order by r.created_at desc)
 from (select * from private.payroll_runs where business_id=p_business_id and (v_cutoff is null or created_at>=v_cutoff) order by created_at desc limit p_limit offset p_offset) r),'[]'::jsonb);
end; $function$


CREATE OR REPLACE FUNCTION public.get_payroll_run_detail(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null)
     or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'Not authorised to view salary details' using errcode='42501';
  end if;
  v_cutoff := private.payroll_history_cutoff(p_business_id);
  select jsonb_build_object('run',to_jsonb(r),'items',coalesce((
    select jsonb_agg(jsonb_build_object(
      'id',i.id,'employee_id',i.employee_id,'employee_name',i.employee_name_snapshot,'job_title',i.job_title_snapshot,
      'department',i.department_snapshot,'pay_frequency',i.pay_frequency_snapshot,'base_salary_kobo',i.base_salary_kobo,
      'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,'net_pay_kobo',i.net_pay_kobo,
      'compensation_components',i.compensation_components_snapshot,
      'amount_paid_kobo',i.amount_paid_kobo,'payment_status',i.payment_status,
      'payday_date',i.payday_date_snapshot,'payday_time',i.payday_time_snapshot,'payday_timezone',i.payday_timezone_snapshot,
      'pay_period_start',coalesce(i.pay_period_start_snapshot,r.period_start),'pay_period_end',coalesce(i.pay_period_end_snapshot,r.period_end),
      'payments',coalesce((select jsonb_agg(to_jsonb(p) order by p.payment_date desc,p.created_at desc) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb),
      'payment_failures',coalesce((select jsonb_agg(to_jsonb(f) order by f.attempt_date desc,f.created_at desc) from private.payroll_payment_failures f where f.payroll_item_id=i.id),'[]'::jsonb)
    ) order by i.employee_name_snapshot) from private.payroll_items i where i.payroll_run_id=r.id
  ),'[]'::jsonb),'audit',coalesce((
    select jsonb_agg(jsonb_build_object('action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id) order by a.created_at desc)
    from private.payroll_audit_log a where a.payroll_run_id=r.id
  ),'[]'::jsonb)) into v_result
  from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id and (v_cutoff is null or r.created_at>=v_cutoff);
  if v_result is null then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.get_payroll_approval_status(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Business owner access required' using errcode='42501'; end if;
 v_cutoff := private.payroll_history_cutoff(p_business_id);
if not exists(select 1 from private.payroll_runs where business_id=p_business_id and id=p_payroll_run_id and (v_cutoff is null or created_at>=v_cutoff)) then raise exception 'Payroll run not found' using errcode='22023'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'step_id',s.id,'stage_order',s.stage_order,'stage_name',st.stage_name,'status',s.status,
  'required_approvals',s.required_approvals,'approval_count',(select count(*) from public.payroll_run_approval_decisions d where d.approval_step_id=s.id and d.decision='approve'),
  'assigned_user_id',s.assigned_user_id,'approver_role_id',st.approver_role_id,
  'decisions',(select coalesce(jsonb_agg(jsonb_build_object('approver_user_id',d.approver_user_id,'decision',d.decision,'reason',d.reason,'created_at',d.created_at) order by d.created_at),'[]'::jsonb)
    from public.payroll_run_approval_decisions d where d.approval_step_id=s.id)
 ) order by s.stage_order),'[]'::jsonb)
 into v_result
 from public.payroll_run_approval_steps s
 left join public.business_payroll_approval_stages st on st.id=s.stage_id
 where s.business_id=p_business_id and s.payroll_run_id=p_payroll_run_id;
 return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.get_payroll_workspace(p_business_id uuid, p_period_start date DEFAULT (date_trunc('month'::text, (CURRENT_DATE)::timestamp with time zone))::date, p_period_end date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_result jsonb; v_cutoff timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Not authorised to view payroll' using errcode='42501'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Invalid payroll reporting period' using errcode='22023'; end if;
v_cutoff := private.payroll_history_cutoff(p_business_id);
 select jsonb_build_object(
  'summary',jsonb_build_object(
   'total_obligation_kobo',coalesce(sum(r.total_obligation_kobo),0),
   'total_paid_kobo',coalesce((select sum(i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.created_at>=v_cutoff) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0),
   'total_outstanding_kobo',coalesce((select sum(i.net_pay_kobo-i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.created_at>=v_cutoff) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0),
   'employees_included',coalesce((select count(*) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.created_at>=v_cutoff) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0)
  ),
  'runs',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'period_start',x.period_start,'period_end',x.period_end,'status',x.status,'pay_frequency',x.pay_frequency,'custom_interval_value',x.custom_interval_value,'custom_interval_unit',x.custom_interval_unit,'total_obligation_kobo',x.total_obligation_kobo,'is_sandbox',x.is_sandbox,'created_at',x.created_at) order by x.created_at desc) from private.payroll_runs x where x.business_id=p_business_id and (v_cutoff is null or x.created_at>=v_cutoff) and x.period_start>=p_period_start and x.period_end<=p_period_end),'[]'::jsonb),
  'trend',coalesce((select jsonb_agg(jsonb_build_object('month',m,'obligation_kobo',ob,'paid_kobo',pd) order by m) from (
    select date_trunc('month',x.period_start)::date m,sum(x.total_obligation_kobo) ob,
      sum((select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i where i.payroll_run_id=x.id)) pd
    from private.payroll_runs x where x.business_id=p_business_id and x.status in ('processing','partially_paid','paid') and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox
    group by 1 order by 1 desc limit 12
  ) t),'[]'::jsonb)
 ) into v_result
 from private.payroll_runs r
 where r.business_id=p_business_id and (v_cutoff is null or r.created_at>=v_cutoff) and r.period_start>=p_period_start and r.period_end<=p_period_end and r.status in ('approved','processing','partially_paid','paid') and not r.is_sandbox;
 return coalesce(v_result,jsonb_build_object('summary',jsonb_build_object('total_obligation_kobo',0,'total_paid_kobo',0,'total_outstanding_kobo',0,'employees_included',0),'runs','[]'::jsonb,'trend','[]'::jsonb));
end; $function$


CREATE OR REPLACE FUNCTION public.get_payroll_guardian_findings(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_actor,'payroll.guardian.manage') then
    raise exception 'Payroll Guardian permission required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'payroll.guardian',null);
v_cutoff := private.payroll_history_cutoff(p_business_id);
if v_cutoff is not null and not exists(select 1 from private.payroll_runs where business_id=p_business_id and id=p_payroll_run_id and created_at>=v_cutoff) then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',f.id,'payroll_item_id',f.payroll_item_id,'employee_id',f.employee_id,
    'code',f.code,'severity',f.severity,'message',f.message,'comparison_basis',f.comparison_basis,
    'previous_value_kobo',f.previous_value_kobo,'current_value_kobo',f.current_value_kobo,
    'status',f.status,'detected_at',f.detected_at,'reviewed_by',f.reviewed_by,
    'reviewed_at',f.reviewed_at,'review_reason',f.review_reason
  ) order by case f.severity when 'critical' then 0 when 'warning' then 1 else 2 end,f.detected_at desc),'[]'::jsonb)
  into v_result from private.payroll_guardian_findings f
  join private.payroll_items pi on pi.id=f.payroll_item_id
  join public.employees e on e.id=pi.employee_id and e.business_id=pi.business_id
  where f.business_id=p_business_id and f.payroll_run_id=p_payroll_run_id
    and (
      public.is_business_owner(p_business_id)
      or (
        private.user_has_business_permission(p_business_id,v_actor,'payroll.guardian.manage',e.primary_branch_id,e.department_id)
        and private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id)
      )
    );
  return v_result;
end;
$function$



revoke all on function private.resolve_business_entitlement(uuid,text) from public,anon,authenticated,service_role;
revoke all on function private.assert_business_entitlement(uuid,text,bigint) from public,anon,authenticated,service_role;
revoke all on function private.assert_payroll_workspace(uuid,text,bigint) from public,anon,authenticated,service_role;
revoke all on function private.payroll_history_cutoff(uuid) from public,anon,authenticated,service_role;
