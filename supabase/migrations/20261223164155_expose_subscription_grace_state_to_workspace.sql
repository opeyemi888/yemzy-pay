do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('public.get_business_entitlements(uuid)'::regprocedure) into v_def;
  v_old := '''subscription_status'',s.status,';
  v_new := '''subscription_status'',s.status,' || E'\n' ||
    '''billing_interval'',s.billing_interval,' || E'\n' ||
    '''current_period_end'',s.current_period_end,' || E'\n' ||
    '''grace_period_ends_at'',coalesce(s.grace_period_ends_at,private.subscription_grace_end(s.billing_interval,s.current_period_end)),' || E'\n' ||
    '''in_grace_period'',case when (select ap.plan_code from public.subscription_plans ap where ap.id=s.plan_id)<>''free'' and s.current_period_end is not null and now()>=s.current_period_end and now()<coalesce(s.grace_period_ends_at,private.subscription_grace_end(s.billing_interval,s.current_period_end)) then true else false end,' || E'\n' ||
    '''subscription_expired'',case when (select ap.plan_code from public.subscription_plans ap where ap.id=s.plan_id)<>''free'' and s.current_period_end is not null and now()>=coalesce(s.grace_period_ends_at,private.subscription_grace_end(s.billing_interval,s.current_period_end)) then true else false end,' || E'\n' ||
    '''cancel_at_period_end'',s.cancel_at_period_end,';
  if position(v_old in v_def)=0 then raise exception 'Subscription entitlement response insertion point not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
