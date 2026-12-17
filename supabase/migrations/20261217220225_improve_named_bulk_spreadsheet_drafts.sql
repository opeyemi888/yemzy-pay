begin;

-- Give every existing workbook a stable display name.
with numbered as (
  select id, row_number() over (
    partition by business_id, created_by
    order by created_at, id
  ) as workbook_number
  from private.bulk_employee_import_batches
)
update private.bulk_employee_import_batches b
set title = 'Spreadsheet ' || numbered.workbook_number::text
from numbered
where numbered.id = b.id
  and (b.title is null or b.title in ('Employee spreadsheet', 'Saved employee spreadsheet'));

-- Save named workbooks. Blank names are assigned sequentially per business/user.
-- Re-saving an existing workbook without a name keeps its current name.
create or replace function public.save_bulk_employee_import_draft_named(
  p_business_id uuid,
  p_batch_id uuid,
  p_rows jsonb,
  p_title text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_result jsonb;
  v_title text;
  v_existing_title text;
  v_next_number bigint;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_business_id is null or p_batch_id is null or pg_catalog.jsonb_typeof(p_rows) <> 'array' then
    raise exception 'A business, batch and spreadsheet rows are required' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_business_id::text || ':' || v_actor::text, 0)
  );

  select b.title into v_existing_title
  from private.bulk_employee_import_batches b
  where b.id = p_batch_id
    and b.business_id = p_business_id
    and b.created_by = v_actor
    and b.status = 'draft';

  v_title := nullif(left(btrim(coalesce(p_title, '')), 100), '');

  if v_title is null then
    v_title := v_existing_title;
  end if;

  if v_title is null then
    select count(*) + 1 into v_next_number
    from private.bulk_employee_import_batches b
    where b.business_id = p_business_id
      and b.created_by = v_actor;
    v_title := 'Spreadsheet ' || v_next_number::text;
  end if;

  v_result := public.save_bulk_employee_import_draft(
    p_business_id, p_batch_id, p_rows
  );

  update private.bulk_employee_import_batches b
  set title = v_title,
      updated_at = now()
  where b.id = p_batch_id
    and b.business_id = p_business_id
    and b.created_by = v_actor
    and b.status = 'draft';

  if not found then
    raise exception 'This spreadsheet cannot be renamed or saved' using errcode = '42501';
  end if;

  return v_result || pg_catalog.jsonb_build_object('title', v_title);
end;
$function$;

-- Return the saved workbook title together with its encrypted worksheet data.
create or replace function public.get_bulk_employee_import_draft(
  p_business_id uuid,
  p_batch_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_plan text;
  v_enabled boolean;
  v_row private.bulk_employee_import_batches%rowtype;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  select plan_code, is_enabled
    into v_plan, v_enabled
  from private.resolve_business_entitlement(p_business_id, 'employees.bulk_import_export');

  if not coalesce(v_enabled, false) or v_plan not in ('professional', 'business') then
    raise exception 'Bulk employee registration is not available on this plan' using errcode = '42501';
  end if;

  if not private.user_has_business_permission(p_business_id, v_actor, 'employees.manage', null, null)
     or not private.user_has_business_permission(p_business_id, v_actor, 'salary.manage', null, null)
     or not private.user_has_business_permission(p_business_id, v_actor, 'salary.view', null, null) then
    raise exception 'You do not have permission to access this spreadsheet' using errcode = '42501';
  end if;

  if exists (
    select 1
    from private.bulk_employee_import_approvals a
    where a.business_id = p_business_id
      and a.batch_id = p_batch_id
      and a.status = 'pending'
  ) then
    raise exception 'This spreadsheet is locked while awaiting approval' using errcode = '42501';
  end if;

  select * into v_row
  from private.bulk_employee_import_batches b
  where b.id = p_batch_id
    and b.business_id = p_business_id
    and b.created_by = v_actor
    and b.status = 'draft';

  if not found then
    raise exception 'Draft not found' using errcode = 'P0002';
  end if;

  return pg_catalog.jsonb_build_object(
    'batch_id', v_row.id,
    'status', v_row.status,
    'title', coalesce(v_row.title, 'Employee spreadsheet'),
    'rows', private.decrypt_bank_payload(v_row.encrypted_payload, v_row.encryption_key_version)::jsonb
  );
end;
$function$;

revoke all on function public.save_bulk_employee_import_draft_named(uuid, uuid, jsonb, text) from public, anon;
revoke all on function public.get_bulk_employee_import_draft(uuid, uuid) from public, anon;
grant execute on function public.save_bulk_employee_import_draft_named(uuid, uuid, jsonb, text) to authenticated;
grant execute on function public.get_bulk_employee_import_draft(uuid, uuid) to authenticated;

commit;
