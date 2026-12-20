-- Fix the invitation acceptance contact-details foreign key.
-- The membership row ID is not the auth user ID; store the verified member's user_id.
create or replace function public.accept_business_invitation_v2(p_invitation_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_hash bytea;
  v_invitation_id uuid;
  v_result jsonb;
  v_user_id uuid := auth.uid();
  v_business_id uuid;
  v_membership_id uuid;
  v_member_user_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  if p_invitation_token is null or char_length(p_invitation_token) <> 64
     or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;

  v_hash := extensions.digest(convert_to(p_invitation_token, 'UTF8'), 'sha256');
  select id into v_invitation_id
  from public.business_invitations
  where token_hash = v_hash;

  if not found then
    raise exception 'Invitation is invalid or has already been used' using errcode='22023';
  end if;

  v_result := public.accept_business_invitation(p_invitation_token);

  if v_result->>'status' = 'accepted' then
    v_business_id := (v_result->>'business_id')::uuid;
    v_membership_id := (v_result->>'membership_id')::uuid;

    -- Resolve the real auth user from the newly-created membership.
    -- Never use the business_members row ID as the contact table's user_id.
    select bm.user_id into v_member_user_id
    from public.business_members bm
    where bm.id = v_membership_id
      and bm.business_id = v_business_id
      and bm.user_id = v_user_id;

    if not found then
      raise exception 'Accepted membership could not be verified for this account'
        using errcode='42501';
    end if;

    insert into private.business_member_contact_details(
      business_id, user_id, full_name, phone_number
    )
    select v_business_id, v_member_user_id, d.full_name, d.phone_number
    from private.business_invitation_contact_details d
    where d.invitation_id = v_invitation_id
    on conflict (business_id, user_id) do update
      set full_name = excluded.full_name,
          phone_number = excluded.phone_number;

    delete from private.business_invitation_contact_details
    where invitation_id = v_invitation_id;
  end if;

  return v_result;
end;
$function$;

revoke all on function public.accept_business_invitation_v2(text) from public, anon;
grant execute on function public.accept_business_invitation_v2(text) to authenticated;
