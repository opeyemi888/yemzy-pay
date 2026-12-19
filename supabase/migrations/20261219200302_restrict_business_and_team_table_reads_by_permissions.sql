-- Stop broad direct table reads by all business members.
-- Members need the relevant business/team permission; owner access remains intact.
drop policy if exists businesses_select_member on public.businesses;
drop policy if exists businesses_select_authorized on public.businesses;
create policy businesses_select_authorized
on public.businesses
for select
to authenticated
using (
  public.is_business_owner(id)
  or private.user_has_business_permission(id,auth.uid(),'business.view',null,null)
);

drop policy if exists business_members_select_member on public.business_members;
drop policy if exists business_members_select_authorized on public.business_members;
create policy business_members_select_authorized
on public.business_members
for select
to authenticated
using (
  public.is_business_owner(business_id)
  or private.user_has_business_permission(business_id,auth.uid(),'team.view',null,null)
  or private.user_has_business_permission(business_id,auth.uid(),'team.manage',null,null)
  or private.user_has_business_permission(business_id,auth.uid(),'roles.manage',null,null)
);
