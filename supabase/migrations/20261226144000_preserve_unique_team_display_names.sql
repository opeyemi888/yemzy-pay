create or replace function public.invite_business_member_v2(
  p_business_id uuid,
  p_email text,
  p_role_id uuid,
  p_branch_id uuid,
  p_department_id uuid,
  p_display_name text,
  p_full_name text,
  p_phone_number text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_email text := lower(btrim(coalesce(p_email,'')));
  v_display text := regexp_replace(btrim(coalesce(p_display_name,'')),'\s+',' ','g');
  v_full_name text := btrim(coalesce(p_full_name,''));
  v_phone text := regexp_replace(btrim(coalesce(p_phone_number,'')),'[[:space:]()-]','','g');
  v_invited_user uuid;
  v_confirmed_at timestamptz;
  v_result jsonb;
  v_invitation_id uuid;
  v_expires timestamptz;
  v_business_name text;
  v_role_name text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or char_length(v_email)>254 then
    raise exception 'Enter a valid registered YEMZY PAY email address' using errcode='22023';
  end if;
  if p_role_id is null then
    raise exception 'Choose the role this person is being invited to perform' using errcode='22023';
  end if;
  if char_length(v_display) not between 2 and 80 then
    raise exception 'Team position must contain 2 to 80 characters' using errcode='22023';
  end if;
  if char_length(v_full_name) not between 2 and 120 then
    raise exception 'Full name must contain 2 to 120 characters' using errcode='22023';
  end if;
  if v_phone ~ '^0[0-9]{10}$' then
    v_phone := '+234'||substr(v_phone,2);
  elsif v_phone ~ '^234[0-9]{10}$' then
    v_phone := '+'||v_phone;
  end if;
  if v_phone !~ '^\+[1-9][0-9]{7,14}$' then
    raise exception 'Enter a valid phone number with country code' using errcode='22023';
  end if;

  select id,email_confirmed_at into v_invited_user,v_confirmed_at
  from auth.users where lower(email)=v_email;
  if v_invited_user is null then
    raise exception 'This email is not registered with YEMZY PAY yet. Ask the person to create an account first.' using errcode='P0002';
  end if;
  if v_confirmed_at is null then
    raise exception 'The personnel must verify their YEMZY PAY email before you can invite them.' using errcode='42501';
  end if;

  if exists(
    select 1 from public.business_members bm
    where bm.business_id=p_business_id and bm.role<>'owner'
      and lower(regexp_replace(btrim(bm.display_name),'\s+',' ','g'))=lower(v_display)
  ) or exists(
    select 1 from public.business_invitations i
    where i.business_id=p_business_id and i.status='pending' and i.expires_at>now()
      and lower(regexp_replace(btrim(i.display_name),'\s+',' ','g'))=lower(v_display)
  ) then
    raise exception 'That team name is already in use. Choose another name, such as Manager 2.' using errcode='23505';
  end if;

  v_result := public.invite_business_member(
    p_business_id,v_email,p_role_id,p_branch_id,p_department_id,v_display
  );
  v_invitation_id := (v_result->>'invitation_id')::uuid;
  v_expires := (v_result->>'expires_at')::timestamptz;

  insert into private.business_invitation_contact_details(invitation_id,full_name,phone_number)
  values(v_invitation_id,v_full_name,v_phone);

  select b.name,r.name into v_business_name,v_role_name
  from public.business_invitations i
  join public.businesses b on b.id=i.business_id
  left join public.access_roles r on r.id=i.role_id
  where i.id=v_invitation_id;

  insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload)
  values(
    v_invited_user,p_business_id,'team_invitation_received',
    'You have a YEMZY PAY team invitation',
    'You have been invited to join '||coalesce(v_business_name,'a business')||
      ' as '||coalesce(v_role_name,v_display)||'. Review the invitation in YEMZY PAY.',
    jsonb_build_object('invitation_id',v_invitation_id,'business_id',p_business_id)
  );

  return (v_result - 'invitation_token') ||
    jsonb_build_object('invitation_id',v_invitation_id,'email',v_email,'expires_at',v_expires);
end;
$function$;
