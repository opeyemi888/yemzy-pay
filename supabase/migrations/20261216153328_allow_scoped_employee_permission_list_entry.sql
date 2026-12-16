-- Permit scoped employee roles to enter list RPCs while retaining row-by-row scope filtering.

create or replace function private.user_has_any_business_permission(p_business_id uuid,p_user_id uuid,p_permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(select 1 from public.business_members bm where bm.business_id=p_business_id and bm.user_id=p_user_id and bm.role='owner')
 or exists(select 1 from public.business_member_role_assignments a
  join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
  join public.access_role_permissions rp on rp.role_id=r.id and rp.permission_key=p_permission_key
  where a.business_id=p_business_id and a.user_id=p_user_id);
$$;
revoke all on function private.user_has_any_business_permission(uuid,uuid,text) from public,anon,authenticated,service_role;

do $$
declare v_sig regprocedure; v_def text; v_new text; v_old text;
begin
 foreach v_sig in array array[
  'public.list_employees_safe(uuid,boolean)'::regprocedure,
  'public.list_employees(uuid)'::regprocedure,
  'public.list_archived_employees(uuid)'::regprocedure
 ] loop
  v_def:=pg_get_functiondef(v_sig);
  v_old:='not private.user_has_business_permission(p_business_id,auth.uid(),''employees.view'',null,null)';
  if position(v_old in v_def)=0 then raise exception 'Employee list entry guard not found in %',v_sig; end if;
  v_new:=replace(v_def,v_old,'not private.user_has_any_business_permission(p_business_id,auth.uid(),''employees.view'')');
  execute v_new;
 end loop;
end $$;
