ALTER TABLE private.payroll_items
 ADD COLUMN IF NOT EXISTS fixed_salary_snapshot_kobo bigint,
 ADD COLUMN IF NOT EXISTS fixed_salary_snapshot_source text;

UPDATE private.payroll_items i
SET fixed_salary_snapshot_kobo=coalesce((
 SELECT h.new_salary_kobo FROM private.employee_salary_history h
 WHERE h.business_id=i.business_id AND h.employee_id=i.employee_id
  AND h.created_at<=i.created_at AND h.new_salary_kobo IS NOT NULL
 ORDER BY h.created_at DESC,h.id DESC LIMIT 1
),i.base_salary_kobo),
fixed_salary_snapshot_source=CASE WHEN EXISTS(
 SELECT 1 FROM private.employee_salary_history h
 WHERE h.business_id=i.business_id AND h.employee_id=i.employee_id
  AND h.created_at<=i.created_at AND h.new_salary_kobo IS NOT NULL
) THEN 'salary_history' ELSE 'legacy_base_salary_assumed' END
WHERE i.fixed_salary_snapshot_kobo IS NULL;

ALTER TABLE private.payroll_items
 ALTER COLUMN fixed_salary_snapshot_kobo SET NOT NULL,
 ALTER COLUMN fixed_salary_snapshot_source SET NOT NULL;
ALTER TABLE private.payroll_items
 ADD CONSTRAINT payroll_items_fixed_salary_snapshot_nonnegative CHECK (fixed_salary_snapshot_kobo>=0),
 ADD CONSTRAINT payroll_items_fixed_salary_snapshot_source_check
 CHECK (fixed_salary_snapshot_source = ANY (ARRAY['employee_record','salary_history','legacy_base_salary_assumed']));

COMMENT ON COLUMN private.payroll_items.fixed_salary_snapshot_kobo IS 'Immutable employee Fixed Salary at payroll-item creation; base_salary_kobo may be adjusted for this payroll only.';
COMMENT ON COLUMN private.payroll_items.fixed_salary_snapshot_source IS 'Indicates whether the immutable Fixed Salary snapshot came from the employee record, salary history, or a legacy base-salary assumption.';

CREATE OR REPLACE FUNCTION private.snapshot_employee_fixed_salary_for_payroll_item()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 SELECT e.salary_kobo INTO NEW.fixed_salary_snapshot_kobo
 FROM public.employees e
 WHERE e.business_id=NEW.business_id AND e.id=NEW.employee_id;
 IF NEW.fixed_salary_snapshot_kobo IS NULL THEN
  NEW.fixed_salary_snapshot_kobo:=NEW.base_salary_kobo;
  NEW.fixed_salary_snapshot_source:='legacy_base_salary_assumed';
 ELSE
  NEW.fixed_salary_snapshot_source:='employee_record';
 END IF;
 RETURN NEW;
END;
$function$
;
DROP TRIGGER IF EXISTS snapshot_employee_fixed_salary_for_payroll_item ON private.payroll_items;
CREATE TRIGGER snapshot_employee_fixed_salary_for_payroll_item BEFORE INSERT ON private.payroll_items
FOR EACH ROW EXECUTE FUNCTION private.snapshot_employee_fixed_salary_for_payroll_item();

CREATE OR REPLACE FUNCTION private.prevent_payroll_item_snapshot_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF NEW.fixed_salary_snapshot_kobo IS DISTINCT FROM OLD.fixed_salary_snapshot_kobo
  OR NEW.fixed_salary_snapshot_source IS DISTINCT FROM OLD.fixed_salary_snapshot_source
  OR NEW.bank_account_last4_snapshot IS DISTINCT FROM OLD.bank_account_last4_snapshot
  OR NEW.bank_details_updated_at_snapshot IS DISTINCT FROM OLD.bank_details_updated_at_snapshot
  OR NEW.bank_details_key_version_snapshot IS DISTINCT FROM OLD.bank_details_key_version_snapshot THEN
  RAISE EXCEPTION 'Payroll creation snapshots are immutable. Create a new payroll item or a controlled correction instead.'
   USING errcode='55000';
 END IF;
 RETURN NEW;
END;
$function$
;
DROP TRIGGER IF EXISTS payroll_item_snapshots_immutable ON private.payroll_items;
CREATE TRIGGER payroll_item_snapshots_immutable BEFORE UPDATE OF fixed_salary_snapshot_kobo,fixed_salary_snapshot_source,
 bank_account_last4_snapshot,bank_details_updated_at_snapshot,bank_details_key_version_snapshot
 ON private.payroll_items FOR EACH ROW EXECUTE FUNCTION private.prevent_payroll_item_snapshot_mutation();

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
        'bank_details_snapshot_status',CASE
          WHEN i.bank_details_updated_at_snapshot IS NULL THEN
            CASE WHEN EXISTS(SELECT 1 FROM public.employee_bank_details bd
              WHERE bd.business_id=i.business_id AND bd.employee_id=i.employee_id)
              THEN 'not_snapshotted' ELSE 'not_available' END
          WHEN NOT EXISTS(SELECT 1 FROM public.employee_bank_details bd
            WHERE bd.business_id=i.business_id AND bd.employee_id=i.employee_id) THEN 'missing'
          WHEN EXISTS(SELECT 1 FROM public.employee_bank_details bd
            WHERE bd.business_id=i.business_id AND bd.employee_id=i.employee_id
              AND (bd.updated_at IS DISTINCT FROM i.bank_details_updated_at_snapshot OR bd.account_number_last4 IS DISTINCT FROM i.bank_account_last4_snapshot OR bd.encryption_key_version IS DISTINCT FROM i.bank_details_key_version_snapshot)) THEN 'changed'
          ELSE 'unchanged' END,
        'pay_frequency',i.pay_frequency_snapshot,'base_salary_kobo',i.base_salary_kobo,
        'fixed_salary_snapshot_kobo',i.fixed_salary_snapshot_kobo,
        'fixed_salary_snapshot_source',i.fixed_salary_snapshot_source,
        'current_fixed_salary_kobo',(SELECT e.salary_kobo FROM public.employees e
          WHERE e.business_id=i.business_id AND e.id=i.employee_id),
        'fixed_salary_changed_since_snapshot',coalesce((SELECT e.salary_kobo IS DISTINCT FROM i.fixed_salary_snapshot_kobo
          FROM public.employees e WHERE e.business_id=i.business_id AND e.id=i.employee_id),false),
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
