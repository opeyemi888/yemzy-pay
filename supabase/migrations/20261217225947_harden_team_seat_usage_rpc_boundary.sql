create or replace function private.get_business_team_seat_usage_impl(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_additional_limit bigint;
  v_enabled boolean;
  v_members bigint;
  v_pending bigint;
  v_used bigint;
  v_total_limit bigint;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  if not public.is_business_member(p_business_id) then
    raise exception 'Business membership required' using errcode='42501';
  end if;

  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.view')
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage') then
    raise exception 'Team viewing permission required' using errcode='42501';
  end if;

  select e.limit_value,e.is_enabled
    into v_additional_limit,v_enabled
  from private.resolve_business_entitlement(p_business_id,'team.user_seats') e;

  if not coalesce(v_enabled,false) then
    raise exception 'Team seats are not included in the current subscription' using errcode='42501';
  end if;

  select count(*) into v_members
  from public.business_members
  where business_id=p_business_id;

  select count(*) into v_pending
  from public.business_invitations
  where business_id=p_business_id
    and status='pending'
    and expires_at>now();

  v_used := v_members + v_pending;
  v_total_limit := case
    when v_additional_limit is null then null
    else v_additional_limit + 1
  end;

  return jsonb_build_object(
    'member_count',v_members,
    'pending_invitation_count',v_pending,
    'used_seats',v_used,
    'seat_limit',v_total_limit,
    'available_seats',case
      when v_total_limit is null then null
      else greatest(v_total_limit-v_used,0)
    end
  );
end;
$function$;

grant usage on schema private to authenticated;
revoke all on function private.get_business_team_seat_usage_impl(uuid) from public,anon;
grant execute on function private.get_business_team_seat_usage_impl(uuid) to authenticated;

create or replace function public.get_business_team_seat_usage(p_business_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $function$
  select private.get_business_team_seat_usage_impl(p_business_id);
$function$;

revoke all on function public.get_business_team_seat_usage(uuid) from public,anon;
grant execute on function public.get_business_team_seat_usage(uuid) to authenticated;
