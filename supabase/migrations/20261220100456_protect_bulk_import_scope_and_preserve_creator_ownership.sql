create or replace function private.validate_bulk_employee_import_rows(
  p_business_id uuid,
  p_user_id uuid,
  p_rows jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_row jsonb;
  v_department text;
  v_branch uuid;
  v_department_id uuid;
  v_department_branch uuid;
  v_effective_branch uuid;
  v_salary bigint;
  v_frequency text;
  v_custom_value integer;
  v_custom_unit text;
  v_payday_weekday smallint;
  v_payday_day smallint;
  v_month_end boolean;
  v_workdays smallint[];
  v_payday_time time;
  v_payday_timezone text;
  v_bank jsonb;
  v_has_bank boolean;
begin
  if p_business_id is null or p_user_id is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)<1 then
    raise exception 'Invalid or empty bulk employee import payload' using errcode='22023';
  end if;
  for v_row in select value from jsonb_array_elements(p_rows) loop
    v_department:=nullif(btrim(v_row->>'department'),'');
    v_branch:=nullif(v_row->>'branch_id','')::uuid;
    if not private.user_can_create_employee(p_business_id,p_user_id,v_department,v_branch) then
      raise exception 'The submitted employee rows exceed the submitter''s assigned branch or department scope' using errcode='42501';
    end if;
    v_department_id:=null; v_department_branch:=null;
    if v_department is not null then
      select d.id,d.branch_id into v_department_id,v_department_branch
      from public.departments d
      where d.business_id=p_business_id and d.status='active'
        and lower(btrim(d.name))=lower(v_department)
        and (v_branch is null or d.branch_id is not distinct from v_branch)
      limit 1;
    end if;
    v_effective_branch:=coalesce(v_branch,v_department_branch);
    if v_branch is not null and not private.user_has_business_permission(p_business_id,p_user_id,'employees.move',v_branch,v_department_id) then
      raise exception 'Branch assignment requires employee move permission for the selected branch' using errcode='42501';
    end if;
    v_salary:=coalesce(nullif(v_row->>'salary_kobo','')::bigint,0);
    v_frequency:=lower(coalesce(nullif(v_row->>'pay_frequency',''),'monthly'));
    v_custom_value:=nullif(v_row->>'custom_interval_value','')::integer;
    v_custom_unit:=nullif(v_row->>'custom_interval_unit','');
    v_payday_weekday:=nullif(v_row->>'payday_weekday','')::smallint;
    v_payday_day:=nullif(v_row->>'payday_day_of_month','')::smallint;
    v_month_end:=coalesce(nullif(v_row->>'payday_month_end','')::boolean,false);
    v_workdays:=case when jsonb_typeof(v_row->'working_days')='array'
      then array(select jsonb_array_elements_text(v_row->'working_days')::smallint)
      else array[1,2,3,4,5]::smallint[] end;
    v_payday_time:=coalesce(nullif(v_row->>'payday_time','')::time,time '09:00');
    v_payday_timezone:=coalesce(nullif(v_row->>'payday_timezone',''),'Africa/Lagos');
    if not private.user_has_business_permission(p_business_id,p_user_id,'salary.manage',v_effective_branch,v_department_id) then
      if v_salary>0 or v_frequency<>'monthly' or v_custom_value is not null or v_custom_unit is not null
         or v_payday_weekday is not null or v_payday_day is not null or v_month_end is not true
         or v_workdays is distinct from array[1,2,3,4,5]::smallint[]
         or v_payday_time is distinct from time '09:00' or v_payday_timezone<>'Africa/Lagos' then
        raise exception 'The submitter is not authorised to include salary or pay-schedule changes in this bulk import' using errcode='42501';
      end if;
    end if;
    v_bank:=coalesce(v_row->'bank_details','{}'::jsonb);
    v_has_bank:=nullif(btrim(v_bank->>'bank_name'),'') is not null
      or nullif(btrim(v_bank->>'account_name'),'') is not null
      or nullif(btrim(v_bank->>'account_number'),'') is not null;
    if v_has_bank then
      if not private.user_has_business_permission(p_business_id,p_user_id,'employees.bank_details.manage',v_effective_branch,v_department_id) then
        raise exception 'The submitter is not authorised to add bank details for this branch and department' using errcode='42501';
      end if;
      if nullif(btrim(v_bank->>'bank_name'),'') is null
         or nullif(btrim(v_bank->>'account_name'),'') is null
         or coalesce(v_bank->>'account_number','') !~ '^[0-9]{10}$' then
        raise exception 'Complete all bank fields and enter a valid 10-digit account number' using errcode='22023';
      end if;
    end if;
  end loop;
end;
$function$;

revoke all on function private.validate_bulk_employee_import_rows(uuid,uuid,jsonb) from public, anon, authenticated;

create or replace function private.validate_bulk_employee_import_submission()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_batch private.bulk_employee_import_batches%rowtype;
  v_rows jsonb;
begin
  if new.status='pending' then
    select * into v_batch
    from private.bulk_employee_import_batches b
    where b.business_id=new.business_id and b.id=new.batch_id
      and b.created_by=new.submitted_by and b.status='draft'
    for update;
    if not found then
      raise exception 'The submitted bulk workbook is no longer editable or does not belong to the submitter' using errcode='42501';
    end if;
    v_rows:=private.decrypt_bank_payload(v_batch.encrypted_payload,v_batch.encryption_key_version)::jsonb;
    perform private.validate_bulk_employee_import_rows(new.business_id,new.submitted_by,v_rows);
  end if;
  return new;
end;
$function$;

create or replace function private.prevent_pending_bulk_import_draft_edits()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.encrypted_payload is distinct from old.encrypted_payload
     and exists(
       select 1 from private.bulk_employee_import_approvals a
       where a.business_id=old.business_id and a.batch_id=old.id and a.status='pending'
     ) then
    raise exception 'This bulk workbook is awaiting owner approval and cannot be edited' using errcode='55000';
  end if;
  return new;
end;
$function$;

drop trigger if exists validate_bulk_employee_import_submission on private.bulk_employee_import_approvals;
create trigger validate_bulk_employee_import_submission
before insert or update of status on private.bulk_employee_import_approvals
for each row execute function private.validate_bulk_employee_import_submission();

drop trigger if exists prevent_pending_bulk_import_draft_edits on private.bulk_employee_import_batches;
create trigger prevent_pending_bulk_import_draft_edits
before update of encrypted_payload on private.bulk_employee_import_batches
for each row execute function private.prevent_pending_bulk_import_draft_edits();

do $migration$
declare v_definition text; v_old text; v_new text;
begin
  v_definition:=pg_get_functiondef('private.bulk_register_employees_unchecked(uuid,uuid,jsonb)'::regprocedure);
  v_old:=' v_actor uuid := auth.uid();';
  v_new:=' v_actor uuid := auth.uid();
 v_work_owner uuid;';
  if position(v_old in v_definition)=0 then raise exception 'Bulk creator variable insertion point not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' -- Validate all rows before writing any employee.';
  v_new:=' select a.submitted_by into v_work_owner
 from private.bulk_employee_import_approvals a
 where a.business_id=p_business_id and a.batch_id=p_batch_id and a.status=''approved'';
 v_work_owner:=coalesce(v_work_owner,v_existing.created_by,v_actor);
 perform private.validate_bulk_employee_import_rows(p_business_id,v_work_owner,p_rows);
 -- Validate all rows before writing any employee.';
  if position(v_old in v_definition)=0 then raise exception 'Bulk row validation insertion point not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='private.user_has_business_permission(p_business_id,v_actor,''employees.bank_details.manage''';
  v_new:='private.user_has_business_permission(p_business_id,v_work_owner,''employees.bank_details.manage''';
  if position(v_old in v_definition)=0 then raise exception 'Bulk bank permission actor not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='   v_bank := coalesce(v_row->''bank_details'',''{}''::jsonb);';
  v_new:='   if v_work_owner is not null and v_work_owner is distinct from v_actor then
     update public.employees set created_by=v_work_owner
     where id=v_employee_id and business_id=p_business_id;
   end if;
   v_bank := coalesce(v_row->''bank_details'',''{}''::jsonb);';
  if position(v_old in v_definition)=0 then raise exception 'Bulk employee creator attribution insertion point not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='values(v_employee_id,p_business_id,private.encrypt_bank_payload(jsonb_build_object(''bank_name'',v_bank_name,''account_name'',v_account_name,''account_number'',v_account)::text,1),right(v_account,4),1,v_actor);';
  v_new:='values(v_employee_id,p_business_id,private.encrypt_bank_payload(jsonb_build_object(''bank_name'',v_bank_name,''account_name'',v_account_name,''account_number'',v_account)::text,1),right(v_account,4),1,v_work_owner);';
  if position(v_old in v_definition)=0 then raise exception 'Bulk bank creator attribution insertion point not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;
