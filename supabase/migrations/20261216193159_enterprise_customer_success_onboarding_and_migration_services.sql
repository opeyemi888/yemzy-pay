create table if not exists private.enterprise_account_assignments(
 business_id uuid primary key references public.businesses(id) on delete restrict,
 account_manager_user_id uuid references auth.users(id) on delete set null,
 support_tier text not null default 'enterprise' check(support_tier in ('enterprise','priority')),
 status text not null default 'active' check(status in ('active','inactive')),
 assigned_by uuid references auth.users(id) on delete set null,assigned_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table if not exists private.enterprise_onboarding_projects(
 business_id uuid primary key references public.businesses(id) on delete restrict,
 status text not null default 'not_started' check(status in ('not_started','in_progress','blocked','completed')),
 kickoff_at timestamptz,target_date date,completed_at timestamptz,
 checklist jsonb not null default '{}'::jsonb check(jsonb_typeof(checklist)='object'),notes text,
 updated_by uuid references auth.users(id) on delete set null,created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table if not exists private.enterprise_training_sessions(
 id uuid primary key default gen_random_uuid(),business_id uuid not null references public.businesses(id) on delete restrict,
 topic text not null check(char_length(btrim(topic)) between 2 and 150),scheduled_at timestamptz not null,
 duration_minutes integer not null check(duration_minutes between 15 and 480),
 trainer_user_id uuid references auth.users(id) on delete set null,status text not null default 'scheduled' check(status in ('scheduled','completed','cancelled')),
 attendees jsonb not null default '[]'::jsonb check(jsonb_typeof(attendees)='array'),notes text,
 created_by uuid references auth.users(id) on delete set null,created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table if not exists private.enterprise_migration_projects(
 id uuid primary key default gen_random_uuid(),business_id uuid not null references public.businesses(id) on delete restrict,
 source_system text not null check(char_length(btrim(source_system)) between 2 and 120),
 scope_summary text not null check(char_length(btrim(scope_summary)) between 5 and 2000),
 status text not null default 'requested' check(status in ('requested','planning','in_progress','validation','completed','blocked','cancelled')),
 source_record_count integer not null default 0 check(source_record_count>=0),imported_record_count integer not null default 0 check(imported_record_count>=0),
 rejected_record_count integer not null default 0 check(rejected_record_count>=0),
 validation_summary jsonb not null default '{}'::jsonb check(jsonb_typeof(validation_summary)='object'),
 requested_by uuid references auth.users(id) on delete set null,completed_at timestamptz,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 constraint enterprise_migration_counts_check check(imported_record_count+rejected_record_count<=source_record_count or source_record_count=0)
);
create table if not exists private.enterprise_service_requests(
 id uuid primary key default gen_random_uuid(),business_id uuid not null references public.businesses(id) on delete restrict,
 created_by uuid not null references auth.users(id) on delete restrict,
 category text not null check(category in ('account_management','onboarding','training','data_migration','technical_support','billing','other')),
 subject text not null check(char_length(btrim(subject)) between 4 and 150),
 description text not null check(char_length(btrim(description)) between 10 and 5000),
 priority text not null default 'normal' check(priority in ('low','normal','high','urgent')),
 status text not null default 'open' check(status in ('open','in_progress','waiting_customer','resolved','closed')),
 assigned_to uuid references auth.users(id) on delete set null,resolution_summary text,created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create index if not exists enterprise_training_business_schedule_idx on private.enterprise_training_sessions(business_id,scheduled_at,status);
create index if not exists enterprise_migration_business_status_idx on private.enterprise_migration_projects(business_id,status,created_at desc);
create index if not exists enterprise_service_requests_business_status_idx on private.enterprise_service_requests(business_id,status,created_at desc);
alter table private.enterprise_account_assignments enable row level security;
alter table private.enterprise_onboarding_projects enable row level security;
alter table private.enterprise_training_sessions enable row level security;
alter table private.enterprise_migration_projects enable row level security;
alter table private.enterprise_service_requests enable row level security;
revoke all on private.enterprise_account_assignments from public,anon,authenticated;
revoke all on private.enterprise_onboarding_projects from public,anon,authenticated;
revoke all on private.enterprise_training_sessions from public,anon,authenticated;
revoke all on private.enterprise_migration_projects from public,anon,authenticated;
revoke all on private.enterprise_service_requests from public,anon,authenticated;

create or replace function public.get_enterprise_service_workspace(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'enterprise.dedicated_support',null);
 select jsonb_build_object(
  'account_manager',(select jsonb_build_object('user_id',a.account_manager_user_id,'full_name',p.full_name,'support_tier',a.support_tier,'status',a.status,'assigned_at',a.assigned_at)
   from private.enterprise_account_assignments a left join public.profiles p on p.id=a.account_manager_user_id where a.business_id=p_business_id),
  'onboarding',(select to_jsonb(o) from private.enterprise_onboarding_projects o where o.business_id=p_business_id),
  'training_sessions',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'topic',t.topic,'scheduled_at',t.scheduled_at,'duration_minutes',t.duration_minutes,'status',t.status,'attendees',t.attendees,'notes',t.notes) order by t.scheduled_at desc)
   from private.enterprise_training_sessions t where t.business_id=p_business_id),'[]'::jsonb),
  'migration_projects',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'source_system',m.source_system,'scope_summary',m.scope_summary,'status',m.status,'source_record_count',m.source_record_count,
   'imported_record_count',m.imported_record_count,'rejected_record_count',m.rejected_record_count,'validation_summary',m.validation_summary,'created_at',m.created_at,'completed_at',m.completed_at) order by m.created_at desc)
   from private.enterprise_migration_projects m where m.business_id=p_business_id),'[]'::jsonb),
  'service_requests',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'category',s.category,'subject',s.subject,'description',s.description,'priority',s.priority,'status',s.status,'resolution_summary',s.resolution_summary,'created_at',s.created_at,'updated_at',s.updated_at) order by s.created_at desc)
   from private.enterprise_service_requests s where s.business_id=p_business_id and s.created_by=v_actor),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;

create or replace function public.create_enterprise_service_request(p_business_id uuid,p_category text,p_subject text,p_description text,p_priority text default 'normal')
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'enterprise.dedicated_support',null);
 if p_category not in ('account_management','onboarding','training','data_migration','technical_support','billing','other') then raise exception 'Unsupported service request category' using errcode='22023'; end if;
 if p_subject is null or char_length(btrim(p_subject)) not between 4 and 150 then raise exception 'Subject must contain 4 to 150 characters' using errcode='22023'; end if;
 if p_description is null or char_length(btrim(p_description)) not between 10 and 5000 then raise exception 'Description must contain 10 to 5000 characters' using errcode='22023'; end if;
 if p_priority not in ('low','normal','high','urgent') then raise exception 'Unsupported service request priority' using errcode='22023'; end if;
 insert into private.enterprise_service_requests(business_id,created_by,category,subject,description,priority) values(p_business_id,v_actor,p_category,btrim(p_subject),btrim(p_description),p_priority) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'enterprise.service_request_created','enterprise_service_request',v_id,jsonb_build_object('category',p_category,'subject',btrim(p_subject),'priority',p_priority));
 return v_id;
end;
$function$;

create or replace function public.service_role_assign_enterprise_account_manager(p_business_id uuid,p_manager_user_id uuid,p_support_tier text)
returns boolean language plpgsql security definer set search_path=''
as $function$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_support_tier not in ('enterprise','priority') then raise exception 'Unsupported support tier' using errcode='22023'; end if;
 if p_manager_user_id is not null and not exists(select 1 from auth.users u where u.id=p_manager_user_id) then raise exception 'Account manager user not found' using errcode='P0002'; end if;
 insert into private.enterprise_account_assignments(business_id,account_manager_user_id,support_tier,assigned_by) values(p_business_id,p_manager_user_id,p_support_tier,auth.uid())
 on conflict(business_id) do update set account_manager_user_id=excluded.account_manager_user_id,support_tier=excluded.support_tier,status='active',assigned_by=excluded.assigned_by,updated_at=now();
 return true;
end;
$function$;

create or replace function public.service_role_upsert_enterprise_onboarding(p_business_id uuid,p_status text,p_kickoff_at timestamptz,p_target_date date,p_completed_at timestamptz,p_checklist jsonb,p_notes text)
returns boolean language plpgsql security definer set search_path=''
as $function$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_status not in ('not_started','in_progress','blocked','completed') then raise exception 'Unsupported onboarding status' using errcode='22023'; end if;
 if p_checklist is null or jsonb_typeof(p_checklist)<>'object' then raise exception 'Onboarding checklist must be a JSON object' using errcode='22023'; end if;
 insert into private.enterprise_onboarding_projects(business_id,status,kickoff_at,target_date,completed_at,checklist,notes,updated_by)
 values(p_business_id,p_status,p_kickoff_at,p_target_date,p_completed_at,p_checklist,p_notes,auth.uid())
 on conflict(business_id) do update set status=excluded.status,kickoff_at=excluded.kickoff_at,target_date=excluded.target_date,completed_at=excluded.completed_at,checklist=excluded.checklist,notes=excluded.notes,updated_by=excluded.updated_by,updated_at=now();
 return true;
end;
$function$;

create or replace function public.service_role_create_enterprise_training_session(p_business_id uuid,p_topic text,p_scheduled_at timestamptz,p_duration_minutes integer,p_trainer_user_id uuid,p_attendees jsonb,p_notes text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_topic is null or char_length(btrim(p_topic)) not between 2 and 150 then raise exception 'Training topic must contain 2 to 150 characters' using errcode='22023'; end if;
 if p_scheduled_at is null or p_scheduled_at<now()-interval '1 day' then raise exception 'Training date is invalid' using errcode='22023'; end if;
 if p_duration_minutes not between 15 and 480 then raise exception 'Training duration must be 15 to 480 minutes' using errcode='22023'; end if;
 if p_attendees is null or jsonb_typeof(p_attendees)<>'array' then raise exception 'Training attendees must be a JSON array' using errcode='22023'; end if;
 insert into private.enterprise_training_sessions(business_id,topic,scheduled_at,duration_minutes,trainer_user_id,attendees,notes,created_by)
 values(p_business_id,btrim(p_topic),p_scheduled_at,p_duration_minutes,p_trainer_user_id,p_attendees,p_notes,auth.uid()) returning id into v_id;
 return v_id;
end;
$function$;

create or replace function public.service_role_create_enterprise_migration_project(p_business_id uuid,p_source_system text,p_scope_summary text,p_requested_by uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_source_system is null or char_length(btrim(p_source_system)) not between 2 and 120 then raise exception 'Source system name must contain 2 to 120 characters' using errcode='22023'; end if;
 if p_scope_summary is null or char_length(btrim(p_scope_summary)) not between 5 and 2000 then raise exception 'Migration scope must contain 5 to 2000 characters' using errcode='22023'; end if;
 insert into private.enterprise_migration_projects(business_id,source_system,scope_summary,requested_by) values(p_business_id,btrim(p_source_system),btrim(p_scope_summary),p_requested_by) returning id into v_id;
 return v_id;
end;
$function$;

create or replace function public.service_role_update_enterprise_migration_project(p_project_id uuid,p_status text,p_source_record_count integer,p_imported_record_count integer,p_rejected_record_count integer,p_validation_summary jsonb)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_rows integer;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_status not in ('requested','planning','in_progress','validation','completed','blocked','cancelled') then raise exception 'Unsupported migration status' using errcode='22023'; end if;
 if p_source_record_count<0 or p_imported_record_count<0 or p_rejected_record_count<0 or p_imported_record_count+p_rejected_record_count>p_source_record_count then raise exception 'Migration counts are invalid' using errcode='22023'; end if;
 if p_validation_summary is null or jsonb_typeof(p_validation_summary)<>'object' then raise exception 'Validation summary must be a JSON object' using errcode='22023'; end if;
 update private.enterprise_migration_projects set status=p_status,source_record_count=p_source_record_count,imported_record_count=p_imported_record_count,rejected_record_count=p_rejected_record_count,
  validation_summary=p_validation_summary,completed_at=case when p_status='completed' then coalesce(completed_at,now()) else null end,updated_at=now() where id=p_project_id;
 get diagnostics v_rows=row_count; return v_rows=1;
end;
$function$;

create or replace function public.service_role_update_enterprise_service_request(p_request_id uuid,p_status text,p_assigned_to uuid,p_resolution_summary text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_rows integer;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_status not in ('open','in_progress','waiting_customer','resolved','closed') then raise exception 'Unsupported service request status' using errcode='22023'; end if;
 update private.enterprise_service_requests set status=p_status,assigned_to=p_assigned_to,resolution_summary=p_resolution_summary,updated_at=now() where id=p_request_id;
 get diagnostics v_rows=row_count; return v_rows=1;
end;
$function$;

revoke all on function public.get_enterprise_service_workspace(uuid) from public,anon;
revoke all on function public.create_enterprise_service_request(uuid,text,text,text,text) from public,anon;
revoke all on function public.service_role_assign_enterprise_account_manager(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.service_role_upsert_enterprise_onboarding(uuid,text,timestamptz,date,timestamptz,jsonb,text) from public,anon,authenticated;
revoke all on function public.service_role_create_enterprise_training_session(uuid,text,timestamptz,integer,uuid,jsonb,text) from public,anon,authenticated;
revoke all on function public.service_role_create_enterprise_migration_project(uuid,text,text,uuid) from public,anon,authenticated;
revoke all on function public.service_role_update_enterprise_migration_project(uuid,text,integer,integer,integer,jsonb) from public,anon,authenticated;
revoke all on function public.service_role_update_enterprise_service_request(uuid,text,uuid,text) from public,anon,authenticated;
grant execute on function public.get_enterprise_service_workspace(uuid) to authenticated;
grant execute on function public.create_enterprise_service_request(uuid,text,text,text,text) to authenticated;
grant execute on function public.service_role_assign_enterprise_account_manager(uuid,uuid,text) to service_role;
grant execute on function public.service_role_upsert_enterprise_onboarding(uuid,text,timestamptz,date,timestamptz,jsonb,text) to service_role;
grant execute on function public.service_role_create_enterprise_training_session(uuid,text,timestamptz,integer,uuid,jsonb,text) to service_role;
grant execute on function public.service_role_create_enterprise_migration_project(uuid,text,text,uuid) to service_role;
grant execute on function public.service_role_update_enterprise_migration_project(uuid,text,integer,integer,integer,jsonb) to service_role;
grant execute on function public.service_role_update_enterprise_service_request(uuid,text,uuid,text) to service_role;
