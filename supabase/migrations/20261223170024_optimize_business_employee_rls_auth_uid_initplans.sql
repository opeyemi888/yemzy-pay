alter policy business_members_select_authorized on public.business_members
using (
  is_business_owner(business_id)
  or private.user_has_business_permission(business_id,(select auth.uid()),'team.view'::text,null::uuid,null::uuid)
  or private.user_has_business_permission(business_id,(select auth.uid()),'team.manage'::text,null::uuid,null::uuid)
  or private.user_has_business_permission(business_id,(select auth.uid()),'roles.manage'::text,null::uuid,null::uuid)
);

alter policy businesses_select_authorized on public.businesses
using (
  is_business_owner(id)
  or private.user_has_business_permission(id,(select auth.uid()),'business.view'::text,null::uuid,null::uuid)
);

alter policy employees_select_authorized on public.employees
using (
  is_business_owner(business_id)
  or (
    private.user_has_business_permission(business_id,(select auth.uid()),'employees.view'::text,primary_branch_id,department_id)
    and private.user_has_business_permission(business_id,(select auth.uid()),'salary.view'::text,primary_branch_id,department_id)
  )
);
