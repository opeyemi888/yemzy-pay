create or replace function public.get_unified_payroll_candidate_summary(
  p_business_id uuid,
  p_window_start date,
  p_window_end date
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_ids uuid[];
  v_count bigint;
  v_total numeric;
  v_blocked bigint;
begin
  select
    coalesce(array_agg(c.employee_id order by c.full_name,c.employee_id) filter(where not c.already_in_open_payroll),array[]::uuid[]),
    count(*) filter(where not c.already_in_open_payroll),
    coalesce(sum(c.salary_kobo) filter(where not c.already_in_open_payroll),0),
    count(*) filter(where c.already_in_open_payroll)
  into v_ids,v_count,v_total,v_blocked
  from public.get_unified_payroll_candidates(p_business_id,p_window_start,p_window_end) c;

  return jsonb_build_object(
    'eligible_employee_ids',to_jsonb(v_ids),
    'eligible_count',v_count,
    'eligible_salary_total_kobo',v_total,
    'already_in_open_payroll_count',v_blocked
  );
end;
$function$;

create or replace function public.get_unified_payroll_candidates_page(
  p_business_id uuid,
  p_window_start date,
  p_window_end date,
  p_page integer,
  p_page_size integer,
  p_search text,
  p_branch_id uuid,
  p_department_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_search text:=nullif(btrim(p_search),'');
  v_total bigint;
  v_eligible bigint;
  v_rows jsonb;
  v_branches jsonb;
  v_departments jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then
    raise exception 'Choose a valid employee page' using errcode='22023';
  end if;

  with candidates as (
    select c.*,e.email as employee_email,e.phone as employee_phone
    from public.get_unified_payroll_candidates(p_business_id,p_window_start,p_window_end) c
    join public.employees e on e.id=c.employee_id and e.business_id=p_business_id
    where (p_branch_id is null or c.primary_branch_id=p_branch_id)
      and (p_department_id is null or c.department_id=p_department_id)
      and (v_search is null or c.full_name ilike '%'||v_search||'%'
        or coalesce(e.email,'') ilike '%'||v_search||'%'
        or coalesce(e.phone,'') ilike '%'||v_search||'%'
        or coalesce(c.branch_name,'') ilike '%'||v_search||'%'
        or coalesce(c.department_name,'') ilike '%'||v_search||'%')
  )
  select count(*),count(*) filter(where not already_in_open_payroll)
  into v_total,v_eligible from candidates;

  with candidates as (
    select c.*,e.email as employee_email,e.phone as employee_phone
    from public.get_unified_payroll_candidates(p_business_id,p_window_start,p_window_end) c
    join public.employees e on e.id=c.employee_id and e.business_id=p_business_id
    where (p_branch_id is null or c.primary_branch_id=p_branch_id)
      and (p_department_id is null or c.department_id=p_department_id)
      and (v_search is null or c.full_name ilike '%'||v_search||'%'
        or coalesce(e.email,'') ilike '%'||v_search||'%'
        or coalesce(e.phone,'') ilike '%'||v_search||'%'
        or coalesce(c.branch_name,'') ilike '%'||v_search||'%'
        or coalesce(c.department_name,'') ilike '%'||v_search||'%')
  )
  select coalesce(jsonb_agg(to_jsonb(page_rows) order by page_rows.full_name,page_rows.employee_id),'[]'::jsonb)
  into v_rows
  from (select * from candidates order by full_name,employee_id limit p_page_size offset (p_page*p_page_size)) page_rows;

  with candidates as (
    select * from public.get_unified_payroll_candidates(p_business_id,p_window_start,p_window_end)
  )
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb)
  into v_branches
  from (select distinct primary_branch_id as id,branch_name as name from candidates where primary_branch_id is not null and branch_name is not null) x;

  with candidates as (
    select * from public.get_unified_payroll_candidates(p_business_id,p_window_start,p_window_end)
  )
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb)
  into v_departments
  from (select distinct department_id as id,department_name as name from candidates where department_id is not null and department_name is not null) x;

  return jsonb_build_object('rows',v_rows,'total_count',v_total,'eligible_count',v_eligible,
    'page',p_page,'page_size',p_page_size,'branch_options',v_branches,'department_options',v_departments);
end;
$function$;

revoke all on function public.get_unified_payroll_candidate_summary(uuid,date,date) from public;
revoke all on function public.get_unified_payroll_candidates_page(uuid,date,date,integer,integer,text,uuid,uuid) from public;
grant execute on function public.get_unified_payroll_candidate_summary(uuid,date,date) to authenticated;
grant execute on function public.get_unified_payroll_candidates_page(uuid,date,date,integer,integer,text,uuid,uuid) to authenticated;
