do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.create_payroll_draft(uuid,date,date,text,integer,text,uuid[])'::regprocedure) into v_def;
 v_def:=replace(v_def,'if p_pay_frequency not in','if coalesce(p_pay_frequency, '''') not in');
 execute v_def;
 select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
 v_def:=replace(v_def,'if p_decision not in','if p_decision is null or p_decision not in');
 execute v_def;
end
$patch$;
