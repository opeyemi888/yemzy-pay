do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.revalidate_payroll_run_entitlement(uuid,uuid)'::regprocedure) into v_def;
  v_old := '  v_invalid boolean := false;';
  v_new := v_old || E'\n  v_approval_enabled boolean;';
  if position(v_old in v_def)=0 then raise exception 'Revalidation declaration point not found'; end if;
  v_def:=replace(v_def,v_old,v_new);

  v_old := '  if not v_invalid then return true; end if;';
  v_new := E'  if not v_invalid and v_run.status in (''pending_approval'',''approved'') then' || E'\n    select coalesce(is_enabled,false) into v_approval_enabled' || E'\n    from private.resolve_business_entitlement(p_business_id,''payroll.approval_workflows'');' || E'\n    if not coalesce(v_approval_enabled,false) then' || E'\n      v_invalid := true;' || E'\n      v_reason := ''Current plan no longer includes payroll approval workflows.'';' || E'\n    end if;' || E'\n  end if;' || E'\n' || v_old;
  if position(v_old in v_def)=0 then raise exception 'Revalidation return point not found'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;

  select pg_get_functiondef('public.submit_payroll_for_approval(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'perform private.assert_business_entitlement(p_business_id,''payroll.approval_workflows'',1);';
  if position(v_old in v_def)=0 then raise exception 'Submit approval entitlement check not found'; end if;
  v_def:=replace(v_def,v_old,'');
  v_old := 'if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); end if;';
  v_new := v_old || E'\n perform private.assert_business_entitlement(p_business_id,''payroll.approval_workflows'',1);';
  if position(v_old in v_def)=0 then raise exception 'Submit revalidation point not found'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;

  select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
  v_old := 'perform private.assert_business_entitlement(p_business_id,''payroll.approval_workflows'',1);';
  if position(v_old in v_def)=0 then raise exception 'Review approval entitlement check not found'; end if;
  v_def:=replace(v_def,v_old,'');
  v_old := 'if p_decision=''approve'' then perform private.assert_subscription_current_for_payroll(p_business_id); end if;';
  if position(v_old in v_def)=0 then raise exception 'Review subscription check not found'; end if;
  v_def:=replace(v_def,v_old,'');
  v_old := 'if p_decision=''approve'' and not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); end if;';
  v_new := v_old || E'\n if p_decision=''approve'' then' || E'\n   perform private.assert_business_entitlement(p_business_id,''payroll.approval_workflows'',1);' || E'\n   perform private.assert_subscription_current_for_payroll(p_business_id);' || E'\n end if;';
  if position(v_old in v_def)=0 then raise exception 'Review revalidation point not found'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;

  select pg_get_functiondef('public.confirm_payroll_for_release(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'PERFORM private.assert_subscription_current_for_payroll(p_business_id);';
  if position(v_old in v_def)=0 then raise exception 'Confirm subscription check not found'; end if;
  v_def:=replace(v_def,v_old,'');
  v_old := 'IF NOT private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) THEN RETURN jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); END IF;';
  v_new := v_old || E'\n PERFORM private.assert_subscription_current_for_payroll(p_business_id);';
  if position(v_old in v_def)=0 then raise exception 'Confirm revalidation point not found'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;

  select pg_get_functiondef('public.release_payroll_for_payment(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'perform private.assert_subscription_current_for_payroll(p_business_id);';
  if position(v_old in v_def)=0 then raise exception 'Release subscription check not found'; end if;
  v_def:=replace(v_def,v_old,'');
  v_old := 'if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); end if;';
  v_new := v_old || E'\n perform private.assert_subscription_current_for_payroll(p_business_id);';
  if position(v_old in v_def)=0 then raise exception 'Release revalidation point not found'; end if;
  v_def:=replace(v_def,v_old,v_new);
  execute v_def;
end;
$patch$;