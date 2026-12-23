do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('public.create_unified_payroll_draft_with_selection(uuid,date,date,uuid[],uuid[],text)'::regprocedure) into v_def;
  v_old := '  v_count bigint;';
  v_new := '  v_count bigint;' || E'\n  v_expected bigint;' || E'\n  v_valid bigint;';
  if position(v_old in v_def)=0 then raise exception 'Selection RPC declaration point not found'; end if;
  v_def := replace(v_def,v_old,v_new);

  v_old := '  v_run_id := public.create_unified_payroll_draft(';
  v_new := '  select count(*) into v_expected' || E'\n  from public.employees e' || E'\n  where e.business_id=p_business_id and e.archived_at is null and e.status=''active''' || E'\n    and not exists (' || E'\n      select 1 from private.payroll_items i' || E'\n      join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id' || E'\n      where i.business_id=p_business_id and i.employee_id=e.id' || E'\n        and r.status not in (''cancelled'',''rejected'')' || E'\n        and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),coalesce(i.pay_period_end_snapshot,r.period_end),''[]'')' || E'\n            && daterange(p_window_start,p_window_end,''[]'')' || E'\n    );' || E'\n  select count(*) into v_valid' || E'\n  from public.employees e' || E'\n  where e.business_id=p_business_id and e.archived_at is null and e.status=''active''' || E'\n    and e.id=any(p_employee_ids || v_excluded)' || E'\n    and not exists (' || E'\n      select 1 from private.payroll_items i' || E'\n      join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id' || E'\n      where i.business_id=p_business_id and i.employee_id=e.id' || E'\n        and r.status not in (''cancelled'',''rejected'')' || E'\n        and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),coalesce(i.pay_period_end_snapshot,r.period_end),''[]'')' || E'\n            && daterange(p_window_start,p_window_end,''[]'')' || E'\n    );' || E'\n  if v_valid <> cardinality(p_employee_ids)+cardinality(v_excluded) then' || E'\n    raise exception ''The selected and excluded lists contain an employee who is not eligible for this payroll window'' using errcode=''22023'';' || E'\n  end if;' || E'\n  if v_valid <> v_expected then' || E'\n    raise exception ''Every eligible employee must be selected or explicitly excluded with a reason'' using errcode=''22023'';' || E'\n  end if;' || E'\n\n' || v_old;
  if position(v_old in v_def)=0 then raise exception 'Selection RPC create call not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
