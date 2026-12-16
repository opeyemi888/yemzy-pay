create or replace function public.api_list_business_employees(p_business_id uuid,p_limit integer default 100,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_total integer; v_items jsonb;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_limit is null or p_limit<1 or p_limit>500 or p_offset is null or p_offset<0 or p_offset>100000 then raise exception 'Employee API pagination must use limit 1-500 and offset 0-100000' using errcode='22023'; end if;
 select count(*) into v_total from public.employees e where e.business_id=p_business_id and e.archived_at is null;
 select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'full_name',x.full_name,'email',x.email,'phone',x.phone,'job_title',x.job_title,'department',x.department,
  'employment_type',x.employment_type,'start_date',x.start_date,'status',x.status,'primary_branch_id',x.primary_branch_id,'department_id',x.department_id) order by x.full_name),'[]'::jsonb)
 into v_items from (select e.* from public.employees e where e.business_id=p_business_id and e.archived_at is null order by e.full_name,e.id limit p_limit offset p_offset) x;
 return jsonb_build_object('items',v_items,'total',v_total,'limit',p_limit,'offset',p_offset);
end;
$function$;
revoke all on function public.api_list_business_employees(uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.api_list_business_employees(uuid,integer,integer) to service_role;
