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
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then
    raise exception 'Choose a valid employee page' using errcode='22023';
  end if;

  with candidates as materialized (
    select c.*,e.email as employee_email,e.phone as employee_phone
    from public.get_unified_payroll_candidates(p_business_id,p_window_start,p_window_end) c
    join public.employees e on e.id=c.employee_id and e.business_id=p_business_id
  ),
  filtered as materialized (
    select * from candidates
    where (p_branch_id is null or primary_branch_id=p_branch_id)
      and (p_department_id is null or department_id=p_department_id)
      and (nullif(btrim(p_search),'') is null
        or full_name ilike '%'||btrim(p_search)||'%'
        or coalesce(employee_email,'') ilike '%'||btrim(p_search)||'%'
        or coalesce(employee_phone,'') ilike '%'||btrim(p_search)||'%'
        or coalesce(branch_name,'') ilike '%'||btrim(p_search)||'%'
        or coalesce(department_name,'') ilike '%'||btrim(p_search)||'%')
  ),
  page_rows as (
    select * from filtered order by full_name,employee_id
    limit p_page_size offset (p_page*p_page_size)
  ),
  branch_options as (
    select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) as value
    from (select distinct primary_branch_id as id,branch_name as name from candidates
      where primary_branch_id is not null and branch_name is not null) x
  ),
  department_options as (
    select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) as value
    from (select distinct department_id as id,department_name as name from candidates
      where department_id is not null and department_name is not null) x
  )
  select jsonb_build_object(
    'rows',coalesce((select jsonb_agg(to_jsonb(p) order by p.full_name,p.employee_id) from page_rows p),'[]'::jsonb),
    'total_count',(select count(*) from filtered),
    'eligible_count',(select count(*) from filtered where not already_in_open_payroll),
    'page',p_page,
    'page_size',p_page_size,
    'branch_options',(select value from branch_options),
    'department_options',(select value from department_options)
  ) into v_result;

  return v_result;
end;
$function$;
