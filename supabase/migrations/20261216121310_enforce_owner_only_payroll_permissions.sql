do $patch$
declare r record; v_def text;
begin
 for r in
   select p.oid
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname in (
    'cancel_payroll_draft','record_payroll_payment','release_payroll_for_payment',
    'review_payroll','submit_payroll_for_approval','update_payroll_draft_item'
   )
 loop
   v_def := pg_get_functiondef(r.oid);
   v_def := replace(v_def, 'coalesce(v_role, '''') not in (''owner'',''admin'')', 'coalesce(v_role, '''') <> ''owner''');
   execute v_def;
 end loop;
end
$patch$;