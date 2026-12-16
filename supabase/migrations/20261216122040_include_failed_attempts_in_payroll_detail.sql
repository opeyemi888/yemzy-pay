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
    'payments',coalesce((select jsonb_agg(to_jsonb(p) order by p.payment_date desc,p.created_at desc) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb),
    'payment_failures',coalesce((select jsonb_agg(to_jsonb(f) order by f.attempt_date desc,f.created_at desc) from private.payroll_payment_failures f where f.payroll_item_id=i.id),'[]'::jsonb)
  ) order by i.employee_name_snapshot) from private.payroll_items i where i.payroll_run_id=r.id),'[]'::jsonb),
  'audit',coalesce((select jsonb_agg(jsonb_build_object('action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id) order by a.created_at desc) from private.payroll_audit_log a where a.payroll_run_id=r.id),'[]'::jsonb)
 ) into v_result from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id;
 if v_result is null then raise exception 'Payroll record not found' using errcode='P0002'; end if;
 return v_result;
end; $function$
;
revoke all on function public.get_payroll_run_detail(uuid,uuid) from public,anon;
grant execute on function public.get_payroll_run_detail(uuid,uuid) to authenticated;
