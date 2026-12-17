create or replace function private.get_bulk_employee_import_approval_preview_impl(
  p_business_id uuid,
  p_batch_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_enabled boolean;
  v_batch private.bulk_employee_import_batches%rowtype;
  v_submitted_at timestamptz;
  v_rows jsonb;
  v_preview jsonb;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  select coalesce(is_enabled,false)
    into v_enabled
  from private.resolve_business_entitlement(p_business_id,'employees.bulk_approval_workflow');

  if not v_enabled then
    raise exception 'Bulk approval workflow is a Business/Enterprise feature' using errcode='42501';
  end if;

  if not private.user_has_business_permission(p_business_id,v_actor,'employees.bulk_import.approve',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null) then
    raise exception 'Bulk import approval and employee management permissions are required' using errcode='42501';
  end if;

  select b.*
    into v_batch
  from private.bulk_employee_import_batches b
  join private.bulk_employee_import_approvals a
    on a.batch_id=b.id
   and a.business_id=b.business_id
  where b.id=p_batch_id
    and b.business_id=p_business_id
    and b.status='draft'
    and a.status='pending';

  if not found then
    raise exception 'Pending import approval not found' using errcode='P0002';
  end if;

  select a.submitted_at
    into v_submitted_at
  from private.bulk_employee_import_approvals a
  where a.business_id=p_business_id
    and a.batch_id=p_batch_id
    and a.status='pending';

  v_rows := private.decrypt_bank_payload(
    v_batch.encrypted_payload,
    v_batch.encryption_key_version
  )::jsonb;

  if jsonb_typeof(v_rows)<>'array' then
    raise exception 'The saved spreadsheet data is invalid' using errcode='22023';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'row_number',x.ordinality,
        'full_name',x.value->>'full_name',
        'email',x.value->>'email',
        'phone',x.value->>'phone',
        'job_title',x.value->>'job_title',
        'department',x.value->>'department',
        'employment_type',x.value->>'employment_type',
        'salary_kobo',x.value->'salary_kobo',
        'pay_frequency',x.value->>'pay_frequency',
        'custom_interval_value',x.value->'custom_interval_value',
        'custom_interval_unit',x.value->>'custom_interval_unit',
        'start_date',x.value->>'start_date',
        'payday_weekday',x.value->'payday_weekday',
        'payday_day_of_month',x.value->'payday_day_of_month',
        'payday_month_end',x.value->'payday_month_end',
        'working_days',x.value->'working_days',
        'payday_time',x.value->>'payday_time',
        'payday_timezone',x.value->>'payday_timezone',
        'bank_name',x.value->'bank_details'->>'bank_name',
        'bank_account_name',x.value->'bank_details'->>'account_name',
        'bank_account_last4',case
          when nullif(x.value->'bank_details'->>'account_number','') is null then null
          else right(x.value->'bank_details'->>'account_number',4)
        end
      )
      order by x.ordinality
    ),
    '[]'::jsonb
  )
  into v_preview
  from jsonb_array_elements(v_rows) with ordinality as x(value,ordinality)
  where coalesce(
    nullif(btrim(x.value->>'full_name'),''),
    nullif(btrim(x.value->>'email'),''),
    nullif(btrim(x.value->>'phone'),''),
    nullif(btrim(x.value->>'job_title'),''),
    nullif(btrim(x.value->>'department'),''),
    nullif(x.value->>'salary_kobo','')
  ) is not null;

  return jsonb_build_object(
    'batch_id',v_batch.id,
    'title',coalesce(v_batch.title,'Employee spreadsheet'),
    'submitted_at',v_submitted_at,
    'row_count',jsonb_array_length(v_preview),
    'rows',v_preview
  );
end;
$function$;

revoke all on function private.get_bulk_employee_import_approval_preview_impl(uuid,uuid) from public,anon;
grant execute on function private.get_bulk_employee_import_approval_preview_impl(uuid,uuid) to authenticated;

create or replace function public.get_bulk_employee_import_approval_preview(
  p_business_id uuid,
  p_batch_id uuid
)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $function$
  select private.get_bulk_employee_import_approval_preview_impl(p_business_id,p_batch_id);
$function$;

revoke all on function public.get_bulk_employee_import_approval_preview(uuid,uuid) from public,anon;
grant execute on function public.get_bulk_employee_import_approval_preview(uuid,uuid) to authenticated;
