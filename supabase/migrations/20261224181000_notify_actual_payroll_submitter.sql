do $migration$
declare v_def text; v_new text;
begin
 v_def:=pg_get_functiondef('public.review_payroll(uuid,uuid,text,text,text)'::regprocedure);
 v_new:=replace(v_def,'v_run.created_by','v_run.updated_by');
 if v_new=v_def then raise exception 'Could not locate submitted payroll actor references'; end if;
 execute v_new;
end;
$migration$;