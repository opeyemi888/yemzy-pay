do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.validate_bulk_employee_import_rows(uuid,uuid,jsonb)'::regprocedure) into v_def;
  v_old := 'v_has_bank boolean;';
  v_new := 'v_has_bank boolean; v_email text; v_seen_emails text[] := array[]::text[];';
  if position(v_old in v_def)=0 then raise exception 'Bulk import validator declaration not found'; end if;
  v_def := replace(v_def,v_old,v_new);

  v_old := 'for v_row in select value from jsonb_array_elements(p_rows) loop';
  v_new := v_old || E'\n  v_email := lower(nullif(btrim(v_row->>''email''),''''));' || E'\n  if v_email is not null then' || E'\n    if v_email = any(v_seen_emails) then raise exception ''This email appears more than once in the import.'' using errcode=''23505''; end if;' || E'\n    if exists(select 1 from public.employees e where e.business_id=p_business_id and lower(btrim(e.email))=v_email) then' || E'\n      raise exception ''This email already belongs to an employee in this business, including archived records. Restore the archived employee instead of importing a duplicate.'' using errcode=''23505'';' || E'\n    end if;' || E'\n    v_seen_emails := array_append(v_seen_emails,v_email);' || E'\n  end if;';
  if position(v_old in v_def)=0 then raise exception 'Bulk import row loop not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
