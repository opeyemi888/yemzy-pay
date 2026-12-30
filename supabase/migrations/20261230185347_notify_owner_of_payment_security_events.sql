create or replace function private.notify_payment_security_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_owner uuid;
begin
 if new.event_type='personnel_pin_failed' and not coalesce((new.metadata->>'lock_threshold_reached')::boolean,false) then return new; end if;
 select user_id into v_owner from public.business_members where business_id=new.business_id and role='owner' order by created_at limit 1;
 if v_owner is not null and v_owner is distinct from new.actor_user_id then
  insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload,source_type,source_event_id)
  values(v_owner,new.business_id,'payment_security','Payment security activity',
   case new.event_type when 'personnel_pin_activated' then 'A team member activated their payment PIN.'
    when 'personnel_pin_failed' then 'A team member reached the payment PIN lockout threshold.'
    when 'personnel_payment_pin_revoked' then 'A team member payment PIN was revoked.'
    when 'payment_access_revoked_member_removed' then 'Payment access was revoked after a team member was removed.'
    else 'A payment security event was recorded.' end,
   jsonb_build_object('event_type',new.event_type,'subject_user_id',new.subject_user_id,'payment_security_event_id',new.id),
   'business_audit',new.id) on conflict do nothing;
 end if;
 return new;
end; $$;
drop trigger if exists payment_security_owner_notification on private.payment_security_audit_log;
create trigger payment_security_owner_notification after insert on private.payment_security_audit_log
for each row execute function private.notify_payment_security_event();