do $patch$
declare r record; v_def text;
begin
 for r in
   select p.oid
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname in (
    'create_payroll_draft','update_payroll_draft_item','submit_payroll_for_approval',
    'review_payroll','release_payroll_for_payment','record_payroll_payment',
    'get_payroll_run_detail','get_payroll_workspace','get_payroll_history','cancel_payroll_draft'
   )
 loop
   v_def := pg_get_functiondef(r.oid);
   v_def := replace(v_def, 'v_role is null or v_role not in (''owner'',''admin'')', 'coalesce(v_role, '''') <> ''owner''');
   v_def := replace(v_def, 'v_role not in (''owner'',''admin'')', 'coalesce(v_role, '''') <> ''owner''');
   execute v_def;
 end loop;
end
$patch$;