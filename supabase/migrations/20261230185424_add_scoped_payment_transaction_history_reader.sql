create or replace function public.get_payment_transactions(p_business_id uuid,p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 if not (public.is_business_owner(p_business_id) or private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null)
  or private.user_has_business_permission(p_business_id,v_user,'payroll.record_payment',null,null)) then
  raise exception 'You do not have permission to view payment activity' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (
  select t.* from (
   select p.id,p.payroll_run_id,p.payroll_item_id,i.employee_name_snapshot,p.amount_kobo,p.payment_method,p.payment_reference,
    p.payment_date as event_date,'recorded'::text as status,null::text as reason,p.created_at
   from private.payroll_payments p join private.payroll_items i on i.id=p.payroll_item_id and i.business_id=p.business_id
   where p.business_id=p_business_id
   union all
   select f.id,f.payroll_run_id,f.payroll_item_id,i.employee_name_snapshot,f.attempted_amount_kobo,f.payment_method,
    f.payment_reference,f.attempt_date,'failed'::text as status,f.failure_reason,f.created_at
   from private.payroll_payment_failures f join private.payroll_items i on i.id=f.payroll_item_id and i.business_id=f.business_id
   where f.business_id=p_business_id
  ) t order by t.created_at desc limit greatest(1,least(coalesce(p_limit,100),200))
 ) x),'[]'::jsonb);
end; $$;
revoke all on function public.get_payment_transactions(uuid,integer) from public,anon;
grant execute on function public.get_payment_transactions(uuid,integer) to authenticated;