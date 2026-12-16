create or replace function private.audit_plan_entitlement_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan_id uuid;
  v_feature text;
  v_old jsonb;
  v_new jsonb;
  v_revision integer;
begin
  if tg_op = 'DELETE' then
    v_plan_id := old.plan_id;
    v_feature := old.feature_key;
    v_old := to_jsonb(old);
    v_new := jsonb_build_object('deleted', true);
  elsif tg_op = 'UPDATE' then
    v_plan_id := new.plan_id;
    v_feature := new.feature_key;
    v_old := to_jsonb(old);
    v_new := to_jsonb(new);
  else
    v_plan_id := new.plan_id;
    v_feature := new.feature_key;
    v_old := null;
    v_new := to_jsonb(new);
  end if;
  update public.subscription_plans
  set revision = revision + 1, updated_at = now()
  where id = v_plan_id
  returning revision into v_revision;
  insert into public.subscription_plan_entitlement_history(
    plan_id, feature_key, old_value, new_value, plan_revision, changed_by, change_reason
  ) values (
    v_plan_id, v_feature, v_old, coalesce(v_new, '{}'::jsonb),
    coalesce(v_revision, 1), auth.uid(), 'Plan entitlement changed'
  );
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;