-- Permission-based payroll workflow access for custom business roles.
-- Development only. Regex replacements intentionally handle historical whitespace variants.

do $$
declare v_sig regprocedure; v_def text; v_new text;
begin
 foreach v_sig in array array[
  'public.get_payroll_workspace(uuid,date,date)'::regprocedure,
  'public.get_payroll_history(uuid,integer,integer)'::regprocedure
 ] loop
  v_def:=pg_get_functiondef(v_sig);
  v_new:=regexp_replace(v_def,'coalesce[(]v_role,[[:space:]]*''''[)][[:space:]]*<>[[:space:]]*''owner''',
   'not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null)','g');
  if v_new=v_def then raise exception 'Payroll read guard not found in %',v_sig; end if;
  execute v_new;
 end loop;

 v_sig:='public.get_payroll_run_detail(uuid,uuid)'::regprocedure;
 v_def:=pg_get_functiondef(v_sig);
 v_new:=regexp_replace(v_def,'coalesce[(]v_role,[[:space:]]*''''[)][[:space:]]*<>[[:space:]]*''owner''',
  'not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null) or not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null)','g');
 if v_new=v_def then raise exception 'Payroll detail guard not found'; end if;
 execute v_new;

 v_sig:='public.get_payroll_schedule(uuid,date,date)'::regprocedure;
 v_def:=pg_get_functiondef(v_sig);
 v_new:=replace(v_def,'p_business_id is null or not public.is_business_owner(p_business_id)',
  'p_business_id is null or not private.user_has_business_permission(p_business_id,auth.uid(),''payroll.prepare'',null,null) or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.view'',null,null)');
 if v_new=v_def then raise exception 'Payroll schedule guard not found'; end if;
 execute v_new;

 v_sig:='public.cancel_payroll_draft(uuid,uuid,text)'::regprocedure;
 v_def:=pg_get_functiondef(v_sig);
 v_new:=regexp_replace(v_def,'coalesce[(]v_role,[[:space:]]*''''[)][[:space:]]*<>[[:space:]]*''owner''',
  'not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null)','g');
 if v_new=v_def then raise exception 'Cancel payroll guard not found'; end if;
 execute v_new;

 v_sig:='public.update_payroll_draft_employees(uuid,uuid,uuid[])'::regprocedure;
 v_def:=pg_get_functiondef(v_sig);
 v_new:=replace(v_def,'p_business_id is null or not public.is_business_owner(p_business_id)',
  'p_business_id is null or not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null) or not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null)');
 if v_new=v_def then raise exception 'Draft employee selection guard not found'; end if;
 if position('if p_employee_ids is null' in v_new)=0 then raise exception 'Draft employee selection insertion point not found'; end if;
 v_new:=replace(v_new,'if p_employee_ids is null','perform private.assert_business_entitlement(p_business_id,''payroll.bulk_workspace'',1);' || E'\n  ' || 'if p_employee_ids is null');
 execute v_new;

 foreach v_sig in array array[
  'public.update_payroll_draft_item(uuid,uuid,uuid,bigint,bigint)'::regprocedure,
  'public.update_payroll_draft_item_amounts(uuid,uuid,uuid,bigint,bigint,bigint)'::regprocedure
 ] loop
  v_def:=pg_get_functiondef(v_sig);
  v_new:=regexp_replace(v_def,'coalesce[(]v_role,[[:space:]]*''''[)][[:space:]]*<>[[:space:]]*''owner''',
   'not private.user_has_business_permission(p_business_id,v_user,''payroll.edit_amounts'',null,null)','g');
  if v_new=v_def then raise exception 'Payroll amount edit guard not found in %',v_sig; end if;
  execute v_new;
 end loop;

 v_sig:='public.release_payroll_for_payment(uuid,uuid)'::regprocedure;
 v_def:=pg_get_functiondef(v_sig);
 v_new:=regexp_replace(v_def,'coalesce[(]v_role,[[:space:]]*''''[)][[:space:]]*<>[[:space:]]*''owner''',
  'not private.user_has_business_permission(p_business_id,v_user,''payroll.release'',null,null)','g');
 if v_new=v_def then raise exception 'Payroll release guard not found'; end if;
 execute v_new;

 foreach v_sig in array array[
  'public.record_payroll_payment(uuid,uuid,uuid,bigint,text,date,text,text,text)'::regprocedure,
  'public.record_payroll_payment_failure(uuid,uuid,uuid,bigint,text,date,text,text,text)'::regprocedure
 ] loop
  v_def:=pg_get_functiondef(v_sig);
  v_new:=regexp_replace(v_def,'coalesce[(]v_role,[[:space:]]*''''[)][[:space:]]*<>[[:space:]]*''owner''',
   'not private.user_has_business_permission(p_business_id,v_user,''payroll.record_payment'',null,null)','g');
  if v_new=v_def then raise exception 'Payroll payment guard not found in %',v_sig; end if;
  execute v_new;
 end loop;
end $$;
