-- Connect employee limits and the unified payroll workspace to plan entitlements and custom permissions.
-- Development only.

do $$
declare v_def text; v_new text;
begin
 v_def:=pg_get_functiondef('public.create_employee(uuid,text,text,text,text,text,text,bigint,text,integer,text,date)'::regprocedure);
 if position('OR NOT public.is_business_owner(p_business_id)' in v_def)=0 then raise exception 'create_employee owner guard not found'; end if;
 v_new:=replace(v_def,'OR NOT public.is_business_owner(p_business_id)',
  'OR NOT private.user_has_business_permission(p_business_id,auth.uid(),''employees.manage'',NULL,NULL) OR NOT private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL)');
 if position('-- Required full name' in v_new)=0 then raise exception 'create_employee insertion point not found'; end if;
 v_new:=replace(v_new,'-- Required full name',
  'PERFORM private.assert_business_entitlement(p_business_id,''workforce.employee_limit'',(SELECT count(*)+1 FROM public.employees WHERE business_id=p_business_id AND status=''active'' AND archived_at IS NULL));' || E'\n' || '-- Required full name');
 execute v_new;

 v_def:=pg_get_functiondef('public.create_employee_with_schedule(uuid,text,text,text,text,text,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text)'::regprocedure);
 if position('not public.is_business_owner(p_business_id)' in v_def)=0 then raise exception 'create_employee_with_schedule owner guard not found'; end if;
 v_new:=replace(v_def,'not public.is_business_owner(p_business_id)',
  '(not private.user_has_business_permission(p_business_id,auth.uid(),''employees.manage'',NULL,NULL) or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL))');
 execute v_new;

 v_def:=pg_get_functiondef('public.update_employee_pay_schedule(uuid,uuid,bigint,text,integer,text,smallint,smallint,boolean,smallint[],time,text,date)'::regprocedure);
 if position('not public.is_business_owner(p_business_id)' in v_def)=0 then raise exception 'update_employee_pay_schedule owner guard not found'; end if;
 v_new:=replace(v_def,'not public.is_business_owner(p_business_id)',
  '(not private.user_has_business_permission(p_business_id,auth.uid(),''employees.manage'',NULL,NULL) or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL))');
 execute v_new;

 v_def:=pg_get_functiondef('public.set_employee_status(uuid,uuid,text)'::regprocedure);
 if position('not public.is_business_owner(p_business_id)' in v_def)=0 then raise exception 'set_employee_status owner guard not found'; end if;
 v_new:=replace(v_def,'not public.is_business_owner(p_business_id)',
  'not private.user_has_business_permission(p_business_id,auth.uid(),''employees.manage'',NULL,NULL)');
 if position('update public.employees' in v_new)=0 then raise exception 'set_employee_status update point not found'; end if;
 v_new:=replace(v_new,'update public.employees',
  'if p_status=''active'' then perform private.assert_business_entitlement(p_business_id,''workforce.employee_limit'',(select count(*)+1 from public.employees where business_id=p_business_id and status=''active'' and archived_at is null)); end if;' || E'\n' || 'update public.employees');
 execute v_new;

 v_def:=pg_get_functiondef('public.assign_employee_to_branch(uuid,uuid,uuid,date,date,numeric,boolean,text)'::regprocedure);
 if position('private.user_has_business_permission(p_business_id,v_user,''employees.manage'',p_branch_id,null)' in v_def)=0 then raise exception 'assign_employee_to_branch permission guard missing'; end if;

 v_def:=pg_get_functiondef('public.get_unified_payroll_candidates(uuid,date,date)'::regprocedure);
 if position('if not public.is_business_owner(p_business_id) then' in v_def)=0 then raise exception 'candidate retrieval owner guard not found'; end if;
 v_new:=replace(v_def,'if not public.is_business_owner(p_business_id) then',
  'if not private.user_has_business_permission(p_business_id,auth.uid(),''payroll.prepare'',null,null) or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.view'',null,null) then');
 if position('  return query' in v_new)=0 then raise exception 'candidate entitlement insertion point not found'; end if;
 v_new:=replace(v_new,'  return query','  perform private.assert_business_entitlement(p_business_id,''payroll.bulk_workspace'',1);' || E'\n\n' || '  return query');
 execute v_new;

 v_def:=pg_get_functiondef('public.create_unified_payroll_draft(uuid,date,date,uuid[])'::regprocedure);
 if position('if not public.is_business_owner(p_business_id) then' in v_def)=0 then raise exception 'unified payroll owner guard not found'; end if;
 v_new:=replace(v_def,'if not public.is_business_owner(p_business_id) then',
  'if not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null) or not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null) then');
 if position('if not exists(select 1 from public.businesses b' in v_new)=0 then raise exception 'unified payroll verification point not found'; end if;
 v_new:=replace(v_new,'if not exists(select 1 from public.businesses b',
  'perform private.assert_business_entitlement(p_business_id,''payroll.bulk_workspace'',1);' || E'\n  ' || 'if not exists(select 1 from public.businesses b');
 execute v_new;

 v_def:=pg_get_functiondef('public.submit_payroll_for_approval(uuid,uuid)'::regprocedure);
 if position('if v_role<>''owner'' then' in v_def)=0 then raise exception 'submit payroll owner guard not found'; end if;
 v_new:=replace(v_def,'if v_role<>''owner'' then',
  'if not private.user_has_business_permission(p_business_id,v_user,''payroll.submit'',null,null) then');
 execute v_new;

 v_def:=pg_get_functiondef('public.get_payroll_approval_status(uuid,uuid)'::regprocedure);
 if position('if not public.is_business_owner(p_business_id) then' in v_def)=0 then raise exception 'approval status owner guard not found'; end if;
 v_new:=replace(v_def,'if not public.is_business_owner(p_business_id) then',
  'if not private.user_has_business_permission(p_business_id,v_user,''payroll.view'',null,null) then');
 execute v_new;
end $$;
