-- Correct deterministic selection of the organisation's first legal business for plan checks.

create or replace function public.create_business_with_owner_in_organisation(
 p_organisation_id uuid,p_name text,p_email text,p_phone text,p_address text,p_city text,p_state text,p_industry text,p_company_size text
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_business uuid; v_existing_business uuid; v_existing_count bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not exists(select 1 from public.organisation_members om where om.organisation_id=p_organisation_id and om.user_id=v_user and om.role in ('owner','admin')) then raise exception 'Organisation owner or admin access required' using errcode='42501'; end if;
 select count(*) into v_existing_count from public.businesses where organisation_id=p_organisation_id and archived_at is null;
 if v_existing_count>0 then
  select id into v_existing_business from public.businesses where organisation_id=p_organisation_id and archived_at is null order by created_at,id limit 1;
  perform private.assert_business_entitlement(v_existing_business,'organisation.multiple_businesses',v_existing_count+1);
 end if;
 v_business:=public.create_business_with_owner(p_name,p_email,p_phone,p_address,p_city,p_state,p_industry,p_company_size);
 update public.businesses set organisation_id=p_organisation_id,updated_at=now() where id=v_business;
 insert into private.business_platform_audit_log(organisation_id,business_id,actor_user_id,action,entity_type,entity_id)
 values(p_organisation_id,v_business,v_user,'business.added_to_organisation','business',v_business);
 return v_business;
end; $$;
