create or replace function private.notify_payroll_run_event()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
 v_owner uuid; v_business_name text; v_submitter_name text; v_event_id uuid;
begin
 if tg_op<>'UPDATE' or old.status is not distinct from new.status or new.is_sandbox then return new; end if;
 select bm.user_id into v_owner from public.business_members bm
 where bm.business_id=new.business_id and bm.role='owner' order by bm.created_at limit 1;
 select b.name into v_business_name from public.businesses b where b.id=new.business_id;
 select nullif(btrim(p.full_name),'') into v_submitter_name from public.profiles p where p.id=new.updated_by;
 if v_owner is null then return new; end if;
 if new.status='pending_approval' then
  select s.id into v_event_id from public.payroll_run_approval_steps s
  where s.business_id=new.business_id and s.payroll_run_id=new.id and s.approval_round=new.approval_round
  order by s.stage_order desc,s.created_at desc limit 1;
  if v_event_id is null then v_event_id:=new.id; end if;
  perform private.create_user_notification(v_owner,new.business_id,'payroll_submitted','Payroll approval required',
   coalesce(v_submitter_name,'A team member')||' submitted a payroll draft for '||coalesce(v_business_name,'your business')||' for your review.',
   jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end,'submitted_by',new.updated_by),
   'payroll_audit',v_event_id);
 elsif new.status='approved' then
  perform private.create_user_notification(v_owner,new.business_id,'payroll_approved','Payroll approved',
   'A payroll run for '||coalesce(v_business_name,'your business')||' was approved.',
   jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end),
   'payroll_audit',new.id);
 elsif new.status='processing' then
  perform private.create_user_notification(v_owner,new.business_id,'payroll_released','Payroll released',
   'A payroll run for '||coalesce(v_business_name,'your business')||' was released for payment recording.',
   jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end),
   'payroll_audit',new.id);
 end if;
 return new;
end;
$function$;
revoke all on function private.notify_payroll_run_event() from public,anon,authenticated,service_role;