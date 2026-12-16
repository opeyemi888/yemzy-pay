do $patch$
declare r record; v_def text;
begin
 for r in
   select p.oid
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public'
     and p.proname in ('update_payroll_draft_item','submit_payroll_for_approval','review_payroll',
       'release_payroll_for_payment','record_payroll_payment','cancel_payroll_draft')
 loop
   v_def := pg_get_functiondef(r.oid);
   v_def := replace(v_def, 'if v_role not in', 'if coalesce(v_role, '''') not in');
   execute v_def;
 end loop;
end
$patch$;