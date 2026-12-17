-- Correct the employee pay-schedule column used by employee-event notifications.
CREATE OR REPLACE FUNCTION private.notify_employee_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_event text;
 v_title text;
 v_body text;
 v_permission text;
 v_actor uuid:=auth.uid();
 v_event_id uuid:=gen_random_uuid();
 v_recipient uuid;
begin
 if tg_op='INSERT' then
  v_event:='employee.created'; v_title:='Employee added'; v_body:='A new employee was added to the business workforce.'; v_permission:='employees.view';
 else
  if old.archived_at is null and new.archived_at is not null then
   v_event:='employee.archived'; v_title:='Employee archived'; v_body:='An employee record was archived.'; v_permission:='employees.view';
  elsif old.archived_at is not null and new.archived_at is null then
   v_event:='employee.restored'; v_title:='Employee restored'; v_body:='An archived employee record was restored.'; v_permission:='employees.view';
  elsif old.status is distinct from new.status then
   v_event:='employee.status_changed'; v_title:='Employee status changed'; v_body:='An employee employment status was changed.'; v_permission:='employees.view';
  elsif (old.salary_kobo,old.pay_frequency,old.custom_interval_value,old.custom_interval_unit,old.payday_weekday,old.payday_day_of_month,old.payday_month_end,old.working_days,old.payday_time,old.payday_timezone,old.pay_schedule_anchor_date)
    is distinct from
       (new.salary_kobo,new.pay_frequency,new.custom_interval_value,new.custom_interval_unit,new.payday_weekday,new.payday_day_of_month,new.payday_month_end,new.working_days,new.payday_time,new.payday_timezone,new.pay_schedule_anchor_date) then
   v_event:='employee.pay_details_updated'; v_title:='Employee pay details updated'; v_body:='An employee salary or pay schedule was changed.'; v_permission:='salary.view';
  else
   return new;
  end if;
 end if;

 for v_recipient in
  select distinct bm.user_id
  from public.business_members bm
  where bm.business_id=new.business_id
   and bm.user_id is distinct from v_actor
   and (
    bm.role in ('owner','admin')
    or private.user_has_business_permission(new.business_id,bm.user_id,v_permission,null,null)
   )
 loop
  insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload,source_type,source_event_id)
  values(v_recipient,new.business_id,'employee_activity',v_title,v_body,
   jsonb_build_object('action',v_event,'employee_id',new.id,'source_event_id',v_event_id),
   'employee_event',v_event_id)
  on conflict do nothing;
 end loop;
 return new;
end;
$function$;