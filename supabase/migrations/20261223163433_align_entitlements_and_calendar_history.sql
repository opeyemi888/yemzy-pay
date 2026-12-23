select set_config('app.plan_change_reason','Founder-approved YEMZY PAY entitlement matrix correction',true);

update public.subscription_plan_entitlements e
set limit_value=25, updated_at=now()
from public.subscription_plans p
where e.plan_id=p.id and p.plan_code='business' and e.feature_key='team.user_seats';

update public.subscription_plan_entitlements e
set config=jsonb_set(e.config,'{payroll_run_employee_limit}','500'::jsonb,true),updated_at=now()
from public.subscription_plans p
where e.plan_id=p.id and p.plan_code='professional' and e.feature_key='payroll.bulk_workspace';

update public.subscription_plan_entitlements e
set config=jsonb_set(jsonb_set(e.config,'{payroll_run_employee_limit}','5000'::jsonb,true),'{payroll_history_months}','null'::jsonb,true),updated_at=now()
from public.subscription_plans p
where e.plan_id=p.id and p.plan_code='business' and e.feature_key='payroll.bulk_workspace';

do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.payroll_history_cutoff(uuid)'::regprocedure) into v_def;
  v_old := 'if v_months is null or v_months < 1 or v_months > 120 then';
  v_new := 'if v_months is null then' || E'\n    if v_entitlement.plan_code=''business'' then return null; end if;' || E'\n    raise exception ''Payroll history configuration is incomplete or invalid'' using errcode = ''55000'';' || E'\n  end if;' || E'\n  if v_months < 1 or v_months > 120 then';
  if position(v_old in v_def)=0 then raise exception 'History validation block not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := 'return now() - make_interval(months => v_months);';
  v_new := 'return (date_trunc(''month'',timezone(''Africa/Lagos'',now()))::date - make_interval(months => v_months - 1))::timestamp at time zone ''UTC'';';
  if position(v_old in v_def)=0 then raise exception 'History cutoff expression not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.api_get_payroll_summary(uuid,date,date)'::regprocedure) into v_def;
  v_old := 'AS $function$' || E'\nbegin';
  v_new := 'AS $function$' || E'\ndeclare v_cutoff timestamptz;' || E'\nbegin';
  if position(v_old in v_def)=0 then raise exception 'API summary declaration point not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := ' return jsonb_build_object(';
  v_new := ' v_cutoff := private.payroll_history_cutoff(p_business_id);' || E'\n if v_cutoff is not null and p_period_start < v_cutoff::date then raise exception ''This report period is older than the payroll history included in your subscription'' using errcode=''42501''; end if;' || E'\n return jsonb_build_object(';
  if position(v_old in v_def)=0 then raise exception 'API summary return point not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := 'and pr.created_at::date between p_period_start and p_period_end';
  v_new := 'and (v_cutoff is null or pr.period_end >= v_cutoff::date)' || E'\n      and pr.created_at::date between p_period_start and p_period_end';
  if position(v_old in v_def)=0 then raise exception 'API summary history filter point not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
