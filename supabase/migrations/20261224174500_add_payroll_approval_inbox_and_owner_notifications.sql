-- Owner approvals inbox and reliable per-submission owner notifications.
create or replace function private.notify_payroll_run_event()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare
 v_owner uuid; v_business_name text; v_event_id uuid;
begin
 if tg_op<>'UPDATE' or old.status is not distinct from new.status or new.is_sandbox then return new; end if;
 select bm.user_id into v_owner from public.business_members bm
 where bm.business_id=new.business_id and bm.role='owner' order by bm.created_at limit 1;
 select b.name into v_business_name from public.businesses b where b.id=new.business_id;
 if v_owner is null then return new; end if;
 if new.status='pending_approval' then
  select s.id into v_event_id from public.payroll_run_approval_steps s
  where s.business_id=new.business_id and s.payroll_run_id=new.id
   and s.approval_round=new.approval_round
  order by s.stage_order desc,s.created_at desc limit 1;
  if v_event_id is null then v_event_id:=new.id; end if;
  perform private.create_user_notification(
   v_owner,new.business_id,'payroll_submitted','Payroll approval required',
   'A payroll draft for '||coalesce(v_business_name,'your business')||' has been submitted for your review.',
   jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end),
   'payroll_audit',v_event_id
  );
 elsif new.status='approved' then
  perform private.create_user_notification(
   v_owner,new.business_id,'payroll_approved','Payroll approved',
   'A payroll run for '||coalesce(v_business_name,'your business')||' was approved.',
   jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end),
   'payroll_audit',new.id
  );
 elsif new.status='processing' then
  perform private.create_user_notification(
   v_owner,new.business_id,'payroll_released','Payroll released',
   'A payroll run for '||coalesce(v_business_name,'your business')||' was released for payment recording.',
   jsonb_build_object('payroll_run_id',new.id,'status',new.status,'period_start',new.period_start,'period_end',new.period_end),
   'payroll_audit',new.id
  );
 end if;
 return new;
end;
$function$;

drop trigger if exists notify_payroll_run_events on private.payroll_runs;
create trigger notify_payroll_run_events after update of status on private.payroll_runs
for each row execute function private.notify_payroll_run_event();
revoke all on function private.notify_payroll_run_event() from public,anon,authenticated,service_role;

create or replace function public.get_payroll_approval_inbox(p_business_id uuid,p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_owner uuid; v_items jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select user_id into v_owner from public.business_members
 where business_id=p_business_id and role='owner' order by created_at limit 1;
 if v_owner is null or v_owner<>v_user then
  raise exception 'Only the business owner can view the payroll approval inbox' using errcode='42501';
 end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null)
    or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
  raise exception 'Payroll viewing and salary viewing permissions are required' using errcode='42501';
 end if;
 if p_limit is null or p_limit<1 or p_limit>100 then
  raise exception 'Approval inbox page size must be between 1 and 100' using errcode='22023';
 end if;
 perform private.assert_payroll_business_verified(p_business_id);
 select coalesce(jsonb_agg(x.item order by x.submitted_at desc),'[]'::jsonb)
 into v_items
 from (
  select jsonb_build_object(
    'payroll_run_id',r.id,
    'period_start',r.period_start,
    'period_end',r.period_end,
    'total_obligation_kobo',r.total_obligation_kobo,
    'submitted_at',r.submitted_at,
    'submitted_by',r.created_by,
    'submitted_by_name',coalesce(nullif(btrim(p.full_name),''),'Team member'),
    'employee_count',(select count(*) from private.payroll_items i where i.business_id=r.business_id and i.payroll_run_id=r.id),
    'version',r.version,
    'approval_round',r.approval_round
  ) as item,r.submitted_at
  from private.payroll_runs r
  join public.payroll_run_approval_steps s
   on s.business_id=r.business_id and s.payroll_run_id=r.id
   and s.approval_round=r.approval_round and s.status='pending'
   and s.assigned_user_id=v_owner
  left join public.profiles p on p.id=r.created_by
  where r.business_id=p_business_id and r.status='pending_approval' and not r.is_sandbox
  order by r.submitted_at desc
  limit p_limit
 ) x;
 return v_items;
end;
$function$;

revoke all on function public.get_payroll_approval_inbox(uuid,integer) from public,anon;
grant execute on function public.get_payroll_approval_inbox(uuid,integer) to authenticated;
