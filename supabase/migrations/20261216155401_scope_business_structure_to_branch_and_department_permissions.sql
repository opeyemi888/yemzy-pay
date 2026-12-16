create or replace function public.get_business_structure(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
 v_user uuid:=auth.uid();
 v_result jsonb;
begin
 if v_user is null then
  raise exception 'Authentication required' using errcode='28000';
 end if;
 if not public.is_business_member(p_business_id) then
  raise exception 'Business membership required' using errcode='42501';
 end if;
 select jsonb_build_object(
  'business',(select to_jsonb(b)-'created_by' from public.businesses b where b.id=p_business_id),
  'organisation',(select jsonb_build_object('id',o.id,'name',o.name) from public.organisations o join public.businesses b on b.organisation_id=o.id where b.id=p_business_id),
  'branches',coalesce((select jsonb_agg(to_jsonb(br) order by br.name) from public.branches br where br.business_id=p_business_id and br.archived_at is null and private.user_has_business_permission(p_business_id,v_user,'branches.view',br.id,null)),'[]'::jsonb),
  'departments',coalesce((select jsonb_agg(to_jsonb(d) order by d.name) from public.departments d where d.business_id=p_business_id and private.user_has_business_permission(p_business_id,v_user,'departments.view',d.branch_id,d.id)),'[]'::jsonb),
  'member_role',(select bm.role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user)
 ) into v_result;
 return v_result;
end;
$function$;