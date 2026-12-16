-- Legacy manager membership must not silently grant business-wide Operations Manager permissions.
-- Custom permissions are now assigned explicitly; only legacy admin memberships receive the protected Business Admin template.

create or replace function private.assign_legacy_business_role_template()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_role_name text; v_role_id uuid;
begin
 if new.role='admin' then
  v_role_name:='Business Admin';
 else
  return new;
 end if;
 select id into v_role_id from public.access_roles where business_id=new.business_id and name=v_role_name and is_protected;
 if v_role_id is not null then
  insert into public.business_member_role_assignments(business_id,user_id,role_id,assigned_by)
  values(new.business_id,new.user_id,v_role_id,new.added_by) on conflict do nothing;
 end if;
 return new;
end; $$;
