create or replace function private.subscription_grace_end(
  p_billing_interval text,
  p_period_end timestamptz
)
returns timestamptz
language sql
immutable
set search_path = ''
as $function$
  select case
    when p_period_end is null then null
    else p_period_end + case lower(coalesce(p_billing_interval,''))
      when 'monthly' then interval '5 days'
      when 'yearly' then interval '14 days'
      else interval '0'
    end
  end;
$function$;

revoke all on function private.subscription_grace_end(text,timestamptz) from public, anon, authenticated;

do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.effective_business_plan_id(uuid)'::regprocedure) into v_def;
  v_old := 's.current_period_end + case s.billing_interval' || E'\n            when ''monthly'' then interval ''5 days''' || E'\n            when ''yearly'' then interval ''14 days''' || E'\n            else interval ''0''' || E'\n          end';
  v_new := 'private.subscription_grace_end(s.billing_interval,s.current_period_end)';
  if position(v_old in v_def)=0 then raise exception 'Effective plan grace calculation not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('private.assert_subscription_current_for_payroll(uuid)'::regprocedure) into v_def;
  v_old := 'v_period_end + case v_billing_interval' || E'\n      when ''monthly'' then interval ''5 days''' || E'\n      when ''yearly'' then interval ''14 days''' || E'\n      else interval ''0''' || E'\n    end';
  v_new := 'private.subscription_grace_end(v_billing_interval,v_period_end)';
  if position(v_old in v_def)=0 then raise exception 'Payroll execution grace calculation not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('private.dispatch_subscription_expiry_reminders()'::regprocedure) into v_def;
  v_old := 's.current_period_end + case s.billing_interval' || E'\n        when ''monthly'' then interval ''5 days''' || E'\n        when ''yearly'' then interval ''14 days''' || E'\n        else interval ''0''' || E'\n      end';
  v_new := 'private.subscription_grace_end(s.billing_interval,s.current_period_end)';
  if position(v_old in v_def)=0 then raise exception 'Reminder grace calculation not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.finalize_subscription_payment(uuid,text,text,bigint,text,text)'::regprocedure) into v_def;
  v_old := 'v_end + case v_payment.billing_interval when ''monthly'' then interval ''5 days'' when ''yearly'' then interval ''14 days'' else interval ''0'' end';
  v_new := 'private.subscription_grace_end(v_payment.billing_interval,v_end)';
  if position(v_old in v_def)=0 then raise exception 'Payment finalisation grace calculation not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
