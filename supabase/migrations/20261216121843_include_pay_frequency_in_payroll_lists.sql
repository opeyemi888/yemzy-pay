do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.get_payroll_workspace(uuid,date,date)'::regprocedure) into v_def;
 v_def:=replace(v_def,'''status'',x.status,''total_obligation_kobo''','''status'',x.status,''pay_frequency'',x.pay_frequency,''custom_interval_value'',x.custom_interval_value,''custom_interval_unit'',x.custom_interval_unit,''total_obligation_kobo''');
 execute v_def;
 select pg_get_functiondef('public.get_payroll_history(uuid,integer,integer)'::regprocedure) into v_def;
 v_def:=replace(v_def,'''status'',r.status,''total_obligation_kobo''','''status'',r.status,''pay_frequency'',r.pay_frequency,''custom_interval_value'',r.custom_interval_value,''custom_interval_unit'',r.custom_interval_unit,''total_obligation_kobo''');
 execute v_def;
end
$patch$;
