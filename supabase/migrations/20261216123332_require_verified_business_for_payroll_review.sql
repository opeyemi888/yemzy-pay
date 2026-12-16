do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
 v_def:=replace(v_def,
  $old$if p_decision is null or p_decision not in ('approve','reject') then raise exception 'Decision must be approve or reject' using errcode='22023'; end if;$old$,
  $new$if p_decision is null or p_decision not in ('approve','reject') then raise exception 'Decision must be approve or reject' using errcode='22023'; end if;
 if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then raise exception 'Business verification is required before reviewing payroll' using errcode='42501'; end if;$new$);
 execute v_def;
end
$patch$;