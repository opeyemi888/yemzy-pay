begin;

-- Return every saved workbook; users are not capped at an arbitrary history page size.
create or replace function public.list_bulk_employee_import_workbooks(p_business_id uuid)
returns table(
  batch_id uuid,
  status text,
  row_count integer,
  created_count integer,
  title text,
  created_at timestamptz,
  completed_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_plan text;
  v_enabled boolean;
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
    raise exception 'You do not have permission to view spreadsheets' using errcode = '42501';
  end if;

  return query
  select
    b.id,
    case
      when a.status = 'pending' then 'pending_approval'
      when a.status = 'rejected' then 'rejected'
      else b.status
    end,
    b.row_count,
    b.created_count,
    coalesce(b.title, 'Employee spreadsheet'),
    b.created_at,
    b.completed_at
  from private.bulk_employee_import_batches b
  left join private.bulk_employee_import_approvals a
    on a.batch_id = b.id and a.business_id = b.business_id
  where b.business_id = p_business_id
    and b.created_by = v_actor
  order by b.updated_at desc, b.created_at desc;
end;
$function$;

revoke all on function public.list_bulk_employee_import_workbooks(uuid) from public, anon;
grant execute on function public.list_bulk_employee_import_workbooks(uuid) to authenticated;

commit;
