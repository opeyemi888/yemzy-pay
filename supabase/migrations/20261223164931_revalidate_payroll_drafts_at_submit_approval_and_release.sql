create or replace function private.assert_payroll_run_entitlement(
  p_business_id uuid,
  p_payroll_run_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_item_count bigint;
  v_ineligible_count bigint;
  v_limit bigint;
  v_draft_mode text;
  v_entitlement record;
begin
  select count(*) into v_item_count
  from private.payroll_items i
  where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id;
  if v_item_count<1 then
    raise exception 'A payroll draft must contain at least one employee' using errcode='22023';
  end if;

  select * into v_entitlement
  from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  if not found then
    raise exception 'Current payroll entitlement could not be verified' using errcode='55000';
  end if;

  v_draft_mode := coalesce(v_entitlement.config->>'draft_mode','');
  v_limit := nullif(v_entitlement.config->>'payroll_run_employee_limit','')::bigint;
  if v_limit is null then
    select limit_value into v_limit
    from private.resolve_business_entitlement(p_business_id,'workforce.employee_limit');
  end if;

  if v_limit is not null and v_item_count>v_limit then
    raise exception 'This payroll draft contains % employees, above your current plan limit of %. The draft is preserved; cancel it and create a new draft within your current plan limit.',
      v_item_count,v_limit using errcode='42501';
  end if;

  if v_draft_mode='per_employee' and v_item_count>1 then
    raise exception 'Your current plan requires individual payroll drafts. This combined draft is preserved; create separate employee drafts instead.'
      using errcode='42501';
  end if;

  select count(*) into v_ineligible_count
  from private.payroll_items i
  left join public.employees e on e.id=i.employee_id and e.business_id=i.business_id
  where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
    and (e.id is null or e.archived_at is not null or e.status<>'active');
  if v_ineligible_count>0 then
    raise exception 'This payroll draft includes % employee(s) who are now inactive or archived. Rebuild the draft before approval or release.',
      v_ineligible_count using errcode='42501';
  end if;
end;
$function$;

revoke all on function private.assert_payroll_run_entitlement(uuid,uuid) from public, anon, authenticated;

do $patch$
declare v_def text; v_old text; v_new text; v_pos integer; v_end integer;
begin
  select pg_get_functiondef('public.submit_payroll_for_approval(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'if not found or v_run.status<>''draft'' then raise exception ''Only a draft payroll can be submitted'' using errcode=''55000''; end if;';
  v_new := v_old || E'\n perform private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id);';
  if position(v_old in v_def)=0 then raise exception 'Payroll submit status check not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.confirm_payroll_for_release(uuid,uuid)'::regprocedure) into v_def;
  v_pos := position('Only a live draft payroll can be confirmed for release' in v_def);
  if v_pos=0 then raise exception 'Payroll confirm status check message not found'; end if;
  v_end := position('END IF;' in substring(v_def from v_pos)) + v_pos - 1;
  if v_end < v_pos then raise exception 'Payroll confirm status block end not found'; end if;
  v_def := substring(v_def from 1 for v_end+length('END IF;')-1) || E'\n PERFORM private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id);' || substring(v_def from v_end+length('END IF;'));
  execute v_def;

  select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
  v_pos := position('This payroll is not awaiting a live review' in v_def);
  if v_pos=0 then raise exception 'Payroll review status check message not found'; end if;
  v_end := position('end if;' in substring(v_def from v_pos)) + v_pos - 1;
  if v_end < v_pos then raise exception 'Payroll review status block end not found'; end if;
  v_def := substring(v_def from 1 for v_end+length('end if;')-1) || E'\n if p_decision=''approve'' then perform private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id); end if;' || substring(v_def from v_end+length('end if;'));
  execute v_def;

  select pg_get_functiondef('public.release_payroll_for_payment(uuid,uuid)'::regprocedure) into v_def;
  v_pos := position('Only approved live payroll can be released for payment' in v_def);
  if v_pos=0 then raise exception 'Payroll release status check message not found'; end if;
  v_end := position('end if;' in substring(v_def from v_pos)) + v_pos - 1;
  if v_end < v_pos then raise exception 'Payroll release status block end not found'; end if;
  v_def := substring(v_def from 1 for v_end+length('end if;')-1) || E'\n perform private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id);' || substring(v_def from v_end+length('end if;'));
  execute v_def;
end;
$patch$;
