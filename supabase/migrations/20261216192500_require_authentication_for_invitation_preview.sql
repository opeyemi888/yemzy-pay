create or replace function public.get_business_invitation_preview(p_invitation_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_hash bytea;
  v_invite public.business_invitations%rowtype;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_invitation_token is null
     or char_length(p_invitation_token)<>64
     or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;
  v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select * into v_invite
  from public.business_invitations
  where token_hash=v_hash;
  if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
  if v_invite.status<>'pending' then
    return jsonb_build_object('status',v_invite.status,'expires_at',v_invite.expires_at);
  end if;
  if v_invite.expires_at<=now() then
    return jsonb_build_object('status','expired','expires_at',v_invite.expires_at);
  end if;
  select jsonb_build_object(
    'status','pending',
    'business_name',b.name,
    'invited_email',v_invite.invited_email,
    'role_name',r.name,
    'scope',r.scope,
    'inviter_name',coalesce(nullif(btrim(pr.full_name),''),u.email),
    'expires_at',v_invite.expires_at
  ) into v_result
  from public.businesses b
  join public.access_roles r on r.id=v_invite.role_id and r.business_id=v_invite.business_id
  join auth.users u on u.id=v_invite.invited_by
  left join public.profiles pr on pr.id=u.id
  where b.id=v_invite.business_id;
  if v_result is null then raise exception 'Invitation details are unavailable' using errcode='55000'; end if;
  return v_result;
end;
$function$;

revoke all on function public.get_business_invitation_preview(text) from public,anon;
grant execute on function public.get_business_invitation_preview(text) to authenticated;
