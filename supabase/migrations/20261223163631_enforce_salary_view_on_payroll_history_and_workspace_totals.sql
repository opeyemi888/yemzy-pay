do $patch$
declare
  v_def text;
  v_old text;
  v_new text;
begin
  select pg_get_functiondef('public.get_payroll_history(uuid,integer,integer)'::regprocedure) into v_def;
  v_old := 'declare v_user uuid:=auth.uid(); v_role text; v_cutoff timestamptz;';
  v_new := 'declare v_user uuid:=auth.uid(); v_role text; v_cutoff timestamptz; v_can_view_salary boolean;';
  if position(v_old in v_def)=0 then raise exception 'Payroll history declaration not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := 'v_cutoff := private.payroll_history_cutoff(p_business_id);';
  v_new := 'v_can_view_salary := private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null);' || E'\n' || v_old;
  if position(v_old in v_def)=0 then raise exception 'Payroll history cutoff point not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := '''total_obligation_kobo'',r.total_obligation_kobo';
  v_new := '''total_obligation_kobo'',case when v_can_view_salary then r.total_obligation_kobo else null end';
  if position(v_old in v_def)=0 then raise exception 'Payroll history salary field not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.get_payroll_workspace(uuid,date,date)'::regprocedure) into v_def;
  v_old := 'declare v_user uuid:=auth.uid(); v_role text; v_result jsonb; v_cutoff timestamptz; v_entitlement record; v_report_tier text;';
  v_new := 'declare v_user uuid:=auth.uid(); v_role text; v_result jsonb; v_cutoff timestamptz; v_entitlement record; v_report_tier text; v_can_view_salary boolean; v_masked_runs jsonb;';
  if position(v_old in v_def)=0 then raise exception 'Payroll workspace declaration not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := 'if not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null) then raise exception ''Not authorised to view payroll'' using errcode=''42501''; end if;';
  v_new := v_old || E'\n v_can_view_salary := private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null);';
  if position(v_old in v_def)=0 then raise exception 'Payroll workspace permission check not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := ' return coalesce(v_result,jsonb_build_object(';
  v_new := ' if not v_can_view_salary then' || E'\n' ||
    '   v_result := jsonb_set(v_result,''{summary,total_obligation_kobo}'',''null''::jsonb,true);' || E'\n' ||
    '   v_result := jsonb_set(v_result,''{summary,total_paid_kobo}'',''null''::jsonb,true);' || E'\n' ||
    '   v_result := jsonb_set(v_result,''{summary,total_outstanding_kobo}'',''null''::jsonb,true);' || E'\n' ||
    '   select coalesce(jsonb_agg(jsonb_set(item,''{total_obligation_kobo}'',''null''::jsonb,true)),''[]''::jsonb) into v_masked_runs from jsonb_array_elements(coalesce(v_result->''runs'',''[]''::jsonb)) item;' || E'\n' ||
    '   v_result := jsonb_set(v_result,''{runs}'',v_masked_runs,true);' || E'\n' ||
    '   v_result := jsonb_set(v_result,''{trend}'',''[]''::jsonb,true);' || E'\n' ||
    ' end if;' || E'\n' ||
    ' return coalesce(v_result,jsonb_build_object(';
  if position(v_old in v_def)=0 then raise exception 'Payroll workspace return point not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
