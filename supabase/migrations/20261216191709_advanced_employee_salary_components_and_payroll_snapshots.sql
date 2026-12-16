insert into public.access_permissions(permission_key,category,description)
values ('salary.components.manage','Salary','Manage effective-dated employee salary components and recurring allowances or deductions.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

alter table private.payroll_items add column if not exists compensation_components_snapshot jsonb not null default '[]'::jsonb;

create table if not exists private.employee_compensation_components (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  employee_id uuid not null,
  component_name text not null check (char_length(btrim(component_name)) between 2 and 100),
  component_type text not null check (component_type in ('earning','deduction')),
  calculation_type text not null check (calculation_type in ('fixed','percentage')),
  amount_kobo bigint,
  rate_basis_points integer,
  is_prorated boolean not null default true,
  is_recurring boolean not null default true,
  is_taxable boolean not null default false,
  effective_from date not null,
  effective_to date,
  status text not null default 'active' check (status in ('active','archived')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_compensation_employee_business_fk foreign key(employee_id,business_id) references public.employees(id,business_id) on delete restrict,
  constraint employee_compensation_dates_check check (effective_to is null or effective_to>=effective_from),
  constraint employee_compensation_calculation_check check (
    (calculation_type='fixed' and amount_kobo is not null and amount_kobo between 0 and 1000000000000 and rate_basis_points is null)
    or (calculation_type='percentage' and amount_kobo is null and rate_basis_points between 1 and 10000)
  )
);
create index if not exists employee_compensation_components_effective_idx on private.employee_compensation_components(business_id,employee_id,status,effective_from,effective_to);
alter table private.employee_compensation_components enable row level security;
revoke all on private.employee_compensation_components from public,anon,authenticated;

create or replace function public.upsert_employee_compensation_component(
 p_business_id uuid,p_employee_id uuid,p_component_name text,p_component_type text,p_calculation_type text,
 p_amount_kobo bigint,p_rate_basis_points integer,p_is_prorated boolean,p_is_recurring boolean,p_is_taxable boolean,
 p_effective_from date,p_effective_to date default null,p_component_id uuid default null
)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_id uuid; v_before jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_component_name is null or char_length(btrim(p_component_name)) not between 2 and 100 then raise exception 'Component name must contain 2 to 100 characters' using errcode='22023'; end if;
 if p_component_type not in ('earning','deduction') or p_calculation_type not in ('fixed','percentage') then raise exception 'Invalid compensation component type' using errcode='22023'; end if;
 if p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from) then raise exception 'Invalid component effective dates' using errcode='22023'; end if;
 if p_calculation_type='fixed' and (p_amount_kobo is null or p_amount_kobo<0 or p_amount_kobo>1000000000000 or p_rate_basis_points is not null) then raise exception 'Fixed components require a valid kobo amount only' using errcode='22023'; end if;
 if p_calculation_type='percentage' and (p_amount_kobo is not null or p_rate_basis_points is null or p_rate_basis_points<1 or p_rate_basis_points>10000) then raise exception 'Percentage components require a rate from 1 to 10000 basis points only' using errcode='22023'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null for update;
 if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id)
   and not private.user_has_business_permission(p_business_id,v_actor,'salary.components.manage',v_branch,v_department)
   and not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',v_branch,v_department) then
   raise exception 'Salary component management permission required' using errcode='42501';
 end if;
 if p_component_id is null then
  insert into private.employee_compensation_components(business_id,employee_id,component_name,component_type,calculation_type,amount_kobo,rate_basis_points,is_prorated,is_recurring,is_taxable,effective_from,effective_to,created_by)
  values(p_business_id,p_employee_id,btrim(p_component_name),p_component_type,p_calculation_type,p_amount_kobo,p_rate_basis_points,coalesce(p_is_prorated,true),coalesce(p_is_recurring,true),coalesce(p_is_taxable,false),p_effective_from,p_effective_to,v_actor)
  returning id into v_id;
 else
  select jsonb_build_object('component_name',component_name,'component_type',component_type,'calculation_type',calculation_type,'amount_kobo',amount_kobo,'rate_basis_points',rate_basis_points,'effective_from',effective_from,'effective_to',effective_to)
  into v_before from private.employee_compensation_components where id=p_component_id and business_id=p_business_id and employee_id=p_employee_id and status='active' for update;
  if v_before is null then raise exception 'Active compensation component not found' using errcode='P0002'; end if;
  update private.employee_compensation_components set component_name=btrim(p_component_name),component_type=p_component_type,calculation_type=p_calculation_type,
   amount_kobo=p_amount_kobo,rate_basis_points=p_rate_basis_points,is_prorated=coalesce(p_is_prorated,true),is_recurring=coalesce(p_is_recurring,true),
   is_taxable=coalesce(p_is_taxable,false),effective_from=p_effective_from,effective_to=p_effective_to,updated_at=now()
  where id=p_component_id and business_id=p_business_id and employee_id=p_employee_id returning id into v_id;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
 values(p_business_id,v_actor,case when p_component_id is null then 'salary.component_created' else 'salary.component_updated' end,
  'employee_compensation_component',v_id,v_before,jsonb_build_object('employee_id',p_employee_id,'component_name',btrim(p_component_name),'component_type',p_component_type,
  'calculation_type',p_calculation_type,'amount_kobo',p_amount_kobo,'rate_basis_points',p_rate_basis_points,'effective_from',p_effective_from,'effective_to',p_effective_to));
 return v_id;
end;
$function$;

create or replace function public.list_employee_compensation_components(p_business_id uuid,p_employee_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id;
 if not found then raise exception 'Employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'salary.view',v_branch,v_department) then raise exception 'Salary visibility permission required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'component_name',component_name,'component_type',component_type,'calculation_type',calculation_type,
  'amount_kobo',amount_kobo,'rate_basis_points',rate_basis_points,'is_prorated',is_prorated,'is_recurring',is_recurring,'is_taxable',is_taxable,
  'effective_from',effective_from,'effective_to',effective_to,'status',status,'created_at',created_at,'updated_at',updated_at)
  order by effective_from desc,created_at desc),'[]'::jsonb)
 into v_result from private.employee_compensation_components where business_id=p_business_id and employee_id=p_employee_id;
 return v_result;
end;
$function$;

create or replace function public.archive_employee_compensation_component(p_business_id uuid,p_employee_id uuid,p_component_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id;
 if not found then raise exception 'Employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id)
   and not private.user_has_business_permission(p_business_id,v_actor,'salary.components.manage',v_branch,v_department)
   and not private.user_has_business_permission(p_business_id,v_actor,'salary.manage',v_branch,v_department) then
   raise exception 'Salary component management permission required' using errcode='42501';
 end if;
 update private.employee_compensation_components set status='archived',updated_at=now()
 where id=p_component_id and business_id=p_business_id and employee_id=p_employee_id and status='active';
 get diagnostics v_rows=row_count;
 if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason)
  values(p_business_id,v_actor,'salary.component_archived','employee_compensation_component',p_component_id,btrim(p_reason)); end if;
 return v_rows=1;
end;
$function$;

create or replace function private.apply_employee_compensation_to_payroll_item()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_period_start date; v_period_end date; v_allowances bigint:=0; v_deductions bigint:=0; v_snapshot jsonb:='[]'::jsonb; v_gross bigint;
begin
 select coalesce(new.pay_period_start_snapshot,r.period_start),coalesce(new.pay_period_end_snapshot,r.period_end) into v_period_start,v_period_end
 from private.payroll_runs r where r.id=new.payroll_run_id and r.business_id=new.business_id;
 if v_period_start is null or v_period_end is null or v_period_end<v_period_start then return new; end if;
 with applicable as (
  select c.*,case when c.calculation_type='fixed' then c.amount_kobo::numeric else round(new.base_salary_kobo::numeric*c.rate_basis_points::numeric/10000) end raw_amount,
   greatest(0,least(v_period_end,coalesce(c.effective_to,v_period_end))-greatest(v_period_start,c.effective_from)+1) applicable_days,
   (v_period_end-v_period_start+1) period_days
  from private.employee_compensation_components c where c.business_id=new.business_id and c.employee_id=new.employee_id and c.status='active' and c.is_recurring
   and c.effective_from<=v_period_end and coalesce(c.effective_to,'infinity'::date)>=v_period_start
 ), calculated as (
  select a.*,case when a.is_prorated then round(a.raw_amount*a.applicable_days::numeric/nullif(a.period_days,0))::bigint else a.raw_amount::bigint end applied_amount
  from applicable a
 )
 select coalesce(sum(applied_amount) filter(where component_type='earning'),0)::bigint,
  coalesce(sum(applied_amount) filter(where component_type='deduction'),0)::bigint,
  coalesce(jsonb_agg(jsonb_build_object('component_id',id,'name',component_name,'type',component_type,'calculation_type',calculation_type,
   'applied_amount_kobo',applied_amount,'is_taxable',is_taxable,'is_prorated',is_prorated,'effective_from',effective_from,'effective_to',effective_to)
   order by component_type,component_name),'[]'::jsonb)
 into v_allowances,v_deductions,v_snapshot from calculated;
 new.allowances_kobo:=coalesce(new.allowances_kobo,0)+v_allowances;
 new.deductions_kobo:=coalesce(new.deductions_kobo,0)+v_deductions;
 v_gross:=new.base_salary_kobo+new.allowances_kobo;
 if new.deductions_kobo>v_gross then raise exception 'Recurring salary deductions exceed gross pay for employee %',new.employee_id using errcode='22023'; end if;
 new.net_pay_kobo:=v_gross-new.deductions_kobo;
 new.compensation_components_snapshot:=v_snapshot;
 return new;
end;
$function$;

drop trigger if exists apply_employee_compensation_to_payroll_item on private.payroll_items;
create trigger apply_employee_compensation_to_payroll_item before insert on private.payroll_items
for each row execute function private.apply_employee_compensation_to_payroll_item();

revoke all on function public.upsert_employee_compensation_component(uuid,uuid,text,text,text,bigint,integer,boolean,boolean,boolean,date,date,uuid) from public,anon;
revoke all on function public.list_employee_compensation_components(uuid,uuid) from public,anon;
revoke all on function public.archive_employee_compensation_component(uuid,uuid,uuid,text) from public,anon;
grant execute on function public.upsert_employee_compensation_component(uuid,uuid,text,text,text,bigint,integer,boolean,boolean,boolean,date,date,uuid) to authenticated;
grant execute on function public.list_employee_compensation_components(uuid,uuid) to authenticated;
grant execute on function public.archive_employee_compensation_component(uuid,uuid,uuid,text) to authenticated;
