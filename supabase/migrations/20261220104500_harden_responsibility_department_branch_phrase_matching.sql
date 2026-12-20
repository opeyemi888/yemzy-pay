create or replace function public.set_business_member_access_confirmed_v1(
  p_business_id uuid,
  p_user_id uuid,
  p_permission_keys text[],
  p_scope text,
  p_branch_id uuid,
  p_department_id uuid,
  p_note text,
  p_owner_confirmed boolean
) returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_note text:=btrim(coalesce(p_note,''));
  v_assignment_id uuid;
  v_selected_department_name text;
  v_expected_branch_name text;
  v_normalized_note text;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can confirm team member access' using errcode='42501';
  end if;
  if p_owner_confirmed is distinct from true then
    raise exception 'Owner confirmation is required before access can be saved' using errcode='22023';
  end if;
  if p_user_id is null or p_user_id=v_actor then
    raise exception 'Choose an active team member' using errcode='22023';
  end if;
  if char_length(v_note)>500 then
    raise exception 'Custom responsibility must be 500 characters or fewer' using errcode='22023';
  end if;
  v_normalized_note:=' '||regexp_replace(lower(v_note),'[^[:alnum:]]+',' ','g')||' ';

  if p_scope='department' then
    select lower(btrim(d.name)) into v_selected_department_name
    from public.departments d
    where d.id=p_department_id and d.business_id=p_business_id and d.status='active';
    if v_selected_department_name is null then
      raise exception 'Choose an active department in this business' using errcode='22023';
    end if;
  end if;

  if v_note<>'' and exists(
    select 1 from public.departments d
    where d.business_id=p_business_id and d.status='active'
      and char_length(btrim(d.name))>=3
      and position(' '||regexp_replace(lower(btrim(d.name)),'[^[:alnum:]]+',' ','g')||' ' in v_normalized_note)>0
      and (p_scope<>'department' or lower(btrim(d.name))<>v_selected_department_name)
  ) then
    raise exception 'Department mismatch: the written responsibility names a different department than the selected access coverage. Correct the instruction or selected department before saving.'
      using errcode='22023';
  end if;

  if p_scope='branch' then
    select lower(btrim(b.name)) into v_expected_branch_name
    from public.branches b
    where b.id=p_branch_id and b.business_id=p_business_id and b.status='active';
    if v_expected_branch_name is null then
      raise exception 'Choose an active branch in this business' using errcode='22023';
    end if;
  elsif p_scope='department' then
    select lower(btrim(b.name)) into v_expected_branch_name
    from public.departments d
    join public.branches b on b.id=d.branch_id and b.business_id=d.business_id
    where d.id=p_department_id and d.business_id=p_business_id;
  end if;

  if v_note<>'' and exists(
    select 1 from public.branches b
    where b.business_id=p_business_id and b.status='active'
      and char_length(btrim(b.name))>=3
      and position(' '||regexp_replace(lower(btrim(b.name)),'[^[:alnum:]]+',' ','g')||' ' in v_normalized_note)>0
      and (v_expected_branch_name is null or lower(btrim(b.name))<>v_expected_branch_name)
  ) then
    raise exception 'Branch mismatch: the written responsibility names a different branch than the selected access coverage. Correct the instruction or selected branch before saving.'
      using errcode='22023';
  end if;

  v_assignment_id:=public.set_business_member_access_v2(
    p_business_id,p_user_id,coalesce(p_permission_keys,array[]::text[]),
    p_scope,p_branch_id,p_department_id
  );
  perform public.set_business_member_access_note_v1(p_business_id,p_user_id,v_note);

  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,after_data,reason
  ) values (
    p_business_id,v_actor,'team.member_access_owner_confirmed',
    'business_member_access',v_assignment_id,
    jsonb_build_object(
      'user_id',p_user_id,'permission_keys',coalesce(p_permission_keys,array[]::text[]),
      'scope',p_scope,'branch_id',p_branch_id,'department_id',p_department_id,
      'custom_responsibility',case when v_note='' then null else v_note end,
      'owner_confirmed',true,'confirmed_at',now()
    ),
    'Business owner explicitly confirmed the member access assignment.'
  );
  return v_assignment_id;
end;
$function$;

revoke all on function public.set_business_member_access_confirmed_v1(uuid,uuid,text[],text,uuid,uuid,text,boolean) from public,anon;
grant execute on function public.set_business_member_access_confirmed_v1(uuid,uuid,text[],text,uuid,uuid,text,boolean) to authenticated;
