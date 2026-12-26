create or replace function public.list_salary_proration_employees(p_business_id uuid,p_page integer default 0,p_page_size integer default 25,p_search text default null,p_branch_id uuid default null,p_department_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if p_business_id is null or not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then raise exception 'Choose a valid employee page' using errcode='22023';end if;
 with all_visible as materialized(
  select e.id,e.full_name,e.job_title,e.department,e.department_id,e.primary_branch_id,br.name branch_name,e.salary_kobo,e.pay_frequency,e.working_days,e.pay_schedule_configured,e.start_date,e.status
  from public.employees e left join public.branches br on br.id=e.primary_branch_id and br.business_id=e.business_id
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
   and (public.is_business_owner(p_business_id) or (private.user_has_business_permission(p_business_id,v_user,'payroll.view',e.primary_branch_id,e.department_id) and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id)))
 ),filtered as materialized(
  select * from all_visible where (p_branch_id is null or primary_branch_id=p_branch_id) and (p_department_id is null or department_id=p_department_id)
   and (nullif(btrim(p_search),'') is null or full_name ilike '%'||btrim(p_search)||'%' or coalesce(job_title,'') ilike '%'||btrim(p_search)||'%' or coalesce(department,'') ilike '%'||btrim(p_search)||'%' or coalesce(branch_name,'') ilike '%'||btrim(p_search)||'%')
 ),page_rows as(select * from filtered order by full_name,id limit p_page_size offset(p_page*p_page_size)),
 branches as(select distinct primary_branch_id id,branch_name name from all_visible where primary_branch_id is not null and branch_name is not null),
 departments as(select distinct department_id id,department name from all_visible where department_id is not null and department is not null)
 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(p) order by p.full_name,p.id) from page_rows p),'[]'::jsonb),'total_count',(select count(*) from filtered),'page',p_page,'page_size',p_page_size,'branch_options',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from branches),'[]'::jsonb),'department_options',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name) from departments),'[]'::jsonb)) into v_result;
 return v_result;
end;$$;

create or replace function public.list_salary_proration_drafts(p_business_id uuid,p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_rows jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000';end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501';end if;
 if p_limit is null or p_limit not between 1 and 100 then raise exception 'Choose a valid draft limit' using errcode='22023';end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) and not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null) then raise exception 'Payroll access required' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'period_start',r.period_start,'period_end',r.period_end,'status',r.status,'pay_frequency',r.pay_frequency,'created_at',r.created_at) order by r.created_at desc),'[]'::jsonb) into v_rows
 from(select * from private.payroll_runs where business_id=p_business_id and status='draft' and private.user_can_manage_owned_business_work(p_business_id,created_by,'payroll.prepare',array['payroll.view'],null,null) order by created_at desc limit p_limit)r;
 return v_rows;
end;$$;
revoke all on function public.list_salary_proration_drafts(uuid,integer) from public,anon;
grant execute on function public.list_salary_proration_drafts(uuid,integer) to authenticated;