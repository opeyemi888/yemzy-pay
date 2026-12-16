do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.get_payroll_history(uuid,integer,integer)'::regprocedure) into v_def;
 v_def:=replace(v_def,
  $old$if p_limit<1 or p_limit>100 or p_offset<0 then$old$,
  $new$if p_limit is null or p_offset is null or p_limit<1 or p_limit>100 or p_offset<0 then$new$);
 execute v_def;
end
$patch$;