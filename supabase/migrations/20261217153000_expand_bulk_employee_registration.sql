begin;

-- Keep the agreed total employee allowances separate from per-table capacity.
update public.subscription_plan_entitlements e
set limit_value = case p.plan_code when 'professional' then 500 when 'business' then 5000 else e.limit_value end,
    updated_at = now()
from public.subscription_plans p
where e.plan_id = p.id
  and e.feature_key = 'workforce.employee_limit'
  and p.plan_code in ('professional','business');

create table if not exists private.bulk_employee_import_batches (
  id uuid primary key,
  business_id uuid not null references public.businesses(id) on delete cascade,
  created_by uuid not null,
  status text not null default 'draft' check (status in ('draft','completed')),
  row_count integer not null default 0 check (row_count between 0 and 1000),
  encrypted_payload bytea,
  encryption_key_version smallint,
  created_count integer not null default 0,
  created_employee_ids uuid[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz,
  constraint bulk_employee_import_batches_payload_state check (
    (status = 'draft' and encrypted_payload is not null and encryption_key_version is not null)
    or (status = 'completed' and encrypted_payload is null and completed_at is not null)
  )
);

create index if not exists bulk_employee_import_batches_business_created_idx
on private.bulk_employee_import_batches(business_id, created_at desc);

revoke all on private.bulk_employee_import_batches from public, anon, authenticated;

create or replace function public.save_bulk_employee_import_draft(
  p_business_id uuid,
  p_batch_id uuid,
  p_rows jsonb
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_plan text;
  v_enabled boolean;
  v_limit bigint;
  v_capacity integer;
  v_count integer;
  v_encrypted bytea;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_batch_id is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'A business, batch and employee table are required' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null) then
    raise exception 'You do not have permission to register employees' using errcode='42501';
  end if;
  select plan_code,is_enabled,limit_value into v_plan,v_enabled,v_limit
  from private.resolve_business_entitlement(p_business_id,'employees.bulk_import_export');
  if not coalesce(v_enabled,false) or v_plan not in ('professional','business') then
    raise exception 'Bulk employee registration is available on Professional and Enterprise plans only' using errcode='42501';
  end if;
  v_capacity := case v_plan when 'professional' then 200 else 1000 end;
  v_count := jsonb_array_length(p_rows);
  if v_count < 1 or v_count > v_capacity then
    raise exception 'This plan allows up to % rows per table',v_capacity using errcode='22023';
  end if;
  if v_limit is not null and (select count(*) from public.employees e where e.business_id=p_business_id and e.archived_at is null) >= v_limit then
    raise exception 'You have reached your employee registration limit' using errcode='P0001';
  end if;
  v_encrypted := private.encrypt_bank_payload(p_rows::text,1);
  insert into private.bulk_employee_import_batches(id,business_id,created_by,status,row_count,encrypted_payload,encryption_key_version,updated_at)
  values(p_batch_id,p_business_id,v_actor,'draft',v_count,v_encrypted,1,now())
  on conflict(id) do update
    set row_count=excluded.row_count, encrypted_payload=excluded.encrypted_payload,
        encryption_key_version=excluded.encryption_key_version, updated_at=now()
    where private.bulk_employee_import_batches.business_id=excluded.business_id
      and private.bulk_employee_import_batches.created_by=v_actor
      and private.bulk_employee_import_batches.status='draft';
  if not found then raise exception 'This batch cannot be changed' using errcode='42501'; end if;
  return jsonb_build_object('batch_id',p_batch_id,'status','draft','row_count',v_count,'table_capacity',v_capacity);
end;
$function$;

create or replace function public.get_bulk_employee_import_draft(
  p_business_id uuid,
  p_batch_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_actor uuid := auth.uid(); v_row private.bulk_employee_import_batches%rowtype;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null) then
    raise exception 'You do not have permission to access this import' using errcode='42501';
  end if;
  select * into v_row from private.bulk_employee_import_batches
   where id=p_batch_id and business_id=p_business_id and created_by=v_actor and status='draft';
  if not found then raise exception 'Draft not found' using errcode='P0002'; end if;
  return jsonb_build_object('batch_id',v_row.id,'status',v_row.status,'rows',private.decrypt_bank_payload(v_row.encrypted_payload,v_row.encryption_key_version)::jsonb);
end;
$function$;

create or replace function public.list_bulk_employee_import_batches(p_business_id uuid)
returns table(batch_id uuid,status text,row_count integer,created_count integer,created_at timestamptz,completed_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_actor uuid := auth.uid();
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)
    or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null) then
   raise exception 'You do not have permission to view import history' using errcode='42501';
 end if;
 return query select b.id,b.status,b.row_count,b.created_count,b.created_at,b.completed_at
 from private.bulk_employee_import_batches b
 where b.business_id=p_business_id and b.created_by=v_actor
 order by b.created_at desc limit 100;
end;
$function$;

create or replace function public.bulk_register_employees(
  p_business_id uuid,
  p_batch_id uuid,
  p_rows jsonb
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_actor uuid := auth.uid();
 v_plan text;
 v_enabled boolean;
 v_capacity integer;
 v_count integer;
 v_existing private.bulk_employee_import_batches%rowtype;
 v_row jsonb;
 v_employee_id uuid;
 v_ids uuid[] := '{}';
 v_created integer := 0;
 v_name text;
 v_email text;
 v_phone text;
 v_salary bigint;
 v_frequency text;
 v_bank jsonb;
 v_account text;
 v_bank_name text;
 v_account_name text;
 v_workdays smallint[];
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or p_batch_id is null or jsonb_typeof(p_rows) <> 'array' then
   raise exception 'A business, batch and employee table are required' using errcode='22023';
 end if;
 if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)
    or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null) then
   raise exception 'You do not have permission to register employees' using errcode='42501';
 end if;
 select plan_code,is_enabled into v_plan,v_enabled
 from private.resolve_business_entitlement(p_business_id,'employees.bulk_import_export');
 if not coalesce(v_enabled,false) or v_plan not in ('professional','business') then
   raise exception 'Bulk employee registration is available on Professional and Enterprise plans only' using errcode='42501';
 end if;
 v_capacity := case v_plan when 'professional' then 200 else 1000 end;
 v_count := jsonb_array_length(p_rows);
 if v_count < 1 or v_count > v_capacity then
   raise exception 'This plan allows up to % rows per table',v_capacity using errcode='22023';
 end if;
 -- Serialise submissions per business and prevent retries from duplicating employee records.
 perform 1 from public.businesses where id=p_business_id for update;
 select * into v_existing from private.bulk_employee_import_batches where id=p_batch_id for update;
 if found and v_existing.business_id<>p_business_id then raise exception 'Batch does not belong to this business' using errcode='42501'; end if;
 if found and v_existing.status='completed' then
   return jsonb_build_object('batch_id',p_batch_id,'status','completed','created_count',v_existing.created_count,'employee_ids',to_jsonb(v_existing.created_employee_ids),'replayed',true);
 end if;
 if found and v_existing.created_by<>v_actor then raise exception 'Batch belongs to another user' using errcode='42501'; end if;
 -- Validate all rows before writing any employee.
 for v_row in select value from jsonb_array_elements(p_rows) loop
   v_name := nullif(btrim(v_row->>'full_name'),'');
   if v_name is null then raise exception 'Every row needs a full name' using errcode='22023'; end if;
   v_salary := nullif(v_row->>'salary_kobo','')::bigint;
   if v_salary is null or v_salary < 0 then raise exception 'Every row needs a valid non-negative salary_kobo amount' using errcode='22023'; end if;
   v_frequency := lower(coalesce(nullif(v_row->>'pay_frequency',''),'monthly'));
   if v_frequency not in ('daily','weekly','monthly','quarterly','custom') then raise exception 'Invalid pay frequency for %',v_name using errcode='22023'; end if;
   if nullif(v_row->>'payday_time','') is null then raise exception 'Expected payday time is required for %',v_name using errcode='22023'; end if;
   if nullif(v_row->>'payday_timezone','') is null then raise exception 'Payday timezone is required for %',v_name using errcode='22023'; end if;
   if v_row ? 'bank_account_number' and nullif(v_row->>'bank_account_number','') is not null
      and (v_row->>'bank_account_number') !~ '^[0-9]{10}$' then
     raise exception 'Bank account number must contain exactly 10 digits for %',v_name using errcode='22023';
   end if;
 end loop;
 -- Existing employee limit check counts active and inactive non-archived employee records.
 declare
   v_total bigint;
   v_limit bigint;
 begin
   select limit_value into v_limit from private.resolve_business_entitlement(p_business_id,'workforce.employee_limit');
   select count(*) into v_total from public.employees where business_id=p_business_id and archived_at is null;
   if v_limit is not null and v_total+v_count>v_limit then
     raise exception 'You have reached your employee registration limit. Upgrade your plan to register more employees.' using errcode='P0001';
   end if;
 end;
 for v_row in select value from jsonb_array_elements(p_rows) loop
   v_workdays := case when jsonb_typeof(v_row->'working_days')='array'
      then array(select jsonb_array_elements_text(v_row->'working_days')::smallint)
      else array[1,2,3,4,5]::smallint[] end;
   v_employee_id := public.create_employee_with_schedule(
     p_business_id,
     nullif(btrim(v_row->>'full_name'),''),
     nullif(btrim(v_row->>'email'),''),
     nullif(btrim(v_row->>'phone'),''),
     nullif(btrim(v_row->>'job_title'),''),
     nullif(btrim(v_row->>'department'),''),
     coalesce(nullif(v_row->>'employment_type',''),'full-time'),
     (v_row->>'salary_kobo')::bigint,
     coalesce(nullif(v_row->>'pay_frequency',''),'monthly'),
     nullif(v_row->>'custom_interval_value','')::integer,
     nullif(v_row->>'custom_interval_unit',''),
     nullif(v_row->>'start_date','')::date,
     nullif(v_row->>'payday_weekday','')::smallint,
     nullif(v_row->>'payday_day_of_month','')::smallint,
     coalesce((v_row->>'payday_month_end')::boolean,false),
     v_workdays,
     (v_row->>'payday_time')::time,
     coalesce(nullif(v_row->>'payday_timezone',''),'Africa/Lagos')
   );
   v_bank := coalesce(v_row->'bank_details','{}'::jsonb);
   v_account := nullif(v_bank->>'account_number','');
   if v_account is not null then
     if v_account !~ '^[0-9]{10}$' then raise exception 'Invalid bank account number for %',v_row->>'full_name' using errcode='22023'; end if;
     v_bank_name := nullif(btrim(v_bank->>'bank_name'),'');
     v_account_name := nullif(btrim(v_bank->>'account_name'),'');
     if v_bank_name is null or v_account_name is null then raise exception 'Bank name and account name are required when adding bank details' using errcode='22023'; end if;
     insert into public.employee_bank_details(employee_id,business_id,encrypted_payload,account_number_last4,encryption_key_version,created_by)
     values(v_employee_id,p_business_id,private.encrypt_bank_payload(jsonb_build_object('bank_name',v_bank_name,'account_name',v_account_name,'account_number',v_account)::text,1),right(v_account,4),1,v_actor);
   end if;
   v_ids := array_append(v_ids,v_employee_id);
   v_created := v_created+1;
 end loop;
 if v_existing.id is null then
   insert into private.bulk_employee_import_batches(id,business_id,created_by,status,row_count,encrypted_payload,encryption_key_version,created_count,created_employee_ids,completed_at)
   values(p_batch_id,p_business_id,v_actor,'completed',v_count,null,null,v_created,v_ids,now());
 else
   update private.bulk_employee_import_batches set status='completed',row_count=v_count,encrypted_payload=null,encryption_key_version=null,
     created_count=v_created,created_employee_ids=v_ids,completed_at=now(),updated_at=now()
   where id=p_batch_id and business_id=p_business_id and created_by=v_actor and status='draft';
 end if;
 return jsonb_build_object('batch_id',p_batch_id,'status','completed','created_count',v_created,'employee_ids',to_jsonb(v_ids),'replayed',false);
end;
$function$;

revoke all on function public.save_bulk_employee_import_draft(uuid,uuid,jsonb) from public,anon;
revoke all on function public.get_bulk_employee_import_draft(uuid,uuid) from public,anon;
revoke all on function public.list_bulk_employee_import_batches(uuid) from public,anon;
revoke all on function public.bulk_register_employees(uuid,uuid,jsonb) from public,anon;
grant execute on function public.save_bulk_employee_import_draft(uuid,uuid,jsonb) to authenticated;
grant execute on function public.get_bulk_employee_import_draft(uuid,uuid) to authenticated;
grant execute on function public.list_bulk_employee_import_batches(uuid) to authenticated;
grant execute on function public.bulk_register_employees(uuid,uuid,jsonb) to authenticated;

commit;