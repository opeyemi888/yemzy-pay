do $migration$
declare v_def text; v_next text;
begin
 select pg_get_functiondef('public.bulk_register_employees(uuid,uuid,jsonb)'::regprocedure) into v_def;
 v_next := replace(v_def,
   $old$where business_id=p_business_id and archived_at is null;$old$,
   $new$where business_id=p_business_id;$new$);
 if v_next=v_def then
   if position('where business_id=p_business_id;' in v_def)=0 then raise exception 'Could not align employee quota count with existing employee creation policy'; end if;
 else execute v_next; end if;
end;
$migration$;