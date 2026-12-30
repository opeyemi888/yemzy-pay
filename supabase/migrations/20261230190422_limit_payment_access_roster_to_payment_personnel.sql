create or replace function public.get_business_payment_access(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 if not (public.is_business_owner(p_business_id) or private.user_has_business_permission(p_business_id,v_user,'payments.manage_access',null,null)) then
  raise exception 'Only the owner or a delegated payment-access manager can view personnel PIN status' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('user_id',bm.user_id,'display_name',coalesce(nullif(btrim(bm.display_name),''),nullif(btrim(pr.full_name),''),'Team member'),
  'role',bm.role,'payment_authorisation_allowed',(private.user_has_business_permission(p_business_id,bm.user_id,'payments.authorise',null,null) or private.user_has_business_permission(p_business_id,bm.user_id,'payroll.record_payment',null,null)),
  'pin_active',(pin.user_id is not null and pin.revoked_at is null and not pin.owner_reenable_required),
  'pin_suspended',coalesce(pin.owner_reenable_required,false),'pin_activated_at',pin.activated_at) order by bm.created_at)
  from public.business_members bm left join public.profiles pr on pr.id=bm.user_id
  left join private.business_member_payment_pins pin on pin.business_id=bm.business_id and pin.user_id=bm.user_id
  where bm.business_id=p_business_id and bm.role<>'owner'
   and (private.user_has_business_permission(p_business_id,bm.user_id,'payments.authorise',null,null)
    or private.user_has_business_permission(p_business_id,bm.user_id,'payroll.record_payment',null,null)
    or (pin.user_id is not null and pin.revoked_at is null))
 ),'[]'::jsonb);
end; $$;