do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.get_payroll_workspace(uuid,date,date)'::regprocedure) into v_def;
 v_def:=replace(v_def,
  $old$if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to view payroll' using errcode='42501'; end if;$old$,
  $new$if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to view payroll' using errcode='42501'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Invalid payroll reporting period' using errcode='22023'; end if;$new$);
 v_def:=replace(v_def,
  $old$and not x.is_sandbox),0)$old$,
  $new$and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0)$new$);
 v_def:=replace(v_def,
  $old$where r.business_id=p_business_id and r.period_start>=p_period_start and r.period_end<=p_period_end and not r.is_sandbox;$old$,
  $new$where r.business_id=p_business_id and r.period_start>=p_period_start and r.period_end<=p_period_end and r.status in ('approved','processing','partially_paid','paid') and not r.is_sandbox;$new$);
 v_def:=replace(v_def,
  $old$where x.business_id=p_business_id and x.status in ('processing','partially_paid','paid') and not x.is_sandbox$old$,
  $new$where x.business_id=p_business_id and x.status in ('processing','partially_paid','paid') and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox$new$);
 execute v_def;
end
$patch$;