do $block$
declare v_def text;v_old text;v_new text;
begin
 select pg_get_functiondef('public.get_business_audit_trail(uuid,integer,integer)'::regprocedure) into v_def;
 v_old:='   jsonb_build_object(''reason'',a.reason) details';
 v_new:='   jsonb_build_object(''before'',a.before_data,''after'',a.after_data) details';
 if position(v_old in v_def)=0 then raise exception 'Could not locate payroll audit details projection'; end if;
 execute replace(v_def,v_old,v_new);
end;
$block$;