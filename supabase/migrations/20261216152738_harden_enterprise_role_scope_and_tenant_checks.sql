-- Harden Business/Enterprise role evaluation and tenant authorization.
-- Development only. No existing business, employee or payroll rows are modified.

create or replace function private.user_has_business_permission(
 p_business_id uuid,p_user_id uuid,p_permission_key text,p_branch_id uuid default null,p_department_id uuid default null
)
returns boolean language sql stable security definer set search_path=''
as $$
 select
  exists(select 1 from public.business_members bm where bm.business_id=p_business_id and bm.user_id=p_user_id and bm.role='owner')
  or exists(
   select 1 from public.business_member_role_assignments a
   join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
   join public.access_role_permissions rp on rp.role_id=r.id and rp.permission_key=p_permission_key
   where a.business_id=p_business_id and a.user_id=p_user_id
    and ((r.scope='business' and a.branch_id is null and a.department_id is null)
      or (r.scope='branch' and p_branch_id is not null and a.branch_id=p_branch_id and a.department_id is null)
      or (r.scope='department' and p_department_id is not null and a.department_id=p_department_id))
  );
$$;
revoke all on function private.user_has_business_permission(uuid,uuid,text,uuid,uuid) from public,anon,authenticated,service_role;

create or replace function public.create_business_branch(
 p_business_id uuid,p_name text,p_branch_code text default null,p_email text default null,
 p_phone text default null,p_address text default null,p_city text default null,p_state text default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_id uuid; v_count bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'branches.manage',null,null) then raise exception 'Branch management permission required' using errcode='42501'; end if;
 if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then raise exception 'Branch name is required' using errcode='22023'; end if;
 select count(*)+1 into v_count from public.branches where business_id=p_business_id and archived_at is null;
 perform private.assert_business_entitlement(p_business_id,'business.branches',v_count);
 insert into public.branches(business_id,name,branch_code,email,phone,address,city,state,created_by)
 values(p_business_id,btrim(p_name),nullif(btrim(p_branch_code),''),nullif(btrim(p_email),''),nullif(btrim(p_phone),''),nullif(btrim(p_address),''),nullif(btrim(p_city),''),nullif(btrim(p_state),''),v_user)
 returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'branch.created','branch',v_id,jsonb_build_object('name',btrim(p_name)));
 return v_id;
end; $$;

create or replace function public.create_business_department(
 p_business_id uuid,p_name text,p_branch_id uuid default null,p_description text default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'departments.manage',p_branch_id,null) then raise exception 'Department management permission required' using errcode='42501'; end if;
 if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then raise exception 'Department name is required' using errcode='22023'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then raise exception 'Branch does not belong to this business or is inactive' using errcode='22023'; end if;
 perform private.assert_business_entitlement(p_business_id,'business.departments',1);
 insert into public.departments(business_id,branch_id,name,description,created_by)
 values(p_business_id,p_branch_id,btrim(p_name),nullif(btrim(p_description),''),v_user) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id)
 values(p_business_id,v_user,'department.created','department',v_id);
 return v_id;
end; $$;

create or replace function public.create_business_role(
 p_business_id uuid,p_name text,p_scope text,p_description text,p_permission_keys text[]
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_id uuid; v_key text; v_is_owner boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_is_owner:=public.is_business_owner(p_business_id);
 if not v_is_owner and not private.user_has_business_permission(p_business_id,v_user,'roles.manage',null,null) then raise exception 'Role management permission required' using errcode='42501'; end if;
 if p_name is null or char_length(btrim(p_name)) not between 2 and 80 then raise exception 'Role name is required' using errcode='22023'; end if;
 if p_scope not in ('business','branch','department') then raise exception 'Invalid business role scope' using errcode='22023'; end if;
 if coalesce(cardinality(p_permission_keys),0)=0 or array_position(p_permission_keys,null) is not null then raise exception 'Select at least one valid permission' using errcode='22023'; end if;
 perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1);
 foreach v_key in array p_permission_keys loop
  if not exists(select 1 from public.access_permissions where permission_key=v_key and category<>'organisation') then raise exception 'Unknown business permission: %',v_key using errcode='22023'; end if;
  if not v_is_owner and not private.user_has_business_permission(p_business_id,v_user,v_key,null,null) then raise exception 'You cannot delegate a permission you do not hold: %',v_key using errcode='42501'; end if;
 end loop;
 insert into public.access_roles(business_id,name,scope,description,created_by)
 values(p_business_id,btrim(p_name),p_scope,nullif(btrim(p_description),''),v_user) returning id into v_id;
 insert into public.access_role_permissions(role_id,permission_key) select v_id,k from (select distinct unnest(p_permission_keys) k) x;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'role.created','role',v_id,jsonb_build_object('name',p_name,'scope',p_scope,'permissions',p_permission_keys));
 return v_id;
end; $$;

create or replace function public.assign_business_role(
 p_business_id uuid,p_user_id uuid,p_role_id uuid,p_branch_id uuid default null,p_department_id uuid default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_role_scope text; v_id uuid; v_is_owner boolean; v_key text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_is_owner:=public.is_business_owner(p_business_id);
 if not v_is_owner and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',null,null) then raise exception 'Role management permission required' using errcode='42501'; end if;
 if not exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id) then raise exception 'Target user is not a member of this business' using errcode='22023'; end if;
 if exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id and role='owner') then raise exception 'Business ownership cannot be replaced by a custom role' using errcode='42501'; end if;
 select scope into v_role_scope from public.access_roles where id=p_role_id and business_id=p_business_id and is_system_template=false;
 if v_role_scope is null then raise exception 'Role does not belong to this business' using errcode='22023'; end if;
 if v_role_scope='business' and (p_branch_id is not null or p_department_id is not null) then raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023'; end if;
 if v_role_scope='branch' and (p_branch_id is null or p_department_id is not null) then raise exception 'A branch role requires exactly one branch scope' using errcode='22023'; end if;
 if v_role_scope='department' and p_department_id is null then raise exception 'A department role requires a department scope' using errcode='22023'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id) then raise exception 'Invalid branch scope' using errcode='22023'; end if;
 if p_department_id is not null and not exists(select 1 from public.departments where id=p_department_id and business_id=p_business_id) then raise exception 'Invalid department scope' using errcode='22023'; end if;
 if not v_is_owner then
  for v_key in select permission_key from public.access_role_permissions where role_id=p_role_id loop
   if not private.user_has_business_permission(p_business_id,v_actor,v_key,p_branch_id,p_department_id) then raise exception 'You cannot assign a role containing a permission you do not hold: %',v_key using errcode='42501'; end if;
  end loop;
 end if;
 insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
 values(p_business_id,p_user_id,p_role_id,p_branch_id,p_department_id,v_actor) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'role.assigned','business_member_role',v_id,jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id));
 return v_id;
end; $$;

create or replace function public.set_employee_department(p_business_id uuid,p_employee_id uuid,p_department_id uuid default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_branch_id uuid; v_department_id uuid; v_department_name text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select primary_branch_id,department_id into v_branch_id,v_department_id from public.employees where id=p_employee_id and business_id=p_business_id;
 if not found then raise exception 'Employee not found' using errcode='22023'; end if;
 if p_department_id is not null then
  select name,branch_id into v_department_name,v_branch_id from public.departments where id=p_department_id and business_id=p_business_id and status='active';
  if v_department_name is null then raise exception 'Department not found in this business' using errcode='22023'; end if;
 end if;
 if not private.user_has_business_permission(p_business_id,v_user,'employees.manage',v_branch_id,coalesce(p_department_id,v_department_id)) then raise exception 'Employee management permission required for this department' using errcode='42501'; end if;
 update public.employees set department_id=p_department_id,department=v_department_name,updated_at=now() where id=p_employee_id and business_id=p_business_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'employee.department_changed','employee',p_employee_id,jsonb_build_object('department_id',p_department_id,'department_name',v_department_name));
end; $$;

create or replace function public.can_manage_business_documents(p_business_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$ select auth.uid() is not null and private.user_has_business_permission(p_business_id,auth.uid(),'documents.manage',null,null); $$;

create or replace function public.can_view_business_documents(p_business_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select auth.uid() is not null and (
  private.user_has_business_permission(p_business_id,auth.uid(),'documents.view',null,null)
  or private.user_has_business_permission(p_business_id,auth.uid(),'documents.manage',null,null)
 );
$$;

create or replace function public.get_business_documents(p_business_id uuid,p_employee_id uuid default null)
returns table(id uuid,employee_id uuid,branch_id uuid,document_scope text,document_type text,file_name text,mime_type text,file_size_bytes bigint,expires_on date,status text,uploaded_by uuid,created_at timestamptz,storage_path text)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.can_view_business_documents(p_business_id) then raise exception 'Document viewing permission required' using errcode='42501'; end if;
 return query select d.id,d.employee_id,d.branch_id,d.document_scope,d.document_type,d.file_name,d.mime_type,d.file_size_bytes,d.expires_on,d.status,d.uploaded_by,d.created_at,d.storage_path
 from public.business_documents d where d.business_id=p_business_id and d.status='active' and (p_employee_id is null or d.employee_id=p_employee_id) order by d.created_at desc;
end; $$;

create or replace function public.register_business_document(
 p_business_id uuid,p_document_scope text,p_employee_id uuid,p_branch_id uuid,p_document_type text,p_file_name text,p_storage_path text,p_mime_type text,p_file_size_bytes bigint,p_checksum_sha256 text default null,p_expires_on date default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_id uuid; v_used_mb bigint; v_requested_mb bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.can_manage_business_documents(p_business_id) then raise exception 'Document management permission required' using errcode='42501'; end if;
 if p_document_scope not in ('business','employee') then raise exception 'Invalid document scope' using errcode='22023'; end if;
 if p_document_scope='employee' then
  if p_employee_id is null or not exists(select 1 from public.employees where id=p_employee_id and business_id=p_business_id) then raise exception 'Employee document must reference an employee in this business' using errcode='22023'; end if;
  perform private.assert_business_entitlement(p_business_id,'documents.employee_records',1);
 elsif p_employee_id is not null then raise exception 'Business documents cannot reference an employee' using errcode='22023';
 else perform private.assert_business_entitlement(p_business_id,'documents.business_records',1);
 end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id) then raise exception 'Branch does not belong to this business' using errcode='22023'; end if;
 if p_storage_path is null or p_storage_path not like p_business_id::text||'/%' then raise exception 'Storage path must be inside this business folder' using errcode='22023'; end if;
 if p_file_size_bytes is null or p_file_size_bytes<=0 or p_file_name is null or char_length(btrim(p_file_name)) not between 1 and 255 then raise exception 'Invalid file metadata' using errcode='22023'; end if;
 if p_mime_type is null or char_length(btrim(p_mime_type))>120 then raise exception 'Invalid MIME type' using errcode='22023'; end if;
 if not exists(select 1 from storage.objects where bucket_id='yemzy-business-documents' and name=p_storage_path) then raise exception 'Uploaded document object was not found' using errcode='22023'; end if;
 select coalesce(ceil(sum(file_size_bytes)::numeric/1048576),0)::bigint into v_used_mb from public.business_documents where business_id=p_business_id and status='active';
 v_requested_mb:=v_used_mb+ceil(p_file_size_bytes::numeric/1048576)::bigint;
 perform private.assert_business_entitlement(p_business_id,'documents.storage_limit',v_requested_mb);
 insert into public.business_documents(business_id,employee_id,branch_id,document_scope,document_type,file_name,storage_path,mime_type,file_size_bytes,checksum_sha256,expires_on,uploaded_by)
 values(p_business_id,p_employee_id,p_branch_id,p_document_scope,btrim(p_document_type),btrim(p_file_name),p_storage_path,btrim(p_mime_type),p_file_size_bytes,p_checksum_sha256,p_expires_on,v_user) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'document.uploaded','business_document',v_id,jsonb_build_object('scope',p_document_scope,'document_type',p_document_type,'file_name',p_file_name,'employee_id',p_employee_id,'branch_id',p_branch_id,'size_bytes',p_file_size_bytes));
 return v_id;
end; $$;

do $$
declare v_sig regprocedure; v_def text; v_new text;
begin
 foreach v_sig in array array[
  'public.assign_employee_to_branch(uuid,uuid,uuid,date,date,numeric,boolean,text)'::regprocedure,
  'public.assign_organisation_role(uuid,uuid,uuid)'::regprocedure,
  'public.create_organisation_role(uuid,text,text,text[])'::regprocedure
 ] loop
  v_def:=pg_get_functiondef(v_sig);
  v_new:=replace(v_def,'if v_role not in (''owner'',''admin'') then','if coalesce(v_role,'''') not in (''owner'',''admin'') then');
  v_new:=replace(v_new,'if v_actor_role not in (''owner'',''admin'') then','if coalesce(v_actor_role,'''') not in (''owner'',''admin'') then');
  v_new:=replace(v_new,'if v_member_role not in (''owner'',''admin'') then','if coalesce(v_member_role,'''') not in (''owner'',''admin'') then');
  if v_new=v_def then raise exception 'Expected NULL-sensitive authorization check not found in %',v_sig; end if;
  execute v_new;
 end loop;
end $$;

create or replace function public.get_organisation_workspace(p_organisation_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_result jsonb; v_allowed boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select exists(select 1 from public.organisation_members m where m.organisation_id=p_organisation_id and m.user_id=v_user and m.role in ('owner','admin'))
  or exists(select 1 from public.organisation_member_role_assignments a join public.access_role_permissions rp on rp.role_id=a.role_id and rp.permission_key='organisation.businesses.view'
    where a.organisation_id=p_organisation_id and a.user_id=v_user)
 into v_allowed;
 if not v_allowed then raise exception 'Organisation business-view permission required' using errcode='42501'; end if;
 select jsonb_build_object(
  'organisation',(select jsonb_build_object('id',o.id,'name',o.name,'created_at',o.created_at) from public.organisations o where o.id=p_organisation_id),
  'businesses',coalesce((select jsonb_agg(jsonb_build_object('business_id',b.id,'business_name',b.name,'city',b.city,'state',b.state,'verification_status',b.verification_status,
   'branch_count',(select count(*) from public.branches br where br.business_id=b.id and br.archived_at is null),
   'active_employee_count',(select count(*) from public.employees e where e.business_id=b.id and e.archived_at is null and e.status='active')) order by b.name)
   from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null),'[]'::jsonb)
 ) into v_result;
 return v_result;
end; $$;

revoke all on function public.can_view_business_documents(uuid) from public,anon;
grant execute on function public.can_view_business_documents(uuid) to authenticated;
revoke all on function public.get_business_documents(uuid,uuid) from public,anon;
grant execute on function public.get_business_documents(uuid,uuid) to authenticated;
