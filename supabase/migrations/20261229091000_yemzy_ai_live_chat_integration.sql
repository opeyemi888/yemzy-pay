-- YEMZY PAY continuous live chat + persisted AI replies.
alter table private.enterprise_service_requests
  add column if not exists ai_handoff boolean not null default false,
  add column if not exists ai_handoff_at timestamptz,
  add column if not exists ai_handoff_by uuid references auth.users(id);

alter table private.support_conversation_messages
  add column if not exists ai_source_message_id uuid references private.support_conversation_messages(id);

create unique index if not exists support_messages_one_ai_reply_per_customer_message
  on private.support_conversation_messages(ai_source_message_id)
  where sender_role = 'ai' and ai_source_message_id is not null;

create or replace function public.get_or_create_live_support_conversation(p_business_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) then
    raise exception 'Business owner access required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':' || v_actor::text, 0));
  select id into v_id
    from private.enterprise_service_requests
   where business_id=p_business_id and created_by=v_actor
     and category='technical_support'
     and subject='Live chat with YEMZY PAY Support'
     and status <> 'closed'
   order by updated_at desc limit 1
   for update;
  if v_id is not null then
    update private.enterprise_service_requests
       set status=case when status='resolved' then 'open' else status end,
           updated_at=now()
     where id=v_id;
    return v_id;
  end if;
  return public.create_plan_support_request(
    p_business_id,
    'technical_support',
    'Live chat with YEMZY PAY Support',
    'I would like to start a live chat with YEMZY PAY Support.'
  );
end;
$$;
revoke all on function public.get_or_create_live_support_conversation(uuid) from public, anon;
grant execute on function public.get_or_create_live_support_conversation(uuid) to authenticated;

create or replace function public.set_support_ai_handoff(p_request_id uuid, p_handoff boolean)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder support access required' using errcode='42501';
  end if;
  update private.enterprise_service_requests
     set ai_handoff=p_handoff,
         ai_handoff_at=case when p_handoff then now() else null end,
         ai_handoff_by=case when p_handoff then v_actor else null end,
         updated_at=now()
   where id=p_request_id;
  if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
  return true;
end;
$$;
revoke all on function public.set_support_ai_handoff(uuid,boolean) from public, anon;
grant execute on function public.set_support_ai_handoff(uuid,boolean) to authenticated;

create or replace function public.get_support_ai_handoff(p_request_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_handoff boolean;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select ai_handoff into v_handoff
    from private.enterprise_service_requests
   where id=p_request_id and (created_by=v_actor or private.is_yemzy_support_admin(v_actor));
  if not found then raise exception 'Support conversation access denied' using errcode='42501'; end if;
  return coalesce(v_handoff,false);
end;
$$;
revoke all on function public.get_support_ai_handoff(uuid) from public, anon;
grant execute on function public.get_support_ai_handoff(uuid) to authenticated;

create or replace function public.save_yemzy_ai_support_reply(
  p_request_id uuid, p_source_message_id uuid, p_message text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid; v_ticket private.enterprise_service_requests%rowtype;
begin
  if current_setting('request.jwt.claim.role', true) <> 'service_role' then
    raise exception 'Service role required' using errcode='42501';
  end if;
  if p_message is null or char_length(btrim(p_message)) not between 1 and 5000 then
    raise exception 'Invalid AI reply' using errcode='22023';
  end if;
  select * into v_ticket from private.enterprise_service_requests
   where id=p_request_id for update;
  if not found or v_ticket.status in ('closed','resolved') or v_ticket.ai_handoff then
    raise exception 'AI is not authorised to reply in this conversation' using errcode='55000';
  end if;
  if not exists(select 1 from private.yemzy_ai_settings where ai_enabled=true) then
    raise exception 'YEMZY AI is disabled' using errcode='55000';
  end if;
  if not exists(
    select 1 from private.support_conversation_messages
     where id=p_source_message_id and request_id=p_request_id and sender_role='customer'
       and id=(select id from private.support_conversation_messages
                where request_id=p_request_id order by created_at desc,id desc limit 1)
  ) then
    raise exception 'Customer message is no longer the latest message' using errcode='55000';
  end if;
  insert into private.support_conversation_messages(
    request_id,sender_user_id,sender_role,message,is_initial,ai_source_message_id
  ) values(p_request_id,null,'ai',btrim(p_message),false,p_source_message_id)
  on conflict (ai_source_message_id) where sender_role='ai' and ai_source_message_id is not null
  do nothing returning id into v_id;
  if v_id is null then
    select id into v_id from private.support_conversation_messages
     where ai_source_message_id=p_source_message_id and sender_role='ai';
  end if;
  update private.enterprise_service_requests
     set status='waiting_customer',updated_at=now()
   where id=p_request_id and v_id is not null;
  return v_id;
end;
$$;
revoke all on function public.save_yemzy_ai_support_reply(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.save_yemzy_ai_support_reply(uuid,uuid,text) to service_role;

create or replace function public.get_support_conversation_messages(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_actor uuid:=auth.uid(); v_ticket record; v_admin boolean;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  v_admin:=private.is_yemzy_support_admin(v_actor);
  select * into v_ticket from private.enterprise_service_requests where id=p_request_id;
  if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
  if not v_admin and v_ticket.created_by<>v_actor then
    raise exception 'You cannot access this support conversation' using errcode='42501';
  end if;
  insert into private.support_conversation_messages(request_id,sender_user_id,sender_role,message,is_initial)
  select v_ticket.id,v_ticket.created_by,'customer',v_ticket.description,true
   where not exists(select 1 from private.support_conversation_messages where request_id=v_ticket.id and is_initial);
  if v_admin then
    update private.support_conversation_messages set support_read_at=now()
     where request_id=p_request_id and sender_role='customer' and support_read_at is null;
  else
    update private.support_conversation_messages set customer_read_at=now()
     where request_id=p_request_id and sender_role in ('support','ai') and customer_read_at is null;
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',m.id,'sender_role',m.sender_role,'message',m.message,'created_at',m.created_at,
    'sender_name',case when m.sender_role='support' then 'YEMZY PAY Support'
      when m.sender_role='ai' then 'YEMZY AI'
      else coalesce(v_ticket.submitter_name,'Customer') end
  ) order by m.created_at asc,m.id asc)
  from private.support_conversation_messages m where m.request_id=p_request_id),'[]'::jsonb);
end;
$$;
revoke all on function public.get_support_conversation_messages(uuid) from public, anon;
grant execute on function public.get_support_conversation_messages(uuid) to authenticated;
