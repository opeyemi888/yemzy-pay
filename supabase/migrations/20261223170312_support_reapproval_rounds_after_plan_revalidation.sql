alter table private.payroll_runs
  add column if not exists approval_round integer not null default 1;
alter table public.payroll_run_approval_steps
  add column if not exists approval_round integer not null default 1;

do $constraints$
begin
  if not exists(select 1 from pg_constraint where conrelid='private.payroll_runs'::regclass and conname='payroll_runs_approval_round_positive_check') then
    alter table private.payroll_runs add constraint payroll_runs_approval_round_positive_check check(approval_round>=1);
  end if;
  if not exists(select 1 from pg_constraint where conrelid='public.payroll_run_approval_steps'::regclass and conname='payroll_run_approval_steps_round_positive_check') then
    alter table public.payroll_run_approval_steps add constraint payroll_run_approval_steps_round_positive_check check(approval_round>=1);
  end if;
end;
$constraints$;

alter table public.payroll_run_approval_steps
  drop constraint if exists payroll_run_approval_steps_payroll_run_id_stage_order_key;
alter table public.payroll_run_approval_steps
  add constraint payroll_run_approval_steps_run_stage_round_key
  unique(payroll_run_id,stage_order,approval_round);

create index if not exists payroll_run_approval_steps_current_round_idx
  on public.payroll_run_approval_steps(business_id,payroll_run_id,approval_round,status,stage_order);

do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.revalidate_payroll_run_entitlement(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'approval_workflow_id_snapshot=null,updated_by=v_actor,updated_at=now()';
  v_new := 'approval_workflow_id_snapshot=null,approval_round=approval_round+1,updated_by=v_actor,updated_at=now()';
  if position(v_old in v_def)=0 then raise exception 'Payroll approval reset update point not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.submit_payroll_for_approval(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'stage_order,status,assigned_user_id,required_approvals';
  v_new := 'stage_order,approval_round,status,assigned_user_id,required_approvals';
  if position(v_old in v_def)=0 then raise exception 'Payroll approval step insert columns not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := 'v_stage.stage_order,''pending''';
  v_new := 'v_stage.stage_order,v_run.approval_round,''pending''';
  if position(v_old in v_def)=0 then raise exception 'Workflow approval step values not found'; end if;
  v_def := replace(v_def,v_old,v_new);
  v_old := 'null,1,''pending''';
  v_new := 'null,1,v_run.approval_round,''pending''';
  if position(v_old in v_def)=0 then raise exception 'Owner approval step values not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
  v_old := 'and status=''pending'' order by stage_order limit 1 for update';
  v_new := 'and status=''pending'' and approval_round=v_run.approval_round order by stage_order limit 1 for update';
  if position(v_old in v_def)=0 then raise exception 'Current approval stage query not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
