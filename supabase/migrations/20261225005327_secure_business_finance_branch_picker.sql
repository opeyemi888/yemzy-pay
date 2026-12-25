-- Owner-only branch selector for Business Finances, protected by the branch entitlement.
CREATE OR REPLACE FUNCTION public.get_business_finance_branches(p_business_id uuid)
 RETURNS TABLE(branch_id uuid, branch_name text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  perform private.assert_business_finances_access(p_business_id);
  perform private.assert_business_entitlement(p_business_id,'business.branches',1);
  return query
    select br.id,br.name from public.branches br
    where br.business_id=p_business_id and br.status='active' and br.archived_at is null
    order by br.name;
end;
$function$
;
revoke all on function public.get_business_finance_branches(uuid) from public,anon;
grant execute on function public.get_business_finance_branches(uuid) to authenticated;
