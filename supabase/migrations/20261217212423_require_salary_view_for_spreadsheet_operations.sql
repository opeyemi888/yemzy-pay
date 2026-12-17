do $block$
declare v_def text;v_old text;v_new text;
begin
 select pg_get_functiondef('public.save_bulk_employee_import_draft(uuid,uuid,jsonb)'::regprocedure) into v_def;
 v_old:='    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null) then';
 v_new:='    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null)'||chr(10)||
 '    or not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then';
 if position(v_old in v_def)=0 then raise exception 'Could not locate draft permission guard'; end if;
 execute replace(v_def,v_old,v_new);
 select pg_get_functiondef('public.submit_bulk_employee_import_for_approval(uuid,uuid)'::regprocedure) into v_def;
 v_old:='    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null) then';
 v_new:='    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null)'||chr(10)||
 '    or not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then';
 if position(v_old in v_def)=0 then raise exception 'Could not locate approval submit permission guard'; end if;
 execute replace(v_def,v_old,v_new);
 select pg_get_functiondef('public.decide_bulk_employee_import_approval(uuid,uuid,text,text)'::regprocedure) into v_def;
 v_old:='    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null) then';
 v_new:='    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null)'||chr(10)||
 '    or not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then';
 if position(v_old in v_def)=0 then raise exception 'Could not locate approval decision permission guard'; end if;
 execute replace(v_def,v_old,v_new);
end;
$block$;