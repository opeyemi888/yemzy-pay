-- Payroll V1: owner-only approval, with rejected submissions returned to an editable draft.
-- Existing approval-step and audit records are retained; no payroll rows are deleted.

create or replace function public.submit_payroll_for_approval(
  p_business_id uuid,
  p_payroll_run_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_owner uuid;
  v_run private.payroll_runs%rowtype;
  v_step_id uuid;
begin
  perform private.assert_payroll_business_verified(p_business_id);

  if v_user is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  if not private.user_has_business_permission(p_business_id,v_user,'payroll.submit',null,null) then
    raise exception 'Not authorised to submit payroll' using errcode='42501';
  end if;

  select bm.user_id into v_owner
  from public.business_members bm
  where bm.business_id=p_business_id and bm.role='owner'
  order by bm.created_at
  limit 1;

  if v_owner is null then
    raise exception 'This business has no active owner for payroll approval' using errcode='55000';
  end if;

  select * into v_run
  from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id
  for update;

  if not found or v_run.status<>'draft' then
    raise exception 'Only an editable payroll draft can be submitted' using errcode='55000';
  end if;

  if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then
    return jsonb_build_object(
      'payroll_run_id',p_payroll_run_id,
      'status','draft',
      'message','Your current plan no longer supports this payroll draft. Review the employee selection and submit again.'
    );
  end if;

  perform private.assert_business_entitlement(p_business_id,'payroll.approval_workflows',1);

  if v_run.is_sandbox then
    raise exception 'Development preview drafts cannot be submitted for real payroll approval' using errcode='42501';
  end if;

  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    raise exception 'Business verification is required' using errcode='42501';
  end if;

  -- V1 policy: the business owner is the sole approver, regardless of custom team roles.
  -- The existing approval-step ledger is reused; configurable multi-stage workflows
  -- are not allowed to bypass the owner's final decision.
  insert into public.payroll_run_approval_steps(
    business_id,payroll_run_id,stage_id,stage_order,approval_round,status,assigned_user_id,required_approvals
  ) values(
    p_business_id,p_payroll_run_id,null,1,v_run.approval_round,'pending',v_owner,1
  ) returning id into v_step_id;

  update private.payroll_runs
  set approval_workflow_id_snapshot=null,
      approval_allow_self_approval_snapshot=true,
      status='pending_approval',
      submitted_at=now(),
      reviewed_at=null,
      reviewed_by=null,
      review_note=null,
      updated_by=v_user,
      updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id;

  insert into private.payroll_audit_log(
    business_id,payroll_run_id,actor_user_id,action,after_data
  ) values(
    p_business_id,p_payroll_run_id,v_user,'submitted',
    jsonb_build_object(
      'approval_step_id',v_step_id,
      'approval_stage_count',1,
      'approver_user_id',v_owner,
      'approval_round',v_run.approval_round,
      'submitted_by',v_user
    )
  );

  return jsonb_build_object(
    'payroll_run_id',p_payroll_run_id,
    'status','pending_approval',
    'approval_stage_count',1,
    'approver_user_id',v_owner
  );
end;
$function$;

create or replace function public.review_payroll(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_decision text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_owner uuid;
  v_run private.payroll_runs%rowtype;
  v_step public.payroll_run_approval_steps%rowtype;
begin
  perform private.assert_payroll_business_verified(p_business_id);

  if v_user is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  if p_decision is null or p_decision not in ('approve','reject') then
    raise exception 'Decision must be approve or reject' using errcode='22023';
  end if;

  if p_decision='reject' and char_length(btrim(coalesce(p_reason,'')))<10 then
    raise exception 'Please provide a rejection reason of at least 10 characters' using errcode='22023';
  end if;

  select bm.user_id into v_owner
  from public.business_members bm
  where bm.business_id=p_business_id and bm.role='owner'
  order by bm.created_at
  limit 1;

  if v_owner is null or v_owner<>v_user then
    raise exception 'Only the business owner can approve or reject payroll' using errcode='42501';
  end if;

  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    raise exception 'Business verification is required before reviewing payroll' using errcode='42501';
  end if;

  select * into v_run
  from private.payroll_runs
  where id=p_payroll_run_id and business_id=p_business_id
  for update;

  if not found or v_run.status<>'pending_approval' or v_run.is_sandbox then
    raise exception 'This payroll is not awaiting a live owner decision' using errcode='55000';
  end if;

  if p_decision='approve' then
    if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then
      return jsonb_build_object(
        'payroll_run_id',p_payroll_run_id,
        'status','draft',
        'message','Your current plan no longer supports this payroll. It was returned to Draft for review.'
      );
    end if;
    perform private.assert_business_entitlement(p_business_id,'payroll.approval_workflows',1);
    perform private.assert_subscription_current_for_payroll(p_business_id);
  end if;

  select * into v_step
  from public.payroll_run_approval_steps
  where business_id=p_business_id
    and payroll_run_id=p_payroll_run_id
    and approval_round=v_run.approval_round
    and status='pending'
  order by stage_order
  limit 1
  for update;

  if not found or v_step.assigned_user_id is distinct from v_owner then
    raise exception 'The owner approval request is missing or no longer assigned correctly' using errcode='55000';
  end if;

  insert into public.payroll_run_approval_decisions(
    business_id,payroll_run_id,approval_step_id,approver_user_id,decision,reason
  ) values(
    p_business_id,p_payroll_run_id,v_step.id,v_user,p_decision,nullif(btrim(p_reason),'')
  );

  if p_decision='reject' then
    update public.payroll_run_approval_steps
    set status='rejected',decided_by=v_user,decided_at=now(),decision_note=btrim(p_reason)
    where id=v_step.id;

    -- Return to Draft so the preparer can correct and resubmit.
    -- The rejected approval step and decision remain permanently recorded.
    update private.payroll_runs
    set status='draft',
        approval_round=approval_round+1,
        reviewed_at=now(),
        reviewed_by=v_user,
        review_note=btrim(p_reason),
        updated_by=v_user,
        updated_at=now(),
        version=version+1
    where id=p_payroll_run_id and business_id=p_business_id;

    insert into private.payroll_audit_log(
      business_id,payroll_run_id,actor_user_id,action,reason,after_data
    ) values(
      p_business_id,p_payroll_run_id,v_user,'rejected',btrim(p_reason),
      jsonb_build_object(
        'approval_step_id',v_step.id,
        'approval_round',v_run.approval_round,
        'returned_to_draft',true,
        'submitted_by',v_run.created_by
      )
    );

    if v_run.created_by is not null and v_run.created_by<>v_owner then
      perform private.create_user_notification(
        v_run.created_by,p_business_id,'payroll_rejected',
        'Payroll returned for changes',
        'The business owner returned your payroll for changes. Reason: '||btrim(p_reason),
        jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft','decision','rejected','reason',btrim(p_reason)),
        'payroll_audit',v_step.id
      );
    end if;

    return jsonb_build_object(
      'payroll_run_id',p_payroll_run_id,
      'status','draft',
      'decision','rejected',
      'message','Payroll returned to Draft. The preparer can make corrections and resubmit.'
    );
  end if;

  update public.payroll_run_approval_steps
  set status='approved',decided_by=v_user,decided_at=now(),decision_note=null
  where id=v_step.id;

  update private.payroll_runs
  set status='approved',
      reviewed_at=now(),
      reviewed_by=v_user,
      review_note=null,
      updated_by=v_user,
      updated_at=now(),
      version=version+1
  where id=p_payroll_run_id and business_id=p_business_id;

  insert into private.payroll_audit_log(
    business_id,payroll_run_id,actor_user_id,action,after_data
  ) values(
    p_business_id,payroll_run_id,v_user,'approved',
    jsonb_build_object(
      'approval_step_id',v_step.id,
      'approval_round',v_run.approval_round,
      'approved_by',v_user,
      'submitted_by',v_run.created_by,
      'status','approved'
    )
  );

  if v_run.created_by is not null and v_run.created_by<>v_owner then
    perform private.create_user_notification(
      v_run.created_by,p_business_id,'payroll_approved',
      'Payroll approved',
      'The business owner approved the payroll you submitted.',
      jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','approved','decision','approved'),
      'payroll_audit',v_step.id
    );
  end if;

  return jsonb_build_object(
    'payroll_run_id',p_payroll_run_id,
    'status','approved',
    'decision','approved',
    'message','Payroll approved and locked for ordinary editing.'
  );
end;
$function$;

revoke all on function public.submit_payroll_for_approval(uuid,uuid) from public,anon;
revoke all on function public.review_payroll(uuid,uuid,text,text) from public,anon;
grant execute on function public.submit_payroll_for_approval(uuid,uuid) to authenticated;
grant execute on function public.review_payroll(uuid,uuid,text,text) to authenticated;
