do $patch$
declare r record; v_def text; v_count integer:=0;
begin
  for r in
    select p.oid
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where p.prokind='f'
      and pg_get_functiondef(p.oid) like '%v_cutoff::date%'
  loop
    v_def:=pg_get_functiondef(r.oid);
    v_def:=replace(v_def,'v_cutoff::date','timezone(''Africa/Lagos'',v_cutoff)::date');
    execute v_def;
    v_count:=v_count+1;
  end loop;

  select pg_get_functiondef('public.get_business_financial_report(uuid,date,date)'::regprocedure) into v_def;
  if position('v_cutoff:=private.payroll_history_cutoff(p_business_id)::date' in v_def)=0 then
    raise exception 'Financial report history cutoff assignment not found';
  end if;
  v_def:=replace(v_def,'v_cutoff:=private.payroll_history_cutoff(p_business_id)::date',
    'v_cutoff:=timezone(''Africa/Lagos'',private.payroll_history_cutoff(p_business_id))::date');
  execute v_def;
end;
$patch$;
