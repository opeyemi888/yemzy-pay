-- Prevent owners from creating roles scoped to branches/departments unavailable
-- under the business subscription.

do $migration$
declare v_definition text; v_signature regprocedure; v_old text; v_new text;
begin
  v_signature:='public.create_business_role(uuid,text,text,text,text[])'::regprocedure;
  v_definition:=pg_get_functiondef(v_signature);
  v_old:='if p_scope not in (''business'',''branch'',''department'') then'||chr(10)||
    '    raise exception ''Invalid business role scope'' using errcode=''22023'';'||chr(10)||'  end if;';
  v_new:=v_old||chr(10)||
    '  if p_scope=''branch'' then perform private.assert_business_entitlement(p_business_id,''business.branches'',1); end if;'||chr(10)||
    '  if p_scope=''department'' then perform private.assert_business_entitlement(p_business_id,''business.departments'',1); end if;';
  if position(v_old in v_definition)=0 then raise exception 'Create role scope validation anchor missing'; end if;
  execute replace(v_definition,v_old,v_new);

  v_signature:='public.update_business_role(uuid,uuid,text,text,text,text[])'::regprocedure;
  v_definition:=pg_get_functiondef(v_signature);
  v_old:='if p_scope not in (''business'',''branch'',''department'') then'||chr(10)||
    '    raise exception ''Invalid role scope'' using errcode=''22023'';'||chr(10)||'  end if;';
  v_new:=v_old||chr(10)||
    '  if p_scope=''branch'' then perform private.assert_business_entitlement(p_business_id,''business.branches'',1); end if;'||chr(10)||
    '  if p_scope=''department'' then perform private.assert_business_entitlement(p_business_id,''business.departments'',1); end if;';
  if position(v_old in v_definition)=0 then raise exception 'Update role scope validation anchor missing'; end if;
  execute replace(v_definition,v_old,v_new);
end;
$migration$;
