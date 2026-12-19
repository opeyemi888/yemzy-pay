-- Keep notification source_type values aligned with the constrained catalogue.
-- source_type is a broad audit/event family; source_event_id identifies the exact event.

create or replace function private.notify_business_event()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
 v_owner_id uuid;
 v_business_name text;
 v_title text;
 v_body text;
 v_type text;
begin
 if tg_table_schema='public' and tg_table_name='business_invitations' then
  if tg_op<>'UPDATE'
    or old.status is not distinct from new.status
    or new.status<>'accepted'
    or new.accepted_by is null then
   return new;
  end if;

  select b.created_by,b.name
  into v_owner_id,v_business_name
  from public.businesses b
  where b.id=new.business_id;

  perform private.create_user_notification(
   new.invited_by,
   new.business_id,
   'team_invitation_accepted',
   'Team invitation accepted',
   'Your invitation to join '||coalesce(v_business_name,'your business')||' was accepted.',
   jsonb_build_object(
    'invitation_id',new.id,
    'accepted_by',new.accepted_by,
    'business_id',new.business_id
   ),
   'business_audit',
   new.id
  );

 elsif tg_table_schema='private' and tg_table_name='payroll_runs' then
  if tg_op<>'UPDATE' or old.status is not distinct from new.status then
   return new;
  end if;
  if new.is_sandbox then
   return new;
  end if;

  select b.created_by,b.name
  into v_owner_id,v_business_name
  from public.businesses b
  where b.id=new.business_id;

  if new.status='pending_approval' then
   v_type:='payroll_submitted';
   v_title:='Payroll submitted for approval';
   v_body:='A payroll draft for '||coalesce(v_business_name,'your business')||' is awaiting approval.';
  elsif new.status='approved' then
   v_type:='payroll_approved';
   v_title:='Payroll approved';
   v_body:='A payroll run for '||coalesce(v_business_name,'your business')||' was approved.';
  elsif new.status='processing' then
   v_type:='payroll_released';
   v_title:='Payroll released';
   v_body:='A payroll run for '||coalesce(v_business_name,'your business')||' was released.';
  else
   return new;
  end if;

  perform private.create_user_notification(
   v_owner_id,
   new.business_id,
   v_type,
   v_title,
   v_body,
   jsonb_build_object(
    'payroll_run_id',new.id,
    'status',new.status,
    'period_start',new.period_start,
    'period_end',new.period_end
   ),
   'payroll_audit',
   new.id
  );

 elsif tg_table_schema='private' and tg_table_name='employee_leave_requests' then
  if tg_op<>'UPDATE' or old.status is not distinct from new.status then
   return new;
  end if;

  if new.status='approved' then
   v_type:='leave_approved';
   v_title:='Leave request approved';
   v_body:='Your leave request has been approved.';
  elsif new.status='rejected' then
   v_type:='leave_rejected';
   v_title:='Leave request not approved';
   v_body:='Your leave request was not approved.';
  elsif new.status='cancelled' then
   v_type:='leave_cancelled';
   v_title:='Leave request cancelled';
   v_body:='Your leave request was cancelled.';
  else
   return new;
  end if;

  perform private.create_user_notification(
   new.created_by,
   new.business_id,
   v_type,
   v_title,
   v_body,
   jsonb_build_object(
    'leave_request_id',new.id,
    'employee_id',new.employee_id,
    'leave_type',new.leave_type,
    'starts_on',new.starts_on,
    'ends_on',new.ends_on,
    'status',new.status
   ),
   'employee_event',
   new.id
  );
 else
  return new;
 end if;

 return new;
end;
$function$;
