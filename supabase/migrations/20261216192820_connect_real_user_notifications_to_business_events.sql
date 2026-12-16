create or replace function private.create_user_notification(p_user_id uuid,p_business_id uuid,p_notification_type text,p_title text,p_body text,p_payload jsonb,p_source_type text,p_source_event_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if p_user_id is null or not exists(select 1 from auth.users u where u.id=p_user_id) then return null; end if;
 if p_notification_type is null or char_length(p_notification_type) not between 2 and 80 or p_title is null or char_length(btrim(p_title)) not between 2 and 120
  or p_body is null or char_length(btrim(p_body)) not between 2 and 500 or p_payload is null or jsonb_typeof(p_payload)<>'object' then
  raise exception 'Invalid notification content' using errcode='22023'; end if;
 if p_source_type is not null and p_source_event_id is not null then
  select id into v_id from public.user_notifications where user_id=p_user_id and source_type=p_source_type and source_event_id=p_source_event_id limit 1;
  if v_id is not null then return v_id; end if;
 end if;
 insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload,source_type,source_event_id)
 values(p_user_id,p_business_id,p_notification_type,btrim(p_title),btrim(p_body),p_payload,p_source_type,p_source_event_id) returning id into v_id;
 return v_id;
end;
$function$;

create or replace function public.get_my_notifications(p_business_id uuid default null,p_limit integer default 25,p_before timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_items jsonb; v_unread integer; v_next timestamptz;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Notification page size must be between 1 and 100' using errcode='22023'; end if;
 if p_business_id is not null and not public.is_business_owner(p_business_id) and not exists(select 1 from public.business_member_role_assignments a where a.business_id=p_business_id and a.user_id=v_actor) then
  raise exception 'Business membership required to view its notifications' using errcode='42501'; end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb),max(x.created_at) into v_items,v_next
 from (select n.id,n.business_id,n.notification_type,n.title,n.body,n.payload,n.read_at,n.created_at from public.user_notifications n
  where n.user_id=v_actor and (p_business_id is null or n.business_id=p_business_id) and (p_before is null or n.created_at<p_before)
  order by n.created_at desc limit p_limit) x;
 select count(*) into v_unread from public.user_notifications n where n.user_id=v_actor and n.read_at is null and (p_business_id is null or n.business_id=p_business_id);
 return jsonb_build_object('items',v_items,'unread_count',v_unread,'next_cursor',v_next);
end;
$function$;

create or replace function public.get_my_unread_notification_count(p_business_id uuid default null)
returns integer language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_count integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select count(*) into v_count from public.user_notifications n where n.user_id=v_actor and n.read_at is null and (p_business_id is null or n.business_id=p_business_id);
 return v_count;
end;
$function$;

create or replace function public.mark_my_notification_read(p_notification_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 update public.user_notifications set read_at=coalesce(read_at,now()) where id=p_notification_id and user_id=v_actor;
 get diagnostics v_rows=row_count; return v_rows=1;
end;
$function$;

create or replace function public.mark_my_notifications_read(p_business_id uuid default null)
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 update public.user_notifications set read_at=now() where user_id=v_actor and read_at is null and (p_business_id is null or business_id=p_business_id);
 get diagnostics v_rows=row_count; return v_rows;
end;
$function$;

create or replace function private.notify_business_event()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_owner_id uuid; v_business_name text; v_title text; v_body text; v_type text;
begin
 if tg_table_schema='public' and tg_table_name='business_invitations' then
  if tg_op<>'UPDATE' or old.status is not distinct from new.status or new.status<>'accepted' or new.accepted_by is null then return new; end if;
  select b.created_by,b.name into v_owner_id,v_business_name from public.businesses b where b.id=new.business_id;
  perform private.create_user_notification(new.invited_by,new.business_id,'team_invitation_accepted','Team invitation accepted',
   'Your invitation to join '||coalesce(v_business_name,'your business')||' was accepted.',
   jsonb_build_object('invitation_id',new.id,'accepted_by',new.accepted_by,'business_id',new.business_id),'business_invitation.accepted',new.id);
 elsif tg_table_schema='private' and tg_table_name='payroll_runs' then
  if tg_op<>'UPDATE' or old.status is not distinct from new.status or new.is_sandbox then return new; end if;
  select b.created_by,b.name into v_owner_id,v_business_name from public.businesses b where b.id=new.business_id;
  if new.status='pending_approval' then v_type:='payroll_submitted'; v_title:='Payroll submitted for approval'; v_body:='A payroll draft for '||coalesce(v_business_name,'your business')||' is awaiting approval.';
  elsif new.status='approved' then v_type:='payroll_approved'; v_title:='Payroll approved'; v_body:='A payroll run for '||coalesce(v_business_name,'your business')||' was approved.';
  elsif new.status='processing' then v_type:='payroll_released'; v_title:='Payroll released'; v_body:='A payroll run for '||coalesce(v_business_name,'your business')||' was released.';
  else return new; end if;
  perform private.create_user_notification(v_owner_id,new.business_id,v_type,v_title,v_body,jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end),'payroll_run.'||new.status,new.id);
 elsif tg_table_schema='private' and tg_table_name='employee_leave_requests' then
  if tg_op<>'UPDATE' or old.status is not distinct from new.status then return new; end if;
  if new.status='approved' then v_type:='leave_approved'; v_title:='Leave request approved'; v_body:='Your leave request has been approved.';
  elsif new.status='rejected' then v_type:='leave_rejected'; v_title:='Leave request not approved'; v_body:='Your leave request was not approved.';
  elsif new.status='cancelled' then v_type:='leave_cancelled'; v_title:='Leave request cancelled'; v_body:='Your leave request was cancelled.';
  else return new; end if;
  perform private.create_user_notification(new.created_by,new.business_id,v_type,v_title,v_body,
   jsonb_build_object('leave_request_id',new.id,'employee_id',new.employee_id,'leave_type',new.leave_type,'starts_on',new.starts_on,'ends_on',new.ends_on,'status',new.status),
   'employee_leave_request.'||new.status,new.id);
 else return new;
 end if;
 return new;
end;
$function$;

drop trigger if exists notify_business_invitation_events on public.business_invitations;
create trigger notify_business_invitation_events after update of status on public.business_invitations for each row execute function private.notify_business_event();
drop trigger if exists notify_payroll_run_events on private.payroll_runs;
create trigger notify_payroll_run_events after update of status on private.payroll_runs for each row execute function private.notify_business_event();
drop trigger if exists notify_employee_leave_events on private.employee_leave_requests;
create trigger notify_employee_leave_events after update of status on private.employee_leave_requests for each row execute function private.notify_business_event();

revoke all on function private.create_user_notification(uuid,uuid,text,text,text,jsonb,text,uuid) from public,anon,authenticated,service_role;
revoke all on function private.notify_business_event() from public,anon,authenticated,service_role;
revoke all on function public.get_my_notifications(uuid,integer,timestamptz) from public,anon;
revoke all on function public.get_my_unread_notification_count(uuid) from public,anon;
revoke all on function public.mark_my_notification_read(uuid) from public,anon;
revoke all on function public.mark_my_notifications_read(uuid) from public,anon;
grant execute on function public.get_my_notifications(uuid,integer,timestamptz) to authenticated;
grant execute on function public.get_my_unread_notification_count(uuid) to authenticated;
grant execute on function public.mark_my_notification_read(uuid) to authenticated;
grant execute on function public.mark_my_notifications_read(uuid) to authenticated;
