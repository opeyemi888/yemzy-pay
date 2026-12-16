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

revoke all on function public.update_payroll_draft_item_amounts(uuid,uuid,uuid,bigint,bigint,bigint) from public,anon;
grant execute on function public.update_payroll_draft_item_amounts(uuid,uuid,uuid,bigint,bigint,bigint) to authenticated;
