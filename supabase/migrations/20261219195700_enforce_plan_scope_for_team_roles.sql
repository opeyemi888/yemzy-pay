-- Enforce subscription entitlements for branch and department role scopes.
-- Keep unavailable scopes out of the owner role builder options.

do $migration$
declare
  v_definition text; v_old text; v_new text; v_signature regprocedure;
begin
  v_old:='if p_branch_id is not null and not exists(';
  v_new:='if p_branch_id is not null then perform private.assert_business_entitlement(p_business_id,''business.branches'',1); end if;'||chr(10)||'  '||v_old;
  v_signature:='public.invite_business_member(uuid,text,uuid,uuid,uuid,text)'::regprocedure;
  v_definition:=pg_get_functiondef(v_signature);
  if position(v_old in v_definition)=0 then raise exception 'Branch validation anchor missing in invite RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:='if p_department_id is not null and not exists(';
  v_new:='if p_department_id is not null then perform private.assert_business_entitlement(p_business_id,''business.departments'',1); end if;'||chr(10)||'  '||v_old;
  if position(v_old in v_definition)=0 then raise exception 'Department validation anchor missing in invite RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  execute v_definition;

  v_signature:='public.replace_business_member_role(uuid,uuid,uuid,uuid,uuid)'::regprocedure;
  v_definition:=pg_get_functiondef(v_signature);
  v_old:='if p_branch_id is not null and not exists(';
  v_new:='if p_branch_id is not null then perform private.assert_business_entitlement(p_business_id,''business.branches'',1); end if;'||chr(10)||'  '||v_old;
  if position(v_old in v_definition)=0 then raise exception 'Branch validation anchor missing in replace role RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:='if p_department_id is not null and not exists(';
  v_new:='if p_department_id is not null then perform private.assert_business_entitlement(p_business_id,''business.departments'',1); end if;'||chr(10)||'  '||v_old;
  if position(v_old in v_definition)=0 then raise exception 'Department validation anchor missing in replace role RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  execute v_definition;

  v_signature:='public.assign_business_role(uuid,uuid,uuid,uuid,uuid)'::regprocedure;
  v_definition:=pg_get_functiondef(v_signature);
  v_old:='if p_branch_id is not null and not exists(';
  v_new:='if p_branch_id is not null then perform private.assert_business_entitlement(p_business_id,''business.branches'',1); end if;'||chr(10)||' '||v_old;
  if position(v_old in v_definition)=0 then raise exception 'Branch validation anchor missing in assign role RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:='if p_department_id is not null and not exists(';
  v_new:='if p_department_id is not null then perform private.assert_business_entitlement(p_business_id,''business.departments'',1); end if;'||chr(10)||' '||v_old;
  if position(v_old in v_definition)=0 then raise exception 'Department validation anchor missing in assign role RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  execute v_definition;

  v_signature:='public.get_business_team_options(uuid)'::regprocedure;
  v_definition:=pg_get_functiondef(v_signature);
  v_old:='where b.business_id=p_business_id and b.status=''active''';
  v_new:='where b.business_id=p_business_id and b.status=''active'' and coalesce((select is_enabled from private.resolve_business_entitlement(p_business_id,''business.branches'')),false)';
  if position(v_old in v_definition)=0 then raise exception 'Branch list anchor missing in team options RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:='where d.business_id=p_business_id and d.status=''active''';
  v_new:='where d.business_id=p_business_id and d.status=''active'' and coalesce((select is_enabled from private.resolve_business_entitlement(p_business_id,''business.departments'')),false)';
  if position(v_old in v_definition)=0 then raise exception 'Department list anchor missing in team options RPC'; end if;
  v_definition:=replace(v_definition,v_old,v_new);
  execute v_definition;
end;
$migration$;
