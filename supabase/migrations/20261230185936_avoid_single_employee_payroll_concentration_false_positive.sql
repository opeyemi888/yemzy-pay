create or replace function public.get_payment_security_events(p_business_id uuid,p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Only the business owner can view Risk & Security' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (
  select e.* from (
   select id,event_type,actor_user_id,subject_user_id,metadata,created_at from private.payment_security_audit_log where business_id=p_business_id
   union all select id,event as event_type,actor_user_id,null::uuid,metadata,created_at from private.business_security_audit_log where business_id=p_business_id
   union all select id,'employee_bank_details_'||operation,actor_user_id,null::uuid,jsonb_build_object('employee_id',employee_id,'account_number_last4',account_number_last4),created_at from private.bank_details_audit_log where business_id=p_business_id
   union all select id,'payroll_'||action,actor_user_id,null::uuid,jsonb_build_object('payroll_run_id',payroll_run_id,'after_data',after_data,'reason',reason),created_at from private.payroll_audit_log where business_id=p_business_id
   union all select id,action,actor_user_id,null::uuid,jsonb_build_object('entity_type',entity_type,'entity_id',entity_id,'before_data',before_data,'after_data',after_data,'reason',reason),created_at from private.business_platform_audit_log where business_id=p_business_id
   union all select (array_agg(f.id order by f.created_at desc))[1],'review_repeated_payment_failures',null::uuid,null::uuid,
    jsonb_build_object('employee_name',i.employee_name_snapshot,'failure_count',count(*),'review_note','Multiple failed attempts were recorded for this employee. Verify the bank/provider result before retrying.'),max(f.created_at)
    from private.payroll_payment_failures f join private.payroll_items i on i.id=f.payroll_item_id and i.business_id=f.business_id
    where f.business_id=p_business_id and f.created_at>=now()-interval '24 hours' group by f.payroll_item_id,i.employee_name_snapshot having count(*)>=2
   union all select i.id,'review_high_payroll_concentration',null::uuid,null::uuid,
    jsonb_build_object('employee_name',i.employee_name_snapshot,'share_percent',round(i.net_pay_kobo::numeric/nullif(r.total_obligation_kobo,0)*100,1),
     'review_note','One employee represents more than 60% of a multi-employee payroll total. Review the amount and beneficiary before payment.'),r.updated_at
    from private.payroll_items i join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    where i.business_id=p_business_id and r.status in ('approved','processing','partially_paid') and r.total_obligation_kobo>0
     and i.net_pay_kobo::numeric/r.total_obligation_kobo>0.60
     and (select count(*) from private.payroll_items ix where ix.business_id=r.business_id and ix.payroll_run_id=r.id)>1
  ) e order by e.created_at desc limit greatest(1,least(coalesce(p_limit,50),100))
 ) x),'[]'::jsonb);
end; $$;