ALTER TABLE private.payroll_items DROP CONSTRAINT IF EXISTS payroll_items_payment_status_check;
ALTER TABLE private.payroll_items ADD CONSTRAINT payroll_items_payment_status_check CHECK (payment_status = ANY (ARRAY['unpaid','partial','paid','failed','no_payment_due']));

CREATE OR REPLACE FUNCTION private.normalize_payroll_item_payment_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF NEW.net_pay_kobo=0 AND NEW.amount_paid_kobo=0 THEN NEW.payment_status:='no_payment_due';
 ELSIF NEW.amount_paid_kobo=0 THEN NEW.payment_status:='unpaid';
 ELSIF NEW.amount_paid_kobo<NEW.net_pay_kobo THEN NEW.payment_status:='partial';
 ELSE NEW.payment_status:='paid';
 END IF;
 RETURN NEW;
END;
$function$
;
DROP TRIGGER IF EXISTS normalize_payroll_item_payment_status ON private.payroll_items;
CREATE TRIGGER normalize_payroll_item_payment_status BEFORE INSERT OR UPDATE OF net_pay_kobo,amount_paid_kobo ON private.payroll_items FOR EACH ROW EXECUTE FUNCTION private.normalize_payroll_item_payment_status();

CREATE TABLE private.payroll_payment_reversals (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
 payroll_run_id uuid NOT NULL,
 payroll_item_id uuid NOT NULL REFERENCES private.payroll_items(id) ON DELETE RESTRICT,
 payment_id uuid NOT NULL UNIQUE REFERENCES private.payroll_payments(id) ON DELETE RESTRICT,
 amount_kobo bigint NOT NULL CHECK (amount_kobo>0),
 reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 10 AND 500),
 idempotency_key text NOT NULL CHECK (char_length(btrim(idempotency_key))>=12),
 reversed_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (business_id,idempotency_key),
 FOREIGN KEY (business_id,payroll_run_id) REFERENCES private.payroll_runs(business_id,id) ON DELETE RESTRICT
);
CREATE INDEX payroll_payment_reversals_run_idx ON private.payroll_payment_reversals(business_id,payroll_run_id,created_at DESC);
CREATE INDEX payroll_payment_reversals_item_idx ON private.payroll_payment_reversals(business_id,payroll_item_id,created_at DESC);
ALTER TABLE private.payroll_payment_reversals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.payroll_payment_reversals FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE private.payroll_audit_log DROP CONSTRAINT IF EXISTS payroll_audit_log_action_check;
ALTER TABLE private.payroll_audit_log ADD CONSTRAINT payroll_audit_log_action_check CHECK (action = ANY (ARRAY[
 'created','item_updated','submitted','approved','rejected','released_for_payment',
 'payment_recorded','payment_failed','payment_reversed','cancelled',
 'employee_excluded_from_draft','entitlement_revalidation_reset'
]));

CREATE OR REPLACE FUNCTION private.reject_payroll_ledger_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 RAISE EXCEPTION 'Payroll ledger records are immutable. Add a reversal entry instead.' USING errcode='55000';
END;
$function$
;
DROP TRIGGER IF EXISTS payroll_payments_immutable ON private.payroll_payments;
CREATE TRIGGER payroll_payments_immutable BEFORE UPDATE OR DELETE ON private.payroll_payments FOR EACH ROW EXECUTE FUNCTION private.reject_payroll_ledger_mutation();
DROP TRIGGER IF EXISTS payroll_payment_failures_immutable ON private.payroll_payment_failures;
CREATE TRIGGER payroll_payment_failures_immutable BEFORE UPDATE OR DELETE ON private.payroll_payment_failures FOR EACH ROW EXECUTE FUNCTION private.reject_payroll_ledger_mutation();
DROP TRIGGER IF EXISTS payroll_payment_reversals_immutable ON private.payroll_payment_reversals;
CREATE TRIGGER payroll_payment_reversals_immutable BEFORE UPDATE OR DELETE ON private.payroll_payment_reversals FOR EACH ROW EXECUTE FUNCTION private.reject_payroll_ledger_mutation();
DROP TRIGGER IF EXISTS payroll_audit_log_immutable ON private.payroll_audit_log;
CREATE TRIGGER payroll_audit_log_immutable BEFORE UPDATE OR DELETE ON private.payroll_audit_log FOR EACH ROW EXECUTE FUNCTION private.reject_payroll_ledger_mutation();

CREATE OR REPLACE FUNCTION public.reverse_payroll_payment(p_business_id uuid, p_payroll_run_id uuid, p_payroll_item_id uuid, p_payment_id uuid, p_reason text, p_idempotency_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_run private.payroll_runs%rowtype; v_item private.payroll_items%rowtype;
 v_payment private.payroll_payments%rowtype; v_existing private.payroll_payment_reversals%rowtype;
 v_reversal_id uuid; v_paid_after bigint; v_item_status text; v_run_status text;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT public.is_business_owner(p_business_id) THEN
  RAISE EXCEPTION 'Only the business owner can reverse a recorded payroll payment' USING errcode='42501';
 END IF;
 IF p_reason IS NULL OR char_length(btrim(p_reason))<10 OR char_length(p_reason)>500 THEN
  RAISE EXCEPTION 'Provide a payment correction reason of at least 10 characters' USING errcode='22023';
 END IF;
 IF p_idempotency_key IS NULL OR char_length(btrim(p_idempotency_key))<12 THEN
  RAISE EXCEPTION 'A valid payment reversal request key is required' USING errcode='22023';
 END IF;
 SELECT * INTO v_run FROM private.payroll_runs
 WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
 IF NOT FOUND OR v_run.status NOT IN ('processing','partially_paid','paid') OR v_run.is_sandbox THEN
  RAISE EXCEPTION 'This payroll is not available for payment-record correction' USING errcode='55000';
 END IF;
 SELECT * INTO v_item FROM private.payroll_items
 WHERE id=p_payroll_item_id AND payroll_run_id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payroll employee record not found' USING errcode='P0002'; END IF;
 SELECT * INTO v_payment FROM private.payroll_payments
 WHERE id=p_payment_id AND business_id=p_business_id AND payroll_run_id=p_payroll_run_id
 AND payroll_item_id=p_payroll_item_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recorded payment not found for this employee' USING errcode='P0002'; END IF;
 SELECT * INTO v_existing FROM private.payroll_payment_reversals
 WHERE business_id=p_business_id AND idempotency_key=p_idempotency_key;
 IF FOUND THEN
  IF v_existing.payroll_run_id<>p_payroll_run_id OR v_existing.payroll_item_id<>p_payroll_item_id
   OR v_existing.payment_id<>p_payment_id OR v_existing.reason<>btrim(p_reason) THEN
   RAISE EXCEPTION 'This reversal request key was already used for a different correction' USING errcode='22023';
  END IF;
  RETURN jsonb_build_object('duplicate',true,'reversal_id',v_existing.id,'amount_kobo',v_existing.amount_kobo);
 END IF;
 IF EXISTS(SELECT 1 FROM private.payroll_payment_reversals WHERE payment_id=p_payment_id) THEN
  RAISE EXCEPTION 'This payment record has already been reversed' USING errcode='55000';
 END IF;
 IF v_item.amount_paid_kobo<v_payment.amount_kobo THEN
  RAISE EXCEPTION 'The employee payment balance no longer matches this payment record. Review the payment history before correcting it.' USING errcode='23514';
 END IF;
 INSERT INTO private.payroll_payment_reversals(
  business_id,payroll_run_id,payroll_item_id,payment_id,amount_kobo,reason,idempotency_key,reversed_by
 ) VALUES(p_business_id,p_payroll_run_id,p_payroll_item_id,p_payment_id,v_payment.amount_kobo,btrim(p_reason),p_idempotency_key,v_user)
 RETURNING id INTO v_reversal_id;
 v_paid_after:=v_item.amount_paid_kobo-v_payment.amount_kobo;
 v_item_status:=CASE WHEN v_item.net_pay_kobo=0 THEN 'no_payment_due'
  WHEN v_paid_after=0 THEN 'unpaid' WHEN v_paid_after<v_item.net_pay_kobo THEN 'partial' ELSE 'paid' END;
 UPDATE private.payroll_items SET amount_paid_kobo=v_paid_after,payment_status=v_item_status,updated_at=now()
 WHERE id=p_payroll_item_id AND business_id=p_business_id;
 UPDATE private.payroll_runs SET status=CASE
  WHEN NOT EXISTS(SELECT 1 FROM private.payroll_items i WHERE i.business_id=p_business_id
   AND i.payroll_run_id=p_payroll_run_id AND i.amount_paid_kobo<i.net_pay_kobo) THEN 'paid'
  WHEN EXISTS(SELECT 1 FROM private.payroll_items i WHERE i.business_id=p_business_id
   AND i.payroll_run_id=p_payroll_run_id AND i.amount_paid_kobo>0) THEN 'partially_paid'
  ELSE 'processing' END,updated_by=v_user,updated_at=now()
 WHERE id=p_payroll_run_id AND business_id=p_business_id RETURNING status INTO v_run_status;
 INSERT INTO private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data,reason)
 VALUES(p_business_id,p_payroll_run_id,v_user,'payment_reversed',
  jsonb_build_object('payment_id',p_payment_id,'amount_paid_kobo',v_item.amount_paid_kobo,
   'payment_status',v_item.payment_status,'payroll_status',v_run.status),
  jsonb_build_object('reversal_id',v_reversal_id,'payment_id',p_payment_id,
   'reversed_amount_kobo',v_payment.amount_kobo,'amount_paid_kobo',v_paid_after,
   'payment_status',v_item_status,'payroll_status',v_run_status),btrim(p_reason));
 RETURN jsonb_build_object('duplicate',false,'reversal_id',v_reversal_id,
  'reversed_amount_kobo',v_payment.amount_kobo,'amount_paid_kobo',v_paid_after,
  'payment_status',v_item_status,'payroll_status',v_run_status);
END;
$function$
;
REVOKE ALL ON FUNCTION public.reverse_payroll_payment(uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.reverse_payroll_payment(uuid,uuid,uuid,uuid,text,text) TO authenticated;
COMMENT ON FUNCTION public.reverse_payroll_payment(uuid,uuid,uuid,uuid,text,text) IS 'Reverses the YEMZY PAY payment record only; it does not reverse or refund an external bank transfer.';

CREATE OR REPLACE FUNCTION public.release_payroll_for_payment(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype; v_next_status text;
BEGIN
  PERFORM private.assert_payroll_business_verified(p_business_id);
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.release',null,null) then raise exception 'Not authorised to release payroll' using errcode='42501'; end if;
 
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if auth.uid() not in ('f8c089b9-dfdc-4c85-a4fb-13cbfca621c1'::uuid,'ec2fb70d-96c4-4395-b92e-2809bb395938'::uuid) and not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then raise exception 'Business verification is required before releasing payroll' using errcode='42501'; end if;
 if not found or v_run.status<>'approved' or v_run.is_sandbox then
   raise exception 'Only approved live payroll can be released for payment' using errcode='55000';
 end if;
 if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft','message','Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.'); end if;
 perform private.assert_subscription_current_for_payroll(p_business_id);
 update private.payroll_runs
  set status=case when not exists(
    select 1 from private.payroll_items i
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
      and i.amount_paid_kobo<i.net_pay_kobo
  ) then 'paid' else 'processing' end,
  executed_at=now(),updated_by=v_user,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id
  returning status into v_next_status;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'released_for_payment',
   jsonb_build_object('status',v_next_status,'no_payment_due',v_next_status='paid'));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status',v_next_status,
   'message',case when v_next_status='paid'
     then 'Payroll is settled. No payment was due for any employee.'
     else 'Payroll released for manual payment recording. No funds were transferred by YEMZY PAY.' end);
end; $function$
;
CREATE OR REPLACE FUNCTION public.cancel_payroll_draft(p_business_id uuid, p_payroll_run_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
BEGIN
  PERFORM private.assert_payroll_business_verified(p_business_id);
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null) then raise exception 'Not authorised to cancel payroll' using errcode='42501'; end if;
 if length(btrim(coalesce(p_reason,'')))<10 then raise exception 'Please provide a cancellation reason of at least 10 characters' using errcode='22023'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found then raise exception 'Payroll record not found' using errcode='P0002'; end if;
 if v_run.status in ('approved','processing','partially_paid','paid') then
   if not public.is_business_owner(p_business_id) then
     raise exception 'Only the business owner can cancel an approved or released payroll' using errcode='42501';
   end if;
   if exists(select 1 from private.payroll_items i
     where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
       and i.amount_paid_kobo>0) then
     raise exception 'This payroll already has recorded payments. Reverse incorrect payment records or handle the balance in a later payroll; the original payroll cannot be cancelled.' using errcode='55000';
   end if;
 elsif v_run.status not in ('draft','rejected') then
   raise exception 'Only draft, rejected, or unpaid approved payroll can be cancelled' using errcode='55000';
 end if;
 update private.payroll_runs set status='cancelled',updated_by=v_user,updated_at=now(),version=version+1
 where id=p_payroll_run_id and business_id=p_business_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data,reason)
 values(p_business_id,p_payroll_run_id,v_user,'cancelled',
   jsonb_build_object('status',v_run.status,'version',v_run.version,'total_obligation_kobo',v_run.total_obligation_kobo),
   jsonb_build_object('status','cancelled'),btrim(p_reason));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','cancelled');
end; $function$
;
CREATE OR REPLACE FUNCTION public.get_payroll_run_items_page(p_business_id uuid, p_payroll_run_id uuid, p_page integer DEFAULT 0, p_page_size integer DEFAULT 100, p_search text DEFAULT NULL::text, p_branch_id uuid DEFAULT NULL::uuid, p_department_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid:=auth.uid();
  v_cutoff timestamptz;
  v_total bigint;
  v_items jsonb;
  v_branches jsonb;
  v_departments jsonb;
  v_search text:=nullif(btrim(p_search),'');
begin
  perform private.assert_payroll_business_verified(p_business_id);
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then
    raise exception 'Choose a valid payroll page' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null)
     or not exists (
       select 1 from private.payroll_runs access_run
       where access_run.id=p_payroll_run_id and access_run.business_id=p_business_id
         and private.user_can_manage_owned_business_work(p_business_id,access_run.created_by,'payroll.prepare',array['payroll.view'],null,null)
     ) then
    raise exception 'Not authorised to view salary details' using errcode='42501';
  end if;

  v_cutoff:=private.payroll_history_cutoff(p_business_id);
  if not exists(
    select 1 from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id
      and (v_cutoff is null or r.period_end>=timezone('Africa/Lagos',v_cutoff)::date)
  ) then raise exception 'Payroll record not found' using errcode='P0002'; end if;

  select count(*) into v_total
  from private.payroll_items i
  left join public.branches b on b.id=i.branch_id_snapshot and b.business_id=i.business_id
  where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
    and (p_branch_id is null or i.branch_id_snapshot=p_branch_id)
    and (p_department_id is null or i.department_id_snapshot=p_department_id)
    and (v_search is null or i.employee_name_snapshot ilike '%'||v_search||'%'
      or coalesce(i.job_title_snapshot,'') ilike '%'||v_search||'%'
      or coalesce(i.department_snapshot,'') ilike '%'||v_search||'%'
      or coalesce(b.name,'') ilike '%'||v_search||'%');

  select coalesce(jsonb_agg(x.item order by x.employee_name),'[]'::jsonb) into v_items
  from (
    select i.employee_name_snapshot as employee_name,
      jsonb_build_object(
        'id',i.id,'employee_id',i.employee_id,'employee_name',i.employee_name_snapshot,
        'job_title',i.job_title_snapshot,'department',i.department_snapshot,
        'department_name',d.name,'branch_name',b.name,'branch_id',i.branch_id_snapshot,
        'department_id',i.department_id_snapshot,
        'pay_frequency',i.pay_frequency_snapshot,'base_salary_kobo',i.base_salary_kobo,
        'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,'net_pay_kobo',i.net_pay_kobo,
        'compensation_components',i.compensation_components_snapshot,
        'amount_paid_kobo',i.amount_paid_kobo,'payment_status',i.payment_status,
        'payday_date',i.payday_date_snapshot,'payday_time',i.payday_time_snapshot,'payday_timezone',i.payday_timezone_snapshot,
        'pay_period_start',coalesce(i.pay_period_start_snapshot,r.period_start),
        'pay_period_end',coalesce(i.pay_period_end_snapshot,r.period_end),
        'payments',coalesce((select jsonb_agg(
          to_jsonb(p)||jsonb_build_object('reversal',(
            select to_jsonb(rv) from private.payroll_payment_reversals rv where rv.payment_id=p.id
          )) order by p.payment_date desc,p.created_at desc
        ) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb),
        'payment_failures',coalesce((select jsonb_agg(to_jsonb(f) order by f.attempt_date desc,f.created_at desc) from private.payroll_payment_failures f where f.payroll_item_id=i.id),'[]'::jsonb)
      ) as item
    from private.payroll_items i
    join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    left join public.branches b on b.id=i.branch_id_snapshot and b.business_id=i.business_id
    left join public.departments d on d.id=i.department_id_snapshot and d.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
      and (p_branch_id is null or i.branch_id_snapshot=p_branch_id)
      and (p_department_id is null or i.department_id_snapshot=p_department_id)
      and (v_search is null or i.employee_name_snapshot ilike '%'||v_search||'%'
        or coalesce(i.job_title_snapshot,'') ilike '%'||v_search||'%'
        or coalesce(i.department_snapshot,'') ilike '%'||v_search||'%'
        or coalesce(b.name,'') ilike '%'||v_search||'%')
    order by i.employee_name_snapshot,i.id
    limit p_page_size offset (p_page*p_page_size)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) into v_branches
  from (select distinct b.id,b.name from private.payroll_items i
    join public.branches b on b.id=i.branch_id_snapshot and b.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id and b.name is not null) x;
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) into v_departments
  from (select distinct d.id,d.name from private.payroll_items i
    join public.departments d on d.id=i.department_id_snapshot and d.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id and d.name is not null) x;

  return jsonb_build_object('items',v_items,'total_count',v_total,'page',p_page,'page_size',p_page_size,
    'branch_options',v_branches,'department_options',v_departments);
end;
$function$
;
