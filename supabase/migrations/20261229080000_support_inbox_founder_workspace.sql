-- Founder support inbox: profiles, trash, archive and retention.
alter table private.enterprise_service_requests
  add column if not exists deleted_at timestamptz,
  add column if not exists archived_at timestamptz;

create index if not exists enterprise_service_requests_support_retention_idx
  on private.enterprise_service_requests (updated_at)
  where deleted_at is null;

create index if not exists enterprise_service_requests_support_trash_idx
  on private.enterprise_service_requests (deleted_at)
  where deleted_at is not null;

create or replace function public.get_support_inbox(p_status text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_items jsonb;
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder support access required' using errcode='42501';
  end if;
  if p_status is not null and p_status not in ('open','in_progress','waiting_customer','resolved','closed','archived') then
    raise exception 'Invalid support status' using errcode='22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',s.id,
    'support_reference',s.support_reference,
    'business_id',s.business_id,
    'business_name',coalesce(s.business_name,b.name),
    'business_email',b.email,
    'business_phone',b.phone,
    'business_address',nullif(concat_ws(', ',b.address,b.city,b.state),''),
    'business_industry',b.industry,
    'business_size',b.company_size,
    'customer_name',s.submitter_name,
    'customer_email',s.submitter_email,
    'plan_code',s.plan_code,
    'category',s.category,
    'subject',s.subject,
    'description',s.description,
    'priority',s.priority,
    'status',s.status,
    'created_at',s.created_at,
    'updated_at',s.updated_at,
    'archived_at',s.archived_at,
    'last_message',(
      select m.message from private.support_conversation_messages m
      where m.request_id=s.id order by m.created_at desc,m.id desc limit 1
    ),
    'last_message_role',(
      select m.sender_role from private.support_conversation_messages m
      where m.request_id=s.id order by m.created_at desc,m.id desc limit 1
    ),
    'unread_count',(select count(*) from private.support_conversation_messages m
      where m.request_id=s.id and m.sender_role='customer' and m.support_read_at is null)
  ) order by
    case when (select count(*) from private.support_conversation_messages m
      where m.request_id=s.id and m.sender_role='customer' and m.support_read_at is null)>0 then 0 else 1 end,
    s.updated_at desc),'[]'::jsonb)
  into v_items
  from private.enterprise_service_requests s
  left join public.businesses b on b.id=s.business_id
  where s.deleted_at is null
    and (
      (p_status='archived' and s.archived_at is not null)
      or
      (coalesce(p_status,'')<>'archived' and s.archived_at is null
       and (p_status is null or s.status=p_status))
    );
  return v_items;
end;
$function$;

create or replace function public.get_support_trash()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid(); v_items jsonb;
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder support access required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',s.id,'support_reference',s.support_reference,
    'business_name',coalesce(s.business_name,b.name),
    'customer_name',s.submitter_name,'customer_email',s.submitter_email,
    'plan_code',s.plan_code,'subject',s.subject,'deleted_at',s.deleted_at,
    'updated_at',s.updated_at
  ) order by s.deleted_at desc),'[]'::jsonb)
  into v_items
  from private.enterprise_service_requests s
  left join public.businesses b on b.id=s.business_id
  where s.deleted_at is not null;
  return v_items;
end;
$function$;

create or replace function public.set_support_conversation_archive(p_request_id uuid,p_archived boolean)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder support access required' using errcode='42501';
  end if;
  update private.enterprise_service_requests
  set archived_at=case when p_archived then now() else null end
  where id=p_request_id and deleted_at is null;
  if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
  return true;
end;
$function$;

create or replace function public.set_support_conversation_deleted(p_request_id uuid,p_deleted boolean)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder support access required' using errcode='42501';
  end if;
  update private.enterprise_service_requests
  set deleted_at=case when p_deleted then now() else null end,
      archived_at=case when p_deleted then archived_at else null end
  where id=p_request_id;
  if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
  return true;
end;
$function$;

create or replace function private.cleanup_yemzy_support_conversations()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare v_ids uuid[]; v_count integer:=0;
begin
  with picked as (
    select s.id
    from private.enterprise_service_requests s
    where (s.deleted_at is not null and s.deleted_at < now()-interval '30 days')
       or (s.deleted_at is null and s.updated_at < now()-interval '12 months')
    order by coalesce(s.deleted_at,s.updated_at),s.id
    limit 250
    for update skip locked
  )
  select array_agg(id) into v_ids from picked;

  if coalesce(array_length(v_ids,1),0)=0 then return 0; end if;

  -- Clear self-references before the request cascade deletes its messages.
  update private.support_conversation_messages
  set ai_source_message_id=null
  where request_id=any(v_ids) and ai_source_message_id is not null;

  delete from private.enterprise_service_requests where id=any(v_ids);
  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;

revoke all on function private.cleanup_yemzy_support_conversations() from public,anon,authenticated;
revoke all on function public.get_support_inbox(text) from public,anon;
revoke all on function public.get_support_trash() from public,anon;
revoke all on function public.set_support_conversation_archive(uuid,boolean) from public,anon;
revoke all on function public.set_support_conversation_deleted(uuid,boolean) from public,anon;
grant execute on function public.get_support_inbox(text) to authenticated;
grant execute on function public.get_support_trash() to authenticated;
grant execute on function public.set_support_conversation_archive(uuid,boolean) to authenticated;
grant execute on function public.set_support_conversation_deleted(uuid,boolean) to authenticated;

do $schedule$
begin
  if not exists(select 1 from cron.job where jobname='yemzy-support-retention-cleanup') then
    perform cron.schedule(
      'yemzy-support-retention-cleanup',
      '15 2 * * *',
      'select private.cleanup_yemzy_support_conversations()'
    );
  end if;
end;
$schedule$;
