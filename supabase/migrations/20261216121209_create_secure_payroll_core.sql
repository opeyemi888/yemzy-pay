create schema if not exists private;

create table if not exists private.payroll_runs (id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  period_start date not null,
  period_end date not null,
  status text default 'draft'::text not null,
  is_sandbox boolean default false not null,
  total_obligation_kobo bigint default 0 not null,
  created_by uuid not null,
  updated_by uuid,
  submitted_at timestamp with time zone,
  reviewed_at timestamp with time zone,
  reviewed_by uuid,
  review_note text,
  executed_at timestamp with time zone,
  created_at timestamp with time zone default now() not null,
  updated_at timestamp with time zone default now() not null,
  pay_frequency text default 'monthly'::text not null,
  custom_interval_value integer,
  custom_interval_unit text,
  constraint payroll_runs_business_id_fkey FOREIGN KEY (business_id) REFERENCES public.businesses(id) ON DELETE RESTRICT,
  constraint payroll_runs_business_id_id_key UNIQUE (business_id, id),
  constraint payroll_runs_check CHECK (period_end >= period_start),
  constraint payroll_runs_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id),
  constraint payroll_runs_custom_frequency_check CHECK (pay_frequency = 'custom'::text AND custom_interval_value IS NOT NULL AND (custom_interval_unit = ANY (ARRAY['hours'::text, 'days'::text, 'weeks'::text, 'months'::text, 'years'::text])) OR pay_frequency <> 'custom'::text AND custom_interval_value IS NULL AND custom_interval_unit IS NULL),
  constraint payroll_runs_pay_frequency_check CHECK (pay_frequency = ANY (ARRAY['daily'::text, 'weekly'::text, 'monthly'::text, 'quarterly'::text, 'custom'::text])),
  constraint payroll_runs_pkey PRIMARY KEY (id),
  constraint payroll_runs_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES auth.users(id),
  constraint payroll_runs_status_check CHECK (status = ANY (ARRAY['draft'::text, 'pending_approval'::text, 'approved'::text, 'processing'::text, 'partially_paid'::text, 'paid'::text, 'rejected'::text, 'cancelled'::text])),
  constraint payroll_runs_total_obligation_kobo_check CHECK (total_obligation_kobo >= 0),
  constraint payroll_runs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES auth.users(id));

create table if not exists private.payroll_items (id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  payroll_run_id uuid not null,
  employee_id uuid not null,
  employee_name_snapshot text not null,
  job_title_snapshot text,
  department_snapshot text,
  pay_frequency_snapshot text not null,
  base_salary_kobo bigint not null,
  allowances_kobo bigint default 0 not null,
  deductions_kobo bigint default 0 not null,
  net_pay_kobo bigint not null,
  amount_paid_kobo bigint default 0 not null,
  payment_status text default 'unpaid'::text not null,
  created_at timestamp with time zone default now() not null,
  updated_at timestamp with time zone default now() not null,
  constraint payroll_items_allowances_kobo_check CHECK (allowances_kobo >= 0),
  constraint payroll_items_amount_paid_kobo_check CHECK (amount_paid_kobo >= 0),
  constraint payroll_items_base_salary_kobo_check CHECK (base_salary_kobo >= 0),
  constraint payroll_items_business_id_payroll_run_id_fkey FOREIGN KEY (business_id, payroll_run_id) REFERENCES private.payroll_runs(business_id, id) ON DELETE RESTRICT,
  constraint payroll_items_check CHECK (net_pay_kobo = (base_salary_kobo + allowances_kobo - deductions_kobo)),
  constraint payroll_items_check1 CHECK (amount_paid_kobo <= net_pay_kobo),
  constraint payroll_items_deductions_kobo_check CHECK (deductions_kobo >= 0),
  constraint payroll_items_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.employees(id) ON DELETE RESTRICT,
  constraint payroll_items_net_pay_kobo_check CHECK (net_pay_kobo >= 0),
  constraint payroll_items_payment_status_check CHECK (payment_status = ANY (ARRAY['unpaid'::text, 'partial'::text, 'paid'::text, 'failed'::text])),
  constraint payroll_items_payroll_run_id_employee_id_key UNIQUE (payroll_run_id, employee_id),
  constraint payroll_items_pkey PRIMARY KEY (id));

create table if not exists private.payroll_payments (id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  payroll_run_id uuid not null,
  payroll_item_id uuid not null,
  amount_kobo bigint not null,
  payment_method text not null,
  payment_reference text,
  payment_date date default CURRENT_DATE not null,
  notes text,
  idempotency_key text not null,
  recorded_by uuid not null,
  created_at timestamp with time zone default now() not null,
  constraint payroll_payments_amount_kobo_check CHECK (amount_kobo > 0),
  constraint payroll_payments_business_id_idempotency_key_key UNIQUE (business_id, idempotency_key),
  constraint payroll_payments_business_id_payroll_run_id_fkey FOREIGN KEY (business_id, payroll_run_id) REFERENCES private.payroll_runs(business_id, id) ON DELETE RESTRICT,
  constraint payroll_payments_payment_method_check CHECK (payment_method = ANY (ARRAY['bank_transfer'::text, 'cash'::text, 'card'::text, 'other'::text])),
  constraint payroll_payments_payroll_item_id_fkey FOREIGN KEY (payroll_item_id) REFERENCES private.payroll_items(id) ON DELETE RESTRICT,
  constraint payroll_payments_pkey PRIMARY KEY (id),
  constraint payroll_payments_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES auth.users(id));

create table if not exists private.payroll_audit_log (id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  payroll_run_id uuid not null,
  actor_user_id uuid,
  action text not null,
  before_data jsonb,
  after_data jsonb,
  reason text,
  created_at timestamp with time zone default clock_timestamp() not null,
  constraint payroll_audit_log_action_check CHECK (action = ANY (ARRAY['created'::text, 'item_updated'::text, 'submitted'::text, 'approved'::text, 'rejected'::text, 'released_for_payment'::text, 'payment_recorded'::text, 'cancelled'::text])),
  constraint payroll_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES auth.users(id),
  constraint payroll_audit_log_business_id_fkey FOREIGN KEY (business_id) REFERENCES public.businesses(id) ON DELETE RESTRICT,
  constraint payroll_audit_log_payroll_run_id_fkey FOREIGN KEY (payroll_run_id) REFERENCES private.payroll_runs(id) ON DELETE RESTRICT,
  constraint payroll_audit_log_pkey PRIMARY KEY (id));

CREATE INDEX payroll_audit_run_idx ON private.payroll_audit_log USING btree (business_id, payroll_run_id, created_at DESC);

CREATE INDEX payroll_items_employee_idx ON private.payroll_items USING btree (business_id, employee_id);

CREATE INDEX payroll_items_run_idx ON private.payroll_items USING btree (business_id, payroll_run_id);

CREATE INDEX payroll_payments_run_idx ON private.payroll_payments USING btree (business_id, payroll_run_id, payment_date DESC);

CREATE INDEX payroll_runs_business_period_idx ON private.payroll_runs USING btree (business_id, period_start DESC, created_at DESC);

alter table private.payroll_audit_log enable row level security;

alter table private.payroll_items enable row level security;

alter table private.payroll_payments enable row level security;

alter table private.payroll_runs enable row level security;

revoke all on private.payroll_runs, private.payroll_items, private.payroll_payments, private.payroll_audit_log from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.cancel_payroll_draft(p_business_id uuid, p_payroll_run_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to cancel payroll' using errcode='42501'; end if;
 if length(btrim(coalesce(p_reason,'')))<10 then raise exception 'Please provide a cancellation reason of at least 10 characters' using errcode='22023'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status not in ('draft','rejected') then raise exception 'Only draft or rejected payroll can be cancelled' using errcode='55000'; end if;
 update private.payroll_runs set status='cancelled',updated_by=v_user,updated_at=now() where id=p_payroll_run_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,reason)
 values(p_business_id,p_payroll_run_id,v_user,'cancelled',btrim(p_reason));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','cancelled');
end; $function$


CREATE OR REPLACE FUNCTION public.create_payroll_draft(p_business_id uuid, p_period_start date, p_period_end date, p_pay_frequency text DEFAULT 'monthly'::text, p_custom_interval_value integer DEFAULT NULL::integer, p_custom_interval_unit text DEFAULT NULL::text, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_sandbox boolean := false;
  v_run_id uuid;
  v_selected_count integer;
  v_total bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid business and payroll period are required' using errcode='22023';
  end if;
  if p_pay_frequency not in ('daily','weekly','monthly','quarterly','custom') then
    raise exception 'Invalid payroll frequency' using errcode='22023';
  end if;
  if p_pay_frequency='custom' then
    if p_custom_interval_value is null or p_custom_interval_value<1 or p_custom_interval_value>17520
       or p_custom_interval_unit not in ('hours','days','weeks','months','years') then
      raise exception 'A valid custom payroll interval is required' using errcode='22023';
    end if;
  elsif p_custom_interval_value is not null or p_custom_interval_unit is not null then
    raise exception 'Custom interval values are only valid for custom payroll frequency' using errcode='22023';
  end if;
  select bm.role into v_role from public.business_members bm
   where bm.business_id=p_business_id and bm.user_id=v_user;
  if coalesce(v_role,'') <> 'owner' then
    raise exception 'Only the business owner can prepare payroll until team salary permissions are configured' using errcode='42501';
  end if;
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    if coalesce(public.is_dev_payroll_preview(p_business_id),false) then
      v_sandbox := true;
    else
      raise exception 'Business verification is required before payroll can be prepared' using errcode='42501';
    end if;
  end if;
  if p_employee_ids is not null and cardinality(p_employee_ids)=0 then
    raise exception 'Select at least one employee' using errcode='22023';
  end if;
  select count(*) into v_selected_count
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids));
  if v_selected_count=0 then raise exception 'No eligible active employees match this payroll frequency' using errcode='22023'; end if;
  if p_employee_ids is not null and v_selected_count <> cardinality(p_employee_ids) then
    raise exception 'One or more selected employees are inactive, archived, or use a different pay frequency' using errcode='22023';
  end if;

  insert into private.payroll_runs(
    business_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,p_period_start,p_period_end,p_pay_frequency,p_custom_interval_value,p_custom_interval_unit,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,
    department_snapshot,pay_frequency_snapshot,base_salary_kobo,net_pay_kobo
  )
  select p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,e.salary_kobo,e.salary_kobo
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids));

  select coalesce(sum(net_pay_kobo),0) into v_total from private.payroll_items where payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total where id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',jsonb_build_object('employee_count',v_selected_count,'total_obligation_kobo',v_total,'sandbox',v_sandbox,'pay_frequency',p_pay_frequency));
  return v_run_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.get_payroll_history(p_business_id uuid, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to view payroll history' using errcode='42501'; end if;
 if p_limit<1 or p_limit>100 or p_offset<0 then raise exception 'Invalid history pagination' using errcode='22023'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'period_start',r.period_start,'period_end',r.period_end,'status',r.status,'total_obligation_kobo',r.total_obligation_kobo,'created_at',r.created_at,'is_sandbox',r.is_sandbox) order by r.created_at desc)
 from (select * from private.payroll_runs where business_id=p_business_id order by created_at desc limit p_limit offset p_offset) r),'[]'::jsonb);
end; $function$


CREATE OR REPLACE FUNCTION public.get_payroll_run_detail(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to view salary details' using errcode='42501'; end if;
 select jsonb_build_object(
  'run',to_jsonb(r),
  'items',coalesce((select jsonb_agg(jsonb_build_object(
    'id',i.id,'employee_id',i.employee_id,'employee_name',i.employee_name_snapshot,
    'job_title',i.job_title_snapshot,'department',i.department_snapshot,'pay_frequency',i.pay_frequency_snapshot,
    'base_salary_kobo',i.base_salary_kobo,'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,
    'net_pay_kobo',i.net_pay_kobo,'amount_paid_kobo',i.amount_paid_kobo,'payment_status',i.payment_status,
    'payments',coalesce((select jsonb_agg(to_jsonb(p) order by p.payment_date desc,p.created_at desc) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb)
  ) order by i.employee_name_snapshot) from private.payroll_items i where i.payroll_run_id=r.id),'[]'::jsonb),
  'audit',coalesce((select jsonb_agg(jsonb_build_object('action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id) order by a.created_at desc) from private.payroll_audit_log a where a.payroll_run_id=r.id),'[]'::jsonb)
 ) into v_result from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id;
 if v_result is null then raise exception 'Payroll record not found' using errcode='P0002'; end if;
 return v_result;
end; $function$


CREATE OR REPLACE FUNCTION public.get_payroll_workspace(p_business_id uuid, p_period_start date DEFAULT (date_trunc('month'::text, (CURRENT_DATE)::timestamp with time zone))::date, p_period_end date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to view payroll' using errcode='42501'; end if;
 select jsonb_build_object(
  'summary',jsonb_build_object(
   'total_obligation_kobo',coalesce(sum(r.total_obligation_kobo),0),
   'total_paid_kobo',coalesce((select sum(i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox),0),
   'total_outstanding_kobo',coalesce((select sum(i.net_pay_kobo-i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox),0),
   'employees_included',coalesce((select count(*) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox),0)
  ),
  'runs',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'period_start',x.period_start,'period_end',x.period_end,'status',x.status,'total_obligation_kobo',x.total_obligation_kobo,'is_sandbox',x.is_sandbox,'created_at',x.created_at) order by x.created_at desc) from private.payroll_runs x where x.business_id=p_business_id and x.period_start>=p_period_start and x.period_end<=p_period_end),'[]'::jsonb),
  'trend',coalesce((select jsonb_agg(jsonb_build_object('month',m,'obligation_kobo',ob,'paid_kobo',pd) order by m) from (
    select date_trunc('month',x.period_start)::date m,sum(x.total_obligation_kobo) ob,
      sum((select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i where i.payroll_run_id=x.id)) pd
    from private.payroll_runs x where x.business_id=p_business_id and x.status in ('processing','partially_paid','paid') and not x.is_sandbox
    group by 1 order by 1 desc limit 12
  ) t),'[]'::jsonb)
 ) into v_result
 from private.payroll_runs r
 where r.business_id=p_business_id and r.period_start>=p_period_start and r.period_end<=p_period_end and not r.is_sandbox;
 return coalesce(v_result,jsonb_build_object('summary',jsonb_build_object('total_obligation_kobo',0,'total_paid_kobo',0,'total_outstanding_kobo',0,'employees_included',0),'runs','[]'::jsonb,'trend','[]'::jsonb));
end; $function$


CREATE OR REPLACE FUNCTION public.record_payroll_payment(p_business_id uuid, p_payroll_run_id uuid, p_payroll_item_id uuid, p_amount_kobo bigint, p_payment_method text, p_payment_date date, p_idempotency_key text, p_payment_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
 v_item private.payroll_items%rowtype; v_payment_id uuid; v_new_paid bigint; v_new_status text; v_run_status text;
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
   select jsonb_build_object('duplicate',true,'payment_id',id,'amount_kobo',amount_kobo) into v_run_status
   from private.payroll_payments where business_id=p_business_id and idempotency_key=p_idempotency_key;
   return v_run_status::jsonb;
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


CREATE OR REPLACE FUNCTION public.release_payroll_for_payment(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to release payroll' using errcode='42501'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'approved' or v_run.is_sandbox then
   raise exception 'Only approved live payroll can be released for payment' using errcode='55000';
 end if;
 update private.payroll_runs set status='processing',executed_at=now(),updated_by=v_user,updated_at=now()
  where id=p_payroll_run_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action)
 values(p_business_id,p_payroll_run_id,v_user,'released_for_payment');
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','processing',
   'message','Payroll released for manual payment recording. No funds were transferred by YEMZY PAY.');
end; $function$


CREATE OR REPLACE FUNCTION public.review_payroll(p_business_id uuid, p_payroll_run_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Only an owner or admin can review payroll' using errcode='42501'; end if;
 if p_decision not in ('approve','reject') then raise exception 'Decision must be approve or reject' using errcode='22023'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'pending_approval' or v_run.is_sandbox then
   raise exception 'This payroll is not awaiting a live review' using errcode='55000';
 end if;
 if p_decision='reject' and length(btrim(coalesce(p_reason,'')))<10 then
   raise exception 'Please provide a rejection reason of at least 10 characters' using errcode='22023';
 end if;
 update private.payroll_runs set status=case when p_decision='approve' then 'approved' else 'rejected' end,
   reviewed_at=now(),reviewed_by=v_user,review_note=nullif(btrim(p_reason),''),updated_by=v_user,updated_at=now()
 where id=p_payroll_run_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,reason)
 values(p_business_id,p_payroll_run_id,v_user,case when p_decision='approve' then 'approved' else 'rejected' end,nullif(btrim(p_reason),''));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status',case when p_decision='approve' then 'approved' else 'rejected' end);
end; $function$


CREATE OR REPLACE FUNCTION public.submit_payroll_for_approval(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role, '') <> 'owner' then raise exception 'Not authorised to submit payroll' using errcode='42501'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'draft' then raise exception 'Only a draft payroll can be submitted' using errcode='55000'; end if;
 if v_run.is_sandbox then raise exception 'Development preview drafts cannot be submitted for real payroll approval' using errcode='42501'; end if;
 if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then
   raise exception 'Business verification is required' using errcode='42501';
 end if;
 update private.payroll_runs set status='pending_approval',submitted_at=now(),updated_by=v_user,updated_at=now()
  where id=p_payroll_run_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action)
 values(p_business_id,p_payroll_run_id,v_user,'submitted');
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','pending_approval');
end; $function$


CREATE OR REPLACE FUNCTION public.update_payroll_draft_item(p_business_id uuid, p_payroll_run_id uuid, p_payroll_item_id uuid, p_allowances_kobo bigint, p_deductions_kobo bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_run private.payroll_runs%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_net bigint;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
  if coalesce(v_role, '') <> 'owner' then raise exception 'Payroll editing is not permitted' using errcode='42501'; end if;
  select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
  if not found or v_run.status <> 'draft' then raise exception 'Only a draft payroll can be edited' using errcode='55000'; end if;
  if p_allowances_kobo is null or p_deductions_kobo is null or p_allowances_kobo<0 or p_deductions_kobo<0 then
    raise exception 'Allowances and deductions must be zero or greater' using errcode='22023';
  end if;
  select jsonb_build_object('allowances_kobo',allowances_kobo,'deductions_kobo',deductions_kobo,'net_pay_kobo',net_pay_kobo)
    into v_before from private.payroll_items where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id for update;
  if v_before is null then raise exception 'Payroll employee record not found' using errcode='P0002'; end if;
  select base_salary_kobo+p_allowances_kobo-p_deductions_kobo into v_net
    from private.payroll_items where id=p_payroll_item_id;
  if v_net<0 then raise exception 'Deductions cannot exceed salary plus allowances' using errcode='22023'; end if;
  update private.payroll_items set allowances_kobo=p_allowances_kobo,deductions_kobo=p_deductions_kobo,
    net_pay_kobo=v_net,updated_at=now()
   where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id
   returning jsonb_build_object('allowances_kobo',allowances_kobo,'deductions_kobo',deductions_kobo,'net_pay_kobo',net_pay_kobo)
   into v_after;
  update private.payroll_runs set total_obligation_kobo=(select coalesce(sum(net_pay_kobo),0) from private.payroll_items where payroll_run_id=p_payroll_run_id),
    updated_by=v_user,updated_at=now() where id=p_payroll_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data)
  values(p_business_id,p_payroll_run_id,v_user,'item_updated',v_before,v_after);
  return v_after;
end;
$function$


CREATE OR REPLACE FUNCTION public.update_payroll_draft_item_amounts(p_business_id uuid, p_payroll_run_id uuid, p_payroll_item_id uuid, p_base_salary_kobo bigint, p_allowances_kobo bigint, p_deductions_kobo bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_role text; v_run private.payroll_runs%rowtype;
 v_before jsonb; v_after jsonb; v_net bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if coalesce(v_role,'') <> 'owner' then raise exception 'Only the business owner can edit payroll salary details' using errcode='42501'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'draft' then raise exception 'Only a draft payroll can be edited' using errcode='55000'; end if;
 if p_base_salary_kobo is null or p_allowances_kobo is null or p_deductions_kobo is null
   or p_base_salary_kobo<0 or p_allowances_kobo<0 or p_deductions_kobo<0 then
   raise exception 'Salary, allowances and deductions must be zero or greater' using errcode='22023';
 end if;
 v_net:=p_base_salary_kobo+p_allowances_kobo-p_deductions_kobo;
 if v_net<0 then raise exception 'Deductions cannot exceed salary plus allowances' using errcode='22023'; end if;
 select jsonb_build_object('base_salary_kobo',base_salary_kobo,'allowances_kobo',allowances_kobo,
   'deductions_kobo',deductions_kobo,'net_pay_kobo',net_pay_kobo)
 into v_before from private.payroll_items
 where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id for update;
 if v_before is null then raise exception 'Payroll employee record not found' using errcode='P0002'; end if;
 update private.payroll_items set base_salary_kobo=p_base_salary_kobo,allowances_kobo=p_allowances_kobo,
   deductions_kobo=p_deductions_kobo,net_pay_kobo=v_net,updated_at=now()
 where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id
 returning jsonb_build_object('base_salary_kobo',base_salary_kobo,'allowances_kobo',allowances_kobo,
   'deductions_kobo',deductions_kobo,'net_pay_kobo',net_pay_kobo) into v_after;
 update private.payroll_runs set total_obligation_kobo=(select coalesce(sum(net_pay_kobo),0)
   from private.payroll_items where payroll_run_id=p_payroll_run_id),updated_by=v_user,updated_at=now()
 where id=p_payroll_run_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'item_updated',v_before,v_after);
 return v_after;
end;
$function$


revoke all on function cancel_payroll_draft(uuid,uuid,text) from public, anon;
grant execute on function cancel_payroll_draft(uuid,uuid,text) to authenticated;

revoke all on function create_payroll_draft(uuid,date,date,text,integer,text,uuid[]) from public, anon;
grant execute on function create_payroll_draft(uuid,date,date,text,integer,text,uuid[]) to authenticated;

revoke all on function get_payroll_history(uuid,integer,integer) from public, anon;
grant execute on function get_payroll_history(uuid,integer,integer) to authenticated;

revoke all on function get_payroll_run_detail(uuid,uuid) from public, anon;
grant execute on function get_payroll_run_detail(uuid,uuid) to authenticated;

revoke all on function get_payroll_workspace(uuid,date,date) from public, anon;
grant execute on function get_payroll_workspace(uuid,date,date) to authenticated;

revoke all on function record_payroll_payment(uuid,uuid,uuid,bigint,text,date,text,text,text) from public, anon;
grant execute on function record_payroll_payment(uuid,uuid,uuid,bigint,text,date,text,text,text) to authenticated;

revoke all on function release_payroll_for_payment(uuid,uuid) from public, anon;
grant execute on function release_payroll_for_payment(uuid,uuid) to authenticated;

revoke all on function review_payroll(uuid,uuid,text,text) from public, anon;
grant execute on function review_payroll(uuid,uuid,text,text) to authenticated;

revoke all on function submit_payroll_for_approval(uuid,uuid) from public, anon;
grant execute on function submit_payroll_for_approval(uuid,uuid) to authenticated;

revoke all on function update_payroll_draft_item(uuid,uuid,uuid,bigint,bigint) from public, anon;
grant execute on function update_payroll_draft_item(uuid,uuid,uuid,bigint,bigint) to authenticated;

revoke all on function update_payroll_draft_item_amounts(uuid,uuid,uuid,bigint,bigint,bigint) from public, anon;
grant execute on function update_payroll_draft_item_amounts(uuid,uuid,uuid,bigint,bigint,bigint) to authenticated;