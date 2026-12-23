do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.revalidate_payroll_run_entitlement(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'approval_workflow_id_snapshot=null,approval_round=approval_round+1,updated_by=v_actor,updated_at=now()';
  v_new := 'approval_workflow_id_snapshot=null,approval_round=approval_round+1,version=version+1,updated_by=v_actor,updated_at=now()';
  if position(v_old in v_def)=0 then raise exception 'Payroll reset version increment point not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
