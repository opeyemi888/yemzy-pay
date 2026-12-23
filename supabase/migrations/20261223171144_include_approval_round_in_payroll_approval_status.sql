do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('public.get_payroll_approval_status(uuid,uuid)'::regprocedure) into v_def;
  v_old := '''step_id'',s.id,''stage_order'',s.stage_order';
  v_new := '''step_id'',s.id,''approval_round'',s.approval_round,''stage_order'',s.stage_order';
  if position(v_old in v_def)=0 then raise exception 'Approval status JSON insertion point not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
