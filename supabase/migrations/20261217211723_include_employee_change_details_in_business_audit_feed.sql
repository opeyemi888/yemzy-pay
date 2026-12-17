create or replace function public.get_business_audit_trail(p_business_id uuid,p_limit integer default 50,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'security.audit_trails',1);
 if p_limit is null or p_limit<1 or p_limit>100 or p_offset is null or p_offset<0 then
  raise exception 'Invalid audit history pagination' using errcode='22023';
 end if;
 with events as (
  select a.id event_id,'business'::text event_source,a.action,a.entity_type,a.entity_id,a.actor_user_id,a.reason,a.created_at,
   jsonb_build_object('before',a.before_data,'after',a.after_data) details
  from private.business_platform_audit_log a where a.business_id=p_business_id
  union all
  select a.id,'financial'::text,a.operation,'business_transaction'::text,a.transaction_id,a.actor_user_id,a.reason,a.created_at,
   jsonb_build_object('before',a.before_record,'after',a.after_record) details
  from private.business_financial_audit_log a where a.business_id=p_business_id
  union all
  select a.id,'payroll'::text,a.action,'payroll_run'::text,a.payroll_run_id,a.actor_user_id,a.reason,a.created_at,
   jsonb_build_object('reason',a.reason) details
  from private.payroll_audit_log a where a.business_id=p_business_id
  union all
  select a.id,'bank_details'::text,a.operation,'employee_bank_details'::text,a.employee_id,a.actor_user_id,null::text,a.created_at,
   jsonb_build_object('account_number_last4',a.account_number_last4,'encryption_key_version',a.encryption_key_version) details
  from private.bank_details_audit_log a where a.business_id=p_business_id
  union all
  select a.id,'employee_record'::text,a.action,'employee'::text,a.employee_id,a.actor_user_id,null::text,a.created_at,
   jsonb_build_object('before',a.before_data,'after',a.after_data) details
  from private.employee_record_audit_log a where a.business_id=p_business_id
  union all
  select a.id,'employee_salary'::text,a.event_type,'employee'::text,a.employee_id,a.actor_user_id,null::text,a.created_at,
   jsonb_build_object('old_salary_kobo',a.old_salary_kobo,'new_salary_kobo',a.new_salary_kobo,'old_pay_frequency',a.old_pay_frequency,'new_pay_frequency',a.new_pay_frequency) details
  from private.employee_salary_history a where a.business_id=p_business_id
  union all
  select a.id,'employee_lifecycle'::text,a.event_type,'employee'::text,a.employee_id,a.created_by,null::text,a.created_at,
   a.details
  from private.employee_lifecycle_events a where a.business_id=p_business_id
  union all
  select a.id,'bulk_employee_import'::text,a.action,'bulk_employee_import'::text,a.batch_id,a.actor_user_id,null::text,a.created_at,
   a.details
  from private.bulk_employee_import_audit_log a where a.business_id=p_business_id
 )
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.event_id desc),'[]'::jsonb)
 into v_result from (select * from events order by created_at desc,event_id desc limit p_limit offset p_offset) x;
 return v_result;
end;
$function$;
revoke all on function public.get_business_audit_trail(uuid,integer,integer) from public,anon;
grant execute on function public.get_business_audit_trail(uuid,integer,integer) to authenticated;