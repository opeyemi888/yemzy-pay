create or replace function public.set_support_conversation_unread(p_request_id uuid)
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
  update private.support_conversation_messages
  set support_read_at=null
  where request_id=p_request_id and sender_role='customer';
  if not found then
    if not exists(select 1 from private.enterprise_service_requests where id=p_request_id and deleted_at is null) then
      raise exception 'Support conversation not found' using errcode='P0002';
    end if;
  end if;
  return true;
end;
$function$;
revoke all on function public.set_support_conversation_unread(uuid) from public,anon;
grant execute on function public.set_support_conversation_unread(uuid) to authenticated;

create or replace function private.cleanup_yemzy_support_conversations()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare v_ids uuid[]; v_count integer:=0;
begin
  with picked as (
    select s.id from private.enterprise_service_requests s
    where (s.deleted_at is not null and s.deleted_at < now()-interval '30 days')
       or (s.deleted_at is null and s.updated_at < now()-interval '12 months')
    order by coalesce(s.deleted_at,s.updated_at),s.id
    limit 250 for update skip locked
  )
  select array_agg(id) into v_ids from picked;
  if coalesce(array_length(v_ids,1),0)=0 then return 0; end if;
  update private.support_conversation_messages m
  set ai_source_message_id=null
  where m.ai_source_message_id in (
    select source.id from private.support_conversation_messages source
    where source.request_id=any(v_ids)
  );
  delete from private.enterprise_service_requests where id=any(v_ids);
  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;
revoke all on function private.cleanup_yemzy_support_conversations() from public,anon,authenticated;