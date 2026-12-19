-- Do not allow salary-view-only users to register bulk employee rows.
-- Registration requires employee management plus salary management/view access.

create or replace function public.bulk_register_employees(
  p_business_id uuid,p_batch_id uuid,p_rows jsonb
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_plan text; v_approval_enabled boolean;
  v_approval private.bulk_employee_import_approvals%rowtype; v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null) then
    raise exception 'Employee management, salary management and salary viewing permissions are required to register spreadsheet rows'
      using errcode='42501';
  end if;
  select plan_code into v_plan from private.resolve_business_entitlement(p_business_id,'employees.bulk_import_export');
  select coalesce(is_enabled,false) into v_approval_enabled
    from private.resolve_business_entitlement(p_business_id,'employees.bulk_approval_workflow');
  if coalesce(v_approval_enabled,false) and v_plan='business' then
    select * into v_approval from private.bulk_employee_import_approvals
    where business_id=p_business_id and batch_id=p_batch_id for update;
    if not found or v_approval.status<>'approved' or v_approval.approved_by is distinct from v_actor then
      raise exception 'Business/Enterprise bulk imports must be approved before registration' using errcode='42501';
    end if;
  end if;
  v_result:=private.bulk_register_employees_unchecked(p_business_id,p_batch_id,p_rows);
  if coalesce(v_approval_enabled,false) and v_plan='business' then
    update private.bulk_employee_import_approvals set status='completed',completed_at=now(),updated_at=now()
    where business_id=p_business_id and batch_id=p_batch_id;
  end if;
  insert into private.bulk_employee_import_audit_log(
    business_id,batch_id,actor_user_id,action,row_count,details
  ) values(p_business_id,p_batch_id,v_actor,'employees_registered',
    coalesce((v_result->>'created_count')::integer,0),v_result);
  return v_result;
end;
$function$;

revoke all on function public.bulk_register_employees(uuid,uuid,jsonb) from public,anon;
grant execute on function public.bulk_register_employees(uuid,uuid,jsonb) to authenticated;
