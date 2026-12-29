create or replace function public.get_support_trash()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid(); v_items jsonb;
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder support access required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',s.id,'support_reference',s.support_reference,
    'business_id',s.business_id,'business_name',coalesce(s.business_name,b.name),
    'business_email',b.email,'business_phone',b.phone,
    'business_address',nullif(concat_ws(', ',b.address,b.city,b.state),''),
    'business_industry',b.industry,'business_size',b.company_size,
    'customer_name',s.submitter_name,'customer_email',s.submitter_email,
    'plan_code',s.plan_code,'subject',s.subject,'status',s.status,
    'deleted_at',s.deleted_at,'updated_at',s.updated_at
  ) order by s.deleted_at desc),'[]'::jsonb)
  into v_items
  from private.enterprise_service_requests s
  left join public.businesses b on b.id=s.business_id
  where s.deleted_at is not null;
  return v_items;
end;
$function$;
revoke all on function public.get_support_trash() from public,anon;
grant execute on function public.get_support_trash() to authenticated;