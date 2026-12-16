create or replace function public.upsert_institutional_period(p_business_id uuid,p_period_name text,p_period_type text,p_starts_on date,p_ends_on date,p_period_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_before jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.institutional_management',null);
 if p_period_name is null or char_length(btrim(p_period_name)) not between 2 and 100 then raise exception 'Period name must contain 2 to 100 characters' using errcode='22023'; end if;
 if p_period_type not in ('academic_year','term','semester','quarter','session','other') then raise exception 'Unsupported institutional period type' using errcode='22023'; end if;
 if p_starts_on is null or p_ends_on is null or p_ends_on<p_starts_on then raise exception 'Invalid institutional period dates' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'institutional.manage',null,null) then raise exception 'Business-wide institutional management permission required' using errcode='42501'; end if;
 if p_period_id is null then
  insert into private.institutional_periods(business_id,period_name,period_type,starts_on,ends_on,created_by) values(p_business_id,btrim(p_period_name),p_period_type,p_starts_on,p_ends_on,v_actor) returning id into v_id;
 else
  select jsonb_build_object('period_name',period_name,'period_type',period_type,'starts_on',starts_on,'ends_on',ends_on,'status',status)
  into v_before from private.institutional_periods where id=p_period_id and business_id=p_business_id and status<>'archived' for update;
  if v_before is null then raise exception 'Institutional period not found' using errcode='P0002'; end if;
  if exists(select 1 from private.institutional_workload_assignments w where w.period_id=p_period_id and (w.effective_from<p_starts_on or coalesce(w.effective_to,p_ends_on)>p_ends_on)) then raise exception 'Period dates cannot exclude existing workload assignments' using errcode='23514'; end if;
  update private.institutional_periods set period_name=btrim(p_period_name),period_type=p_period_type,starts_on=p_starts_on,ends_on=p_ends_on,updated_at=now() where id=p_period_id and business_id=p_business_id returning id into v_id;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
 values(p_business_id,v_actor,case when p_period_id is null then 'institutional.period_created' else 'institutional.period_updated' end,'institutional_period',v_id,v_before,
  jsonb_build_object('period_name',btrim(p_period_name),'period_type',p_period_type,'starts_on',p_starts_on,'ends_on',p_ends_on));
 return v_id;
end;
$function$;

create or replace function public.set_institutional_period_status(p_business_id uuid,p_period_id uuid,p_status text,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_before text; v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_status not in ('active','closed','archived') then raise exception 'Unsupported institutional period status' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'institutional.manage',null,null) then raise exception 'Business-wide institutional management permission required' using errcode='42501'; end if;
 select status into v_before from private.institutional_periods where id=p_period_id and business_id=p_business_id for update;
 if not found then raise exception 'Institutional period not found' using errcode='P0002'; end if;
 if p_status='archived' and exists(select 1 from private.institutional_workload_assignments where period_id=p_period_id and business_id=p_business_id) then raise exception 'A period with workload records cannot be archived; close it instead' using errcode='55000'; end if;
 update private.institutional_periods set status=p_status,updated_at=now() where id=p_period_id and business_id=p_business_id;
 get diagnostics v_rows=row_count;
 if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason,after_data)
  values(p_business_id,v_actor,'institutional.period_status_changed','institutional_period',p_period_id,btrim(p_reason),jsonb_build_object('previous_status',v_before,'status',p_status)); end if;
 return v_rows=1;
end;
$function$;

create or replace function public.get_institutional_workforce_overview(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.institutional_management',null);
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'institutional.view',null,null) then raise exception 'Business-wide institutional workforce view permission required' using errcode='42501'; end if;
 select jsonb_build_object(
  'active_staff_profiles',(select count(*) from private.institutional_staff_profiles p join public.employees e on e.id=p.employee_id and e.business_id=p.business_id where p.business_id=p_business_id and e.archived_at is null and e.status='active'),
  'staff_by_category',coalesce((select jsonb_object_agg(staff_category,total) from (select p.staff_category,count(*) total from private.institutional_staff_profiles p join public.employees e on e.id=p.employee_id and e.business_id=p.business_id where p.business_id=p_business_id and e.archived_at is null and e.status='active' group by p.staff_category) x),'{}'::jsonb),
  'contracts_ending_next_30_days',(select count(*) from private.institutional_staff_profiles p join public.employees e on e.id=p.employee_id and e.business_id=p.business_id where p.business_id=p_business_id and e.archived_at is null and e.status='active' and p.contract_end between timezone('Africa/Lagos',now())::date and timezone('Africa/Lagos',now())::date+30),
  'active_periods',(select count(*) from private.institutional_periods where business_id=p_business_id and status='active'),
  'workload_by_type',coalesce((select jsonb_object_agg(workload_type,total_units) from (select w.workload_type,sum(w.workload_units) total_units from private.institutional_workload_assignments w
   join private.institutional_periods p on p.id=w.period_id and p.business_id=w.business_id join public.employees e on e.id=w.employee_id and e.business_id=w.business_id
   where w.business_id=p_business_id and p.status='active' and e.archived_at is null and e.status='active' group by w.workload_type) x),'{}'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;
