create or replace function public.get_or_create_live_support_conversation(p_business_id uuid)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid;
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
     and deleted_at is null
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
$function$;

create or replace function public.get_support_conversation_messages(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid(); v_ticket record; v_admin boolean;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  v_admin:=private.is_yemzy_support_admin(v_actor);
  select * into v_ticket from private.enterprise_service_requests where id=p_request_id;
  if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
  if not v_admin and v_ticket.created_by<>v_actor then
    raise exception 'You cannot access this support conversation' using errcode='42501';
  end if;
  if not v_admin and v_ticket.deleted_at is not null then
    raise exception 'This support conversation is in the founder trash. Contact support to reopen it.' using errcode='55000';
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
$function$;

create or replace function public.send_support_message(p_request_id uuid,p_message text)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_actor uuid:=auth.uid(); v_ticket record; v_admin boolean; v_message_id uuid;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_message is null or char_length(btrim(p_message)) not between 1 and 5000 then
   raise exception 'Message must contain 1 to 5000 characters' using errcode='22023';
 end if;
 v_admin:=private.is_yemzy_support_admin(v_actor);
 select * into v_ticket from private.enterprise_service_requests where id=p_request_id for update;
 if not found then raise exception 'Support conversation not found' using errcode='P0002'; end if;
 if not v_admin and v_ticket.created_by<>v_actor then
   raise exception 'You cannot reply to this support conversation' using errcode='42501';
 end if;
 if not v_admin and v_ticket.deleted_at is not null then
   raise exception 'This support conversation is in the founder trash. Start a new conversation to contact support.' using errcode='55000';
 end if;
 if v_ticket.status='closed' and not v_admin then
   raise exception 'This conversation is closed. Contact support to reopen it.' using errcode='55000';
 end if;
 insert into private.support_conversation_messages(request_id,sender_user_id,sender_role,message)
 values(p_request_id,v_actor,case when v_admin then 'support' else 'customer' end,btrim(p_message))
 returning id into v_message_id;
 update private.enterprise_service_requests
 set status=case when v_admin then 'waiting_customer' when status='resolved' then 'open' else 'open' end,
     updated_at=now()
 where id=p_request_id;
 return v_message_id;
end;
$function$;