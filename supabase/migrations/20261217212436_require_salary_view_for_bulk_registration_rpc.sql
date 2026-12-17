do $block$
declare v_def text;v_old text;v_new text;
begin
 select pg_get_functiondef('public.bulk_register_employees(uuid,uuid,jsonb)'::regprocedure) into v_def;
 v_old:=' if v_actor is null then raise exception ''Authentication required'' using errcode=''28000''; end if;';
 v_new:=v_old||chr(10)||
 ' if not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then raise exception ''Salary viewing permission is required to register spreadsheet rows'' using errcode=''42501''; end if;';
 if position(v_old in v_def)=0 then raise exception 'Could not locate bulk registration auth guard'; end if;
 execute replace(v_def,v_old,v_new);
end;
$block$;