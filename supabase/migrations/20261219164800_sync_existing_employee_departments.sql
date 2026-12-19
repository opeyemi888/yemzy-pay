
create or replace function public.sync_employee_department_folders(p_business_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_created integer:=0;
  v_linked integer:=0;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_member(p_business_id) then
    raise exception 'Business membership required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.departments',1);
  if not private.user_has_business_permission(p_business_id,v_actor,'departments.manage',null,null) then
    raise exception 'Department management permission is required to organise existing employees' using errcode='42501';
  end if;

  with missing_departments as (
    select distinct on (e.business_id,e.primary_branch_id,lower(btrim(e.department)))
      e.business_id,e.primary_branch_id,btrim(e.department) as name,coalesce(e.created_by,v_actor) as created_by
    from public.employees e
    where e.business_id=p_business_id
      and e.archived_at is null
      and nullif(btrim(e.department),'') is not null
      and not exists (
        select 1 from public.departments d
        where d.business_id=e.business_id
          and d.branch_id is not distinct from e.primary_branch_id
          and lower(btrim(d.name))=lower(btrim(e.department))
      )
    order by e.business_id,e.primary_branch_id,lower(btrim(e.department)),e.created_at,e.id
  ), inserted as (
    insert into public.departments(business_id,branch_id,name,created_by)
    select business_id,primary_branch_id,name,created_by from missing_departments
    returning id
  )
  select count(*)::int into v_created from inserted;

  update public.employees e
     set department_id=d.id
    from public.departments d
   where e.business_id=p_business_id
     and e.archived_at is null
     and nullif(btrim(e.department),'') is not null
     and d.business_id=e.business_id
     and d.branch_id is not distinct from e.primary_branch_id
     and lower(btrim(d.name))=lower(btrim(e.department))
     and e.department_id is distinct from d.id;

  get diagnostics v_linked = row_count;

  return jsonb_build_object('departments_created',v_created,'employees_linked',v_linked);
end;
$function$;

revoke all on function public.sync_employee_department_folders(uuid) from public,anon;
grant execute on function public.sync_employee_department_folders(uuid) to authenticated;
