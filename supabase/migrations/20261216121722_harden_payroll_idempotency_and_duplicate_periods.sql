CREATE UNIQUE INDEX payroll_runs_one_active_period_idx ON private.payroll_runs USING btree (business_id, period_start, period_end, pay_frequency, COALESCE(custom_interval_value, 0), COALESCE(custom_interval_unit, ''::text)) WHERE (status <> 'cancelled'::text);

CREATE OR REPLACE FUNCTION public.record_payroll_payment(p_business_id uuid, p_payroll_run_id uuid, p_payroll_item_id uuid, p_amount_kobo bigint, p_payment_method text, p_payment_date date, p_idempotency_key text, p_payment_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
 v_item private.payroll_items%rowtype; v_existing private.payroll_payments%rowtype; v_payment_id uuid; v_new_paid bigint; v_new_status text; v_run_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to record payroll payments' using errcode='42501'; end if;
 if p_amount_kobo is null or p_amount_kobo<=0 or p_idempotency_key is null or length(btrim(p_idempotency_key))<12 then
   raise exception 'A positive amount and valid idempotency key are required' using errcode='22023';
 end if;
 if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method' using errcode='22023'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status not in ('processing','partially_paid') or v_run.is_sandbox then
   raise exception 'Payroll is not available for live payment recording' using errcode='55000';
 end if;
 select * into v_item from private.payroll_items where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id for update;
 if not found then raise exception 'Payroll employee record not found' using errcode='P0002'; end if;
 insert into private.payroll_payments(business_id,payroll_run_id,payroll_item_id,amount_kobo,payment_method,payment_date,payment_reference,notes,idempotency_key,recorded_by)
 values(p_business_id,p_payroll_run_id,p_payroll_item_id,p_amount_kobo,p_payment_method,coalesce(p_payment_date,current_date),nullif(btrim(p_payment_reference),''),nullif(btrim(p_notes),''),p_idempotency_key,v_user)
 on conflict (business_id,idempotency_key) do nothing returning id into v_payment_id;
 if v_payment_id is null then
   select * into v_existing from private.payroll_payments
    where business_id=p_business_id and idempotency_key=p_idempotency_key;
   if not found then raise exception 'Payment idempotency check failed; retry safely' using errcode='40001'; end if;
   if v_existing.payroll_run_id<>p_payroll_run_id
      or v_existing.payroll_item_id<>p_payroll_item_id
      or v_existing.amount_kobo<>p_amount_kobo
      or v_existing.payment_method<>p_payment_method
      or v_existing.payment_date<>coalesce(p_payment_date,current_date)
      or v_existing.payment_reference is distinct from nullif(btrim(p_payment_reference),'') then
     raise exception 'This idempotency key was already used for a different payment request' using errcode='22023';
   end if;
   return jsonb_build_object('duplicate',true,'payment_id',v_existing.id,'amount_kobo',v_existing.amount_kobo);
 end if;
 v_new_paid:=v_item.amount_paid_kobo+p_amount_kobo;
 if v_new_paid>v_item.net_pay_kobo then raise exception 'Payment exceeds the remaining amount due' using errcode='22023'; end if;
 v_new_status:=case when v_new_paid=v_item.net_pay_kobo then 'paid' when v_new_paid>0 then 'partial' else 'unpaid' end;
 update private.payroll_items set amount_paid_kobo=v_new_paid,payment_status=v_new_status,updated_at=now() where id=p_payroll_item_id;
 update private.payroll_runs set status=case
   when not exists(select 1 from private.payroll_items where payroll_run_id=p_payroll_run_id and amount_paid_kobo<net_pay_kobo) then 'paid'
   when exists(select 1 from private.payroll_items where payroll_run_id=p_payroll_run_id and amount_paid_kobo>0) then 'partially_paid'
   else 'processing' end,updated_by=v_user,updated_at=now()
 where id=p_payroll_run_id returning status into v_run_status;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'payment_recorded',jsonb_build_object('payment_id',v_payment_id,'payroll_item_id',p_payroll_item_id,'amount_kobo',p_amount_kobo,'payment_status',v_new_status));
 return jsonb_build_object('duplicate',false,'payment_id',v_payment_id,'amount_paid_kobo',v_new_paid,'payment_status',v_new_status,'payroll_status',v_run_status);
end; $function$
;

revoke all on function public.record_payroll_payment(uuid,uuid,uuid,bigint,text,date,text,text,text) from public,anon;
grant execute on function public.record_payroll_payment(uuid,uuid,uuid,bigint,text,date,text,text,text) to authenticated;
