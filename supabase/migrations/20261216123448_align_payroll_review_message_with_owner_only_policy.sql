do $patch$
declare v_def text;
begin
 select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
 v_def:=replace(v_def,$old$Only an owner or admin can review payroll$old$,$new$Only the business owner can review payroll$new$);
 execute v_def;
end
$patch$;