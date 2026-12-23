create or replace function public.get_payroll_run_detail(
  p_business_id uuid,
  p_payroll_run_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_overview jsonb;
  v_page jsonb;
begin
  v_overview:=public.get_payroll_run_overview(p_business_id,p_payroll_run_id);
  v_page:=public.get_payroll_run_items_page(p_business_id,p_payroll_run_id,0,100,null,null,null);
  return v_overview||jsonb_build_object(
    'items',coalesce(v_page->'items','[]'::jsonb),
    'items_page_size',100,
    'items_has_more',coalesce((v_page->>'total_count')::bigint,0)>100
  );
end;
$function$;
