do $patch$
declare v_def text; v_old text;
begin
  select pg_get_functiondef('public.create_unified_payroll_draft(uuid,date,date,uuid[])'::regprocedure) into v_def;
  v_old := 'if v_plan.plan_code=''business'' and p_employee_ids is not null then' || E'\n    raise exception ''Business/Enterprise payroll automatically includes every active employee. Create the full draft, then edit the saved draft.'' using errcode=''42501'';' || E'\n  end if;';
  if position(v_old in v_def)=0 then raise exception 'Business force-all payroll restriction not found'; end if;
  execute replace(v_def,v_old,'');
end;
$patch$;

create or replace function public.create_unified_payroll_draft_with_selection(
  p_business_id uuid,
  p_window_start date,
  p_window_end date,
  p_employee_ids uuid[],
  p_excluded_employee_ids uuid[] default '{}'::uuid[],
  p_exclusion_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_run_id uuid;
  v_excluded uuid[];
  v_count bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_window_start is null or p_window_end is null or p_window_end<p_window_start then
    raise exception 'A valid business and payroll window are required' using errcode='22023';
  end if;
  if p_employee_ids is null or cardinality(p_employee_ids)=0 or array_position(p_employee_ids,null) is not null then
    raise exception 'Select at least one employee for this payroll' using errcode='22023';
  end if;
  if (select count(distinct x) from unnest(p_employee_ids) x) <> cardinality(p_employee_ids) then
    raise exception 'An employee can only appear once in a payroll' using errcode='22023';
  end if;

  v_excluded := coalesce(p_excluded_employee_ids,'{}'::uuid[]);
  if array_position(v_excluded,null) is not null
     or (select count(distinct x) from unnest(v_excluded) x) <> cardinality(v_excluded) then
    raise exception 'The excluded employee list contains an invalid or duplicate employee' using errcode='22023';
  end if;
  if cardinality(v_excluded)>0 then
    if p_exclusion_reason is null or char_length(btrim(p_exclusion_reason))<10 or char_length(p_exclusion_reason)>500 then
      raise exception 'Provide one reason of at least 10 characters for the employees excluded from this payroll' using errcode='22023';
    end if;
    if exists(select 1 from unnest(v_excluded) x where x=any(p_employee_ids)) then
      raise exception 'An employee cannot be both selected and excluded' using errcode='22023';
    end if;
    select count(*) into v_count
    from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active'
      and e.id=any(v_excluded);
    if v_count<>cardinality(v_excluded) then
      raise exception 'One or more excluded employees are inactive, archived or belong to another business' using errcode='22023';
    end if;
  end if;

  v_run_id := public.create_unified_payroll_draft(
    p_business_id,p_window_start,p_window_end,p_employee_ids
  );

  if cardinality(v_excluded)>0 then
    insert into private.payroll_audit_log(
      business_id,payroll_run_id,actor_user_id,action,before_data,after_data,reason
    )
    select p_business_id,v_run_id,v_user,'employee_excluded_from_draft',
      jsonb_build_object('employee_id',x),
      jsonb_build_object(
        'employee_id',x,
        'window_start',p_window_start,
        'window_end',p_window_end,
        'reason_scope','bulk_exclusion'
      ),
      btrim(p_exclusion_reason)
    from unnest(v_excluded) x;
  end if;
  return v_run_id;
end;
$function$;

revoke all on function public.create_unified_payroll_draft(uuid,date,date,uuid[]) from public, anon, authenticated;
revoke all on function public.create_unified_payroll_draft_with_selection(uuid,date,date,uuid[],uuid[],text) from public, anon;
grant execute on function public.create_unified_payroll_draft_with_selection(uuid,date,date,uuid[],uuid[],text) to authenticated;
