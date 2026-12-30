create or replace function public.set_my_business_payment_pin(p_business_id uuid,p_pin text,p_confirm_pin text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_existing private.business_member_payment_pins%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if public.is_business_owner(p_business_id) then raise exception 'The business owner uses the existing Owner Security PIN, not a personnel payment PIN' using errcode='42501'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 if not (private.user_has_business_permission(p_business_id,v_user,'payments.authorise',null,null) or private.user_has_business_permission(p_business_id,v_user,'payroll.record_payment',null,null)) then raise exception 'Payment authorisation access is required before setting a payment PIN' using errcode='42501'; end if;
 if p_pin is null or p_confirm_pin is null or p_pin !~ '^[0-9]{6}$' or p_pin<>p_confirm_pin then raise exception 'Enter and confirm the same six-digit PIN' using errcode='22023'; end if;
 if p_pin in ('000000','111111','123456','654321','121212','112233','222222','333333','444444','555555','666666','777777','888888','999999') then raise exception 'Choose a less predictable six-digit PIN' using errcode='22023'; end if;
 select * into v_existing from private.business_member_payment_pins where business_id=p_business_id and user_id=v_user for update;
 if found and v_existing.owner_reenable_required then raise exception 'The business owner must restore your payment PIN setup access first' using errcode='42501'; end if;
 if found and v_existing.revoked_at is null then raise exception 'A payment PIN is already active. Ask the owner to reset it securely if needed' using errcode='55000'; end if;
 insert into private.business_member_payment_pins(business_id,user_id,pin_hash,failed_attempts,locked_until,activated_at,revoked_at,updated_at,owner_reenable_required)
 values(p_business_id,v_user,extensions.crypt(p_pin,extensions.gen_salt('bf',12)),0,null,now(),null,now(),false)
 on conflict(business_id,user_id) do update set pin_hash=excluded.pin_hash,failed_attempts=0,locked_until=null,activated_at=now(),revoked_at=null,updated_at=now(),owner_reenable_required=false;
 insert into private.payment_security_audit_log(business_id,actor_user_id,subject_user_id,event_type) values(p_business_id,v_user,v_user,'personnel_pin_activated');
 return jsonb_build_object('configured',true,'active',true);
end; $$;
create or replace function public.verify_my_business_payment_pin(p_business_id uuid,p_pin text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_row private.business_member_payment_pins%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if public.is_business_owner(p_business_id) then raise exception 'The business owner must use the existing Owner Security PIN' using errcode='42501'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 if not (private.user_has_business_permission(p_business_id,v_user,'payments.authorise',null,null) or private.user_has_business_permission(p_business_id,v_user,'payroll.record_payment',null,null)) then raise exception 'Payment authorisation access is not active' using errcode='42501'; end if;
 select * into v_row from private.business_member_payment_pins where business_id=p_business_id and user_id=v_user for update;
 if not found or v_row.revoked_at is not null or v_row.owner_reenable_required then raise exception 'Your payment PIN is not active. Contact the business owner.' using errcode='42501'; end if;
 if v_row.locked_until is not null and v_row.locked_until>now() then raise exception 'Payment PIN is temporarily locked. Try again later.' using errcode='42501'; end if;
 if p_pin is null or p_pin !~ '^[0-9]{6}$' or extensions.crypt(p_pin,v_row.pin_hash)<>v_row.pin_hash then
  update private.business_member_payment_pins set failed_attempts=least(failed_attempts+1,5),locked_until=case when failed_attempts+1>=5 then now()+interval '15 minutes' else locked_until end,updated_at=now() where business_id=p_business_id and user_id=v_user;
  insert into private.payment_security_audit_log(business_id,actor_user_id,subject_user_id,event_type,metadata) values(p_business_id,v_user,v_user,'personnel_pin_failed',jsonb_build_object('lock_threshold_reached',v_row.failed_attempts+1>=5));
  return jsonb_build_object('verified',false,'message','The payment PIN is incorrect.');
 end if;
 update private.business_member_payment_pins set failed_attempts=0,locked_until=null,updated_at=now() where business_id=p_business_id and user_id=v_user;
 return jsonb_build_object('verified',true);
end; $$;