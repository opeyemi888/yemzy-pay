do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.release_payroll_for_payment(uuid,uuid)'::regprocedure) into v_def;
 v_def:=replace(v_def,
  $old$if not found or v_run.status<>'approved' or v_run.is_sandbox then$old$,
  $new$if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then raise exception 'Business verification is required before releasing payroll' using errcode='42501'; end if;
 if not found or v_run.status<>'approved' or v_run.is_sandbox then$new$);
 execute v_def;
 select pg_get_functiondef('public.record_payroll_payment(uuid,uuid,uuid,bigint,text,date,text,text,text)'::regprocedure) into v_def;
 v_def:=replace(v_def,
  $old$if not found or v_run.status not in ('processing','partially_paid') or v_run.is_sandbox then$old$,
  $new$if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then raise exception 'Business verification is required before recording payroll payments' using errcode='42501'; end if;
 if not found or v_run.status not in ('processing','partially_paid') or v_run.is_sandbox then$new$);
 execute v_def;
 select pg_get_functiondef('public.record_payroll_payment_failure(uuid,uuid,uuid,bigint,text,date,text,text,text)'::regprocedure) into v_def;
 v_def:=replace(v_def,
  $old$if not found or v_run.status not in ('processing','partially_paid') or v_run.is_sandbox then$old$,
  $new$if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then raise exception 'Business verification is required before recording payment attempts' using errcode='42501'; end if;
 if not found or v_run.status not in ('processing','partially_paid') or v_run.is_sandbox then$new$);
 execute v_def;
end
$patch$;