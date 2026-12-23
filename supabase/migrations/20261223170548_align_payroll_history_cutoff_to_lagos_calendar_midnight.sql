create or replace function private.payroll_history_cutoff(p_business_id uuid)
returns timestamptz
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_entitlement record;
  v_months integer;
begin
  select * into v_entitlement
  from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');

  if not found then
    raise exception 'Business subscription is not configured' using errcode='55000';
  end if;

  if not coalesce(v_entitlement.entitlements_enforced,false) then
    return null;
  end if;

  perform private.assert_business_entitlement(p_business_id,'payroll.bulk_workspace',1);

  begin
    v_months := nullif(v_entitlement.config->>'payroll_history_months','')::integer;
  exception when others then
    raise exception 'Payroll history configuration is invalid' using errcode='55000';
  end;

  if v_months is null then
    if v_entitlement.plan_code='business' then return null; end if;
    raise exception 'Payroll history configuration is incomplete or invalid' using errcode='55000';
  end if;
  if v_months < 1 or v_months > 120 then
    raise exception 'Payroll history configuration is incomplete or invalid' using errcode='55000';
  end if;

  return (date_trunc('month',timezone('Africa/Lagos',now()))::date - make_interval(months => v_months - 1))::timestamp at time zone 'Africa/Lagos';
end;
$function$;
