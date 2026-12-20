create or replace function public.get_business_invitation_preview(p_invitation_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_hash bytea;
  v_invite public.business_invitations%rowtype;
  v_result jsonb;
  v_user_email text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_invitation_token is null
     or char_length(p_invitation_token)<>64
     or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;
  v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select * into v_invite from public.business_invitations where token_hash=v_hash;
  if not found then
    raise exception 'Invitation is invalid or has already been used' using errcode='22023';
  end if;

  select lower(email) into v_user_email from auth.users where id=auth.uid();
  if v_user_email is distinct from v_invite.invited_email then
    return jsonb_build_object('status','wrong_account','invited_email',v_invite.invited_email);
  end if;

  if v_invite.status<>'pending' then
    return jsonb_build_object('status',v_invite.status,'expires_at',v_invite.expires_at);
  end if;
  if v_invite.expires_at<=now() then
    return jsonb_build_object('status','expired','expires_at',v_invite.expires_at);
  end if;

  select jsonb_build_object(
    'status','pending',
    'business_name',b.name,
    'display_name',coalesce(v_invite.display_name,'Team member'),
    'full_name',d.full_name,
    'phone_number',d.phone_number,
    'invited_email',v_invite.invited_email,
    'inviter_name',coalesce(nullif(btrim(pr.full_name),''),'Business owner'),
    'expires_at',v_invite.expires_at
  ) into v_result
  from public.businesses b
  left join private.business_invitation_contact_details d on d.invitation_id=v_invite.id
  left join public.profiles pr on pr.id=v_invite.invited_by
  where b.id=v_invite.business_id;

  if v_result is null then
    raise exception 'Invitation details are unavailable' using errcode='55000';
  end if;
  return v_result;
end;
$function$;
