create table if not exists private.payroll_payment_failures (id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  payroll_run_id uuid not null,
  payroll_item_id uuid not null,
  attempted_amount_kobo bigint not null,
  payment_method text not null,
  payment_reference text,
  attempt_date date default CURRENT_DATE not null,
  failure_reason text not null,
  idempotency_key text not null,
  attempted_by uuid not null,
  created_at timestamp with time zone default now() not null,
  constraint payroll_payment_failures_attempted_amount_kobo_check CHECK (attempted_amount_kobo > 0),
  constraint payroll_payment_failures_attempted_by_fkey FOREIGN KEY (attempted_by) REFERENCES auth.users(id),
  constraint payroll_payment_failures_business_id_idempotency_key_key UNIQUE (business_id, idempotency_key),
  constraint payroll_payment_failures_business_id_payroll_run_id_fkey FOREIGN KEY (business_id, payroll_run_id) REFERENCES private.payroll_runs(business_id, id) ON DELETE RESTRICT,
  constraint payroll_payment_failures_failure_reason_check CHECK (char_length(btrim(failure_reason)) >= 5 AND char_length(failure_reason) <= 500),
  constraint payroll_payment_failures_payment_method_check CHECK (payment_method = ANY (ARRAY['bank_transfer'::text, 'cash'::text, 'card'::text, 'other'::text])),
  constraint payroll_payment_failures_payroll_item_id_fkey FOREIGN KEY (payroll_item_id) REFERENCES private.payroll_items(id) ON DELETE RESTRICT,
  constraint payroll_payment_failures_pkey PRIMARY KEY (id));

CREATE INDEX payroll_payment_failures_item_idx ON private.payroll_payment_failures USING btree (business_id, payroll_item_id, attempt_date DESC);

alter table private.payroll_payment_failures enable row level security;
revoke all on private.payroll_payment_failures from public,anon,authenticated;

alter table private.payroll_audit_log drop constraint if exists payroll_audit_log_action_check;
alter table private.payroll_audit_log add constraint payroll_audit_log_action_check check (action = any (array['created','item_updated','submitted','approved','rejected','released_for_payment','payment_recorded','payment_failed','cancelled']));

CREATE OR REPLACE FUNCTION public.record_payroll_payment_failure(p_business_id uuid, p_payroll_run_id uuid, p_payroll_item_id uuid, p_amount_kobo bigint, p_payment_method text, p_attempt_date date, p_idempotency_key text, p_failure_reason text, p_payment_reference text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
 v_item private.payroll_items%rowtype; v_existing private.payroll_payment_failures%rowtype;
 v_failure_id uuid; v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role,'')<>'owner' then raise exception 'Only the business owner can record payroll payment failures' using errcode='42501'; end if;
 if p_amount_kobo is null or p_amount_kobo<=0 or p_idempotency_key is null or length(btrim(p_idempotency_key))<12 then
   raise exception 'A positive amount and valid idempotency key are required' using errcode='22023';
 end if;
 if p_payment_method is null or p_payment_method not in ('bank_transfer','cash','card','other') then
   raise exception 'Invalid payment method' using errcode='22023';
 end if;
 if length(btrim(coalesce(p_failure_reason,'')))<5 or length(p_failure_reason)>500 then
   raise exception 'Please provide a payment failure reason of at least 5 characters' using errcode='22023';
 end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status not in ('processing','partially_paid') or v_run.is_sandbox then
   raise exception 'This payroll is not available for live payment attempts' using errcode='55000';
 end if;
 select * into v_item from private.payroll_items where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id for update;
 if not found then raise exception 'Payroll employee record not found' using errcode='P0002'; end if;
 if p_amount_kobo>v_item.net_pay_kobo-v_item.amount_paid_kobo then
   raise exception 'Attempted payment exceeds the remaining amount due' using errcode='22023';
 end if;
 insert into private.payroll_payment_failures(
  business_id,payroll_run_id,payroll_item_id,attempted_amount_kobo,payment_method,
  payment_reference,attempt_date,failure_reason,idempotency_key,attempted_by
 ) values (
  p_business_id,p_payroll_run_id,p_payroll_item_id,p_amount_kobo,p_payment_method,
  nullif(btrim(p_payment_reference),''),coalesce(p_attempt_date,current_date),btrim(p_failure_reason),p_idempotency_key,v_user
 ) on conflict (business_id,idempotency_key) do nothing returning id into v_failure_id;
 if v_failure_id is null then
   select * into v_existing from private.payroll_payment_failures
    where business_id=p_business_id and idempotency_key=p_idempotency_key;
   if not found then raise exception 'Payment failure idempotency check failed; retry safely' using errcode='40001'; end if;
   if v_existing.payroll_run_id<>p_payroll_run_id or v_existing.payroll_item_id<>p_payroll_item_id
     or v_existing.attempted_amount_kobo<>p_amount_kobo or v_existing.payment_method<>p_payment_method
     or v_existing.attempt_date<>coalesce(p_attempt_date,current_date)
     or v_existing.failure_reason<>btrim(p_failure_reason)
     or v_existing.payment_reference is distinct from nullif(btrim(p_payment_reference),'') then
     raise exception 'This idempotency key was already used for a different failed payment attempt' using errcode='22023';
   end if;
   return jsonb_build_object('duplicate',true,'failure_id',v_existing.id);
 end if;
 update private.payroll_items set payment_status=case when amount_paid_kobo=0 then 'failed' else 'partial' end,updated_at=now()
 where id=p_payroll_item_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data,reason)
 values(p_business_id,p_payroll_run_id,v_user,'payment_failed',
  jsonb_build_object('failure_id',v_failure_id,'payroll_item_id',p_payroll_item_id,'attempted_amount_kobo',p_amount_kobo,'payment_method',p_payment_method),
  btrim(p_failure_reason));
 return jsonb_build_object('duplicate',false,'failure_id',v_failure_id,'payment_status',
  case when v_item.amount_paid_kobo=0 then 'failed' else 'partial' end);
end;
$function$
;
revoke all on function public.record_payroll_payment_failure(uuid,uuid,uuid,bigint,text,date,text,text,text) from public,anon;
grant execute on function public.record_payroll_payment_failure(uuid,uuid,uuid,bigint,text,date,text,text,text) to authenticated;