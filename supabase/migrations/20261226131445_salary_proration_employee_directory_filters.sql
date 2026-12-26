create or replace function public.list_salary_proration_employees(p_business_id uuid,p_page integer default 0,p_page_size integer default 25,p_search text default null,p_branch_id uuid default null,p_department_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if p_business_id is null or not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then raise exception 'Choose a valid employee page' using errcode='22023';end if;
 with visible as materialized(
  select e.id,e.full_name,e.job_title,e.department,e.department_id,e.primary_branch_id,br.name branch_name,e.salary_kobo,e.pay_frequency,e.working_days,e.pay_schedule_configured,e.start_date,e.status
  from public.employees e left join public.branches br on br.id=e.primary_branch_id and br.business_id=e.business_id
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
   and (p_branch_id is null or e.primary_branch_id=p_branch_id) and (p_department_id is null or e.department_id=p_department_id)
   and (public.is_business_owner(p_business_id) or (private.user_has_business_permission(p_business_id,v_user,'payroll.view',e.primary_branch_id,e.department_id) and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id)))
   and (nullif(btrim(p_search),'') is null or e.full_name ilike '%'||btrim(p_search)||'%' or coalesce(e.job_title,'') ilike '%'||btrim(p_search)||'%' or coalesce(e.department,'') ilike '%'||btrim(p_search)||'%' or coalesce(br.name,'') ilike '%'||btrim(p_search)||'%')
 ),page_rows as(select * from visible order by full_name,id limit p_page_size offset(p_page*p_page_size)),
 branches as(select distinct primary_branch_id id,branch_name name from visible where primary_branch_id is not null and branch_name is not null),
 departments as(select distinct department_id id,department name from visible where department_id is not null and department is not null)
 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(p) order by p.full_name,p.id) from page_rows p),'[]'::jsonb),'total_count',(select count(*) from visible),'page',p_page,'page_size',p_page_size,'branch_options',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from branches),'[]'::jsonb),'department_options',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from departments),'[]'::jsonb)) into v_result;
 return v_result;
end;$$;