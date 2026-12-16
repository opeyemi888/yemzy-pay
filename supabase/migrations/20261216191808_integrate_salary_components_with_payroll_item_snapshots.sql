create or replace function private.apply_employee_compensation_to_payroll_item()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_period_start date; v_period_end date; v_allowances bigint:=0; v_deductions bigint:=0; v_snapshot jsonb:='[]'::jsonb; v_gross bigint; v_has_components boolean;
begin
 select coalesce(new.pay_period_start_snapshot,r.period_start),coalesce(new.pay_period_end_snapshot,r.period_end) into v_period_start,v_period_end
 from private.payroll_runs r where r.id=new.payroll_run_id and r.business_id=new.business_id;
 if v_period_start is null or v_period_end is null or v_period_end<v_period_start then return new; end if;
 select exists(select 1 from private.employee_compensation_components c where c.business_id=new.business_id and c.employee_id=new.employee_id and c.status='active' and c.is_recurring
  and c.effective_from<=v_period_end and coalesce(c.effective_to,'infinity'::date)>=v_period_start) into v_has_components;
 if not v_has_components then return new; end if;
 begin perform private.assert_business_entitlement(new.business_id,'payroll.salary_structures',null);
 exception when insufficient_privilege then return new; end;
 with applicable as (
  select c.*,case when c.calculation_type='fixed' then c.amount_kobo::numeric else round(new.base_salary_kobo::numeric*c.rate_basis_points::numeric/10000) end raw_amount,
   greatest(0,least(v_period_end,coalesce(c.effective_to,v_period_end))-greatest(v_period_start,c.effective_from)+1) applicable_days,
   (v_period_end-v_period_start+1) period_days
  from private.employee_compensation_components c where c.business_id=new.business_id and c.employee_id=new.employee_id and c.status='active' and c.is_recurring
   and c.effective_from<=v_period_end and coalesce(c.effective_to,'infinity'::date)>=v_period_start
 ), calculated as (
  select a.*,case when a.is_prorated then round(a.raw_amount*a.applicable_days::numeric/nullif(a.period_days,0))::bigint else a.raw_amount::bigint end applied_amount from applicable a
 )
 select coalesce(sum(applied_amount) filter(where component_type='earning'),0)::bigint,
  coalesce(sum(applied_amount) filter(where component_type='deduction'),0)::bigint,
  coalesce(jsonb_agg(jsonb_build_object('component_id',id,'name',component_name,'type',component_type,'calculation_type',calculation_type,
   'amount_kobo',amount_kobo,'rate_basis_points',rate_basis_points,'applied_amount_kobo',applied_amount,'is_taxable',is_taxable,'is_prorated',is_prorated,
   'applicable_days',applicable_days,'period_days',period_days,'effective_from',effective_from,'effective_to',effective_to)
   order by component_type,component_name),'[]'::jsonb)
 into v_allowances,v_deductions,v_snapshot from calculated;
 new.allowances_kobo:=coalesce(new.allowances_kobo,0)+v_allowances;
 new.deductions_kobo:=coalesce(new.deductions_kobo,0)+v_deductions;
 v_gross:=new.base_salary_kobo+new.allowances_kobo;
 if new.deductions_kobo>v_gross then raise exception 'Recurring salary deductions exceed gross pay for employee %',new.employee_id using errcode='22023'; end if;
 new.net_pay_kobo:=v_gross-new.deductions_kobo; new.compensation_components_snapshot:=v_snapshot;
 return new;
end;
$function$;

create or replace function public.upsert_employee_compensation_component(p_business_id uuid,p_employee_id uuid,p_component_name text,p_component_type text,p_calculation_type text,
 p_amount_kobo bigint,p_rate_basis_points integer,p_is_prorated boolean,p_is_recurring boolean,p_is_taxable boolean,p_effective_from date,p_effective_to date default null,p_component_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_id uuid; v_before jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'payroll.salary_structures',null);
 if p_component_name is null or char_length(btrim(p_component_name)) not between 2 and 100 then raise exception 'Component name must contain 2 to 100 characters' using errcode='22023'; end if;
 if p_component_type not in ('earning','deduction') or p_calculation_type not in ('fixed','percentage') then raise exception 'Invalid compensation component type' using errcode='22023'; end if;
 if p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from) then raise exception 'Invalid component effective dates' using errcode='22023'; end if;
 if p_calculation_type='fixed' and (p_amount_kobo is null or p_amount_kobo<0 or p_amount_kobo>1000000000000 or p_rate_basis_points is not null) then raise exception 'Fixed components require a valid kobo amount only' using errcode='22023'; end if;
 if p_calculation_type='percentage' and (p_amount_kobo is not null or p_rate_basis_points is null or p_rate_basis_points<1 or p_rate_basis_points>10000) then raise exception 'Percentage components require a rate from 1 to 10000 basis points only' using errcode='22023'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null for update;
 if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'salary.components.manage',v_branch,v_department)
   and not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',v_branch,v_department) then raise exception 'Salary component management permission required' using errcode='42501'; end if;
 if p_component_id is null then
  insert into private.employee_compensation_components(business_id,employee_id,component_name,component_type,calculation_type,amount_kobo,rate_basis_points,is_prorated,is_recurring,is_taxable,effective_from,effective_to,created_by)
  values(p_business_id,p_employee_id,btrim(p_component_name),p_component_type,p_calculation_type,p_amount_kobo,p_rate_basis_points,coalesce(p_is_prorated,true),coalesce(p_is_recurring,true),coalesce(p_is_taxable,false),p_effective_from,p_effective_to,v_actor) returning id into v_id;
 else
  select jsonb_build_object('component_name',component_name,'component_type',component_type,'calculation_type',calculation_type,'amount_kobo',amount_kobo,'rate_basis_points',rate_basis_points,'effective_from',effective_from,'effective_to',effective_to)
  into v_before from private.employee_compensation_components where id=p_component_id and business_id=p_business_id and employee_id=p_employee_id and status='active' for update;
  if v_before is null then raise exception 'Active compensation component not found' using errcode='P0002'; end if;
  update private.employee_compensation_components set component_name=btrim(p_component_name),component_type=p_component_type,calculation_type=p_calculation_type,amount_kobo=p_amount_kobo,
   rate_basis_points=p_rate_basis_points,is_prorated=coalesce(p_is_prorated,true),is_recurring=coalesce(p_is_recurring,true),is_taxable=coalesce(p_is_taxable,false),
   effective_from=p_effective_from,effective_to=p_effective_to,updated_at=now() where id=p_component_id and business_id=p_business_id and employee_id=p_employee_id returning id into v_id;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
 values(p_business_id,v_actor,case when p_component_id is null then 'salary.component_created' else 'salary.component_updated' end,'employee_compensation_component',v_id,v_before,
  jsonb_build_object('employee_id',p_employee_id,'component_name',btrim(p_component_name),'component_type',p_component_type,'calculation_type',p_calculation_type,'amount_kobo',p_amount_kobo,
   'rate_basis_points',p_rate_basis_points,'effective_from',p_effective_from,'effective_to',p_effective_to));
 return v_id;
end;
$function$;

create or replace function public.update_payroll_draft_item_amounts(p_business_id uuid,p_payroll_run_id uuid,p_payroll_item_id uuid,p_base_salary_kobo bigint,p_allowances_kobo bigint,p_deductions_kobo bigint)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_run private.payroll_runs%rowtype; v_before jsonb; v_after jsonb; v_snapshot jsonb;
 v_old_earnings bigint:=0; v_old_deductions bigint:=0; v_new_earnings bigint:=0; v_new_deductions bigint:=0; v_allowances bigint; v_deductions bigint; v_net bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.edit_amounts',null,null) then raise exception 'Only the business owner can edit payroll salary details' using errcode='42501'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'draft' then raise exception 'Only a draft payroll can be edited' using errcode='55000'; end if;
 if p_base_salary_kobo is null or p_allowances_kobo is null or p_deductions_kobo is null or p_base_salary_kobo<0 or p_allowances_kobo<0 or p_deductions_kobo<0 then
  raise exception 'Salary, allowances and deductions must be zero or greater' using errcode='22023'; end if;
 select compensation_components_snapshot into v_snapshot from private.payroll_items where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id for update;
 if v_snapshot is null then raise exception 'Payroll employee record not found' using errcode='P0002'; end if;
 select coalesce(sum((x->>'applied_amount_kobo')::bigint) filter(where x->>'type'='earning'),0),coalesce(sum((x->>'applied_amount_kobo')::bigint) filter(where x->>'type'='deduction'),0)
 into v_old_earnings,v_old_deductions from jsonb_array_elements(v_snapshot) x;
 select coalesce(sum(case when x->>'calculation_type'='fixed' then (x->>'applied_amount_kobo')::bigint
  when coalesce((x->>'is_prorated')::boolean,false) then round(p_base_salary_kobo::numeric*(x->>'rate_basis_points')::numeric/10000*(x->>'applicable_days')::numeric/nullif((x->>'period_days')::numeric,0))::bigint
  else round(p_base_salary_kobo::numeric*(x->>'rate_basis_points')::numeric/10000)::bigint end) filter(where x->>'type'='earning'),0),
 coalesce(sum(case when x->>'calculation_type'='fixed' then (x->>'applied_amount_kobo')::bigint
  when coalesce((x->>'is_prorated')::boolean,false) then round(p_base_salary_kobo::numeric*(x->>'rate_basis_points')::numeric/10000*(x->>'applicable_days')::numeric/nullif((x->>'period_days')::numeric,0))::bigint
  else round(p_base_salary_kobo::numeric*(x->>'rate_basis_points')::numeric/10000)::bigint end) filter(where x->>'type'='deduction'),0)
 into v_new_earnings,v_new_deductions from jsonb_array_elements(v_snapshot) x;
 v_allowances:=p_allowances_kobo+v_new_earnings-v_old_earnings; v_deductions:=p_deductions_kobo+v_new_deductions-v_old_deductions;
 if v_allowances<0 or v_deductions<0 then raise exception 'Manual adjustments cannot become negative after salary components are recalculated' using errcode='22023'; end if;
 v_net:=p_base_salary_kobo+v_allowances-v_deductions;
 if v_net<0 then raise exception 'Deductions cannot exceed salary plus allowances' using errcode='22023'; end if;
 select jsonb_build_object('base_salary_kobo',base_salary_kobo,'allowances_kobo',allowances_kobo,'deductions_kobo',deductions_kobo,'net_pay_kobo',net_pay_kobo)
 into v_before from private.payroll_items where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id;
 update private.payroll_items set base_salary_kobo=p_base_salary_kobo,allowances_kobo=v_allowances,deductions_kobo=v_deductions,net_pay_kobo=v_net,updated_at=now()
 where id=p_payroll_item_id and payroll_run_id=p_payroll_run_id and business_id=p_business_id
 returning jsonb_build_object('base_salary_kobo',base_salary_kobo,'allowances_kobo',allowances_kobo,'deductions_kobo',deductions_kobo,'net_pay_kobo',net_pay_kobo) into v_after;
 update private.payroll_runs set total_obligation_kobo=(select coalesce(sum(net_pay_kobo),0) from private.payroll_items where payroll_run_id=p_payroll_run_id),updated_by=v_user,updated_at=now() where id=p_payroll_run_id;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,before_data,after_data) values(p_business_id,p_payroll_run_id,v_user,'item_updated',v_before,v_after);
 return v_after;
end;
$function$;

create or replace function public.get_payroll_run_detail(p_business_id uuid,p_payroll_run_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
  raise exception 'Not authorised to view salary details' using errcode='42501'; end if;
 select jsonb_build_object('run',to_jsonb(r),'items',coalesce((select jsonb_agg(jsonb_build_object(
  'id',i.id,'employee_id',i.employee_id,'employee_name',i.employee_name_snapshot,'job_title',i.job_title_snapshot,'department',i.department_snapshot,
  'pay_frequency',i.pay_frequency_snapshot,'base_salary_kobo',i.base_salary_kobo,'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,
  'net_pay_kobo',i.net_pay_kobo,'compensation_components',i.compensation_components_snapshot,'amount_paid_kobo',i.amount_paid_kobo,'payment_status',i.payment_status,
  'payday_date',i.payday_date_snapshot,'payday_time',i.payday_time_snapshot,'payday_timezone',i.payday_timezone_snapshot,
  'pay_period_start',coalesce(i.pay_period_start_snapshot,r.period_start),'pay_period_end',coalesce(i.pay_period_end_snapshot,r.period_end),
  'payments',coalesce((select jsonb_agg(to_jsonb(p) order by p.payment_date desc,p.created_at desc) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb),
  'payment_failures',coalesce((select jsonb_agg(to_jsonb(f) order by f.attempt_date desc,f.created_at desc) from private.payroll_payment_failures f where f.payroll_item_id=i.id),'[]'::jsonb)
 ) order by i.employee_name_snapshot) from private.payroll_items i where i.payroll_run_id=r.id),'[]'::jsonb),
 'audit',coalesce((select jsonb_agg(jsonb_build_object('action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id) order by a.created_at desc) from private.payroll_audit_log a where a.payroll_run_id=r.id),'[]'::jsonb))
 into v_result from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id;
 if v_result is null then raise exception 'Payroll record not found' using errcode='P0002'; end if;
 return v_result;
end;
$function$;
