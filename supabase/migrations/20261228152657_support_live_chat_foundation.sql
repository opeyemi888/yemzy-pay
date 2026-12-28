create table if not exists private.support_conversation_messages (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references private.enterprise_service_requests(id) on delete cascade,
  sender_user_id uuid not null references auth.users(id) on delete restrict,
  sender_role text not null check (sender_role in ('customer','support')),
  message text not null check (char_length(btrim(message)) between 1 and 5000),
  is_initial boolean not null default false,
  customer_read_at timestamptz,
  support_read_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists support_conversation_messages_one_initial
  on private.support_conversation_messages(request_id) where is_initial;
create index if not exists support_conversation_messages_request_created
  on private.support_conversation_messages(request_id, created_at);

create or replace function private.is_yemzy_support_admin(p_user_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select exists (
    select 1 from auth.users u
    where u.id=p_user_id and lower(coalesce(u.email,'')) in
      ('opeyemirufai884@gmail.com','rufaimuhammed234@gmail.com')
  );
$$;
revoke all on function private.is_yemzy_support_admin(uuid) from public, anon, authenticated;

create or replace function public.get_support_inbox(p_status text default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_items jsonb;
begin
 if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
   raise exception 'Founder support access required' using errcode='42501';
 end if;
 if p_status is not null and p_status not in ('open','in_progress','waiting_customer','resolved','closed') then
   raise exception 'Invalid support status' using errcode='22023';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'id',s.id,'support_reference',s.support_reference,'business_id',s.business_id,
   'business_name',s.business_name,'customer_name',s.submitter_name,'customer_email',s.submitter_email,
   'plan_code',s.plan_code,'category',s.category,'subject',s.subject,'description',s.description,
   'priority',s.priority,'status',s.status,'created_at',s.created_at,'updated_at',s.updated_at,
   'unread_count',(select count(*) from private.support_conversation_messages m
      where m.request_id=s.id and m.sender_role='customer' and m.support_read_at is null)
 ) order by case s.priority when 'urgent' then 1 when 'high' then 2 when 'normal' then 3 else 4 end,
 s.updated_at desc),'[]'::jsonb)
 into v_items
 from private.enterprise_service_requests s
 where p_status is null or s.status=p_status;
 return v_items;
end;
$$;

create or replace function public.get_support_conversation_messages(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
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
    where request_id=p_request_id and sender_role='support' and customer_read_at is null;
 end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
   'id',m.id,'sender_role',m.sender_role,'message',m.message,'created_at',m.created_at,
   'sender_name',case when m.sender_role='support' then 'YEMZY PAY Support' else coalesce(v_ticket.submitter_name,'Customer') end
 ) order by m.created_at asc) from private.support_conversation_messages m where m.request_id=p_request_id),'[]'::jsonb);
end;
$$;

create or replace function public.send_support_message(p_request_id uuid,p_message text)
returns uuid language plpgsql security definer set search_path=''
as $$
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
 if v_ticket.status in ('closed') and not v_admin then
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
$$;

revoke all on function public.get_support_inbox(text) from public, anon;
revoke all on function public.get_support_conversation_messages(uuid) from public, anon;
revoke all on function public.send_support_message(uuid,text) from public, anon;
grant execute on function public.get_support_inbox(text) to authenticated;
grant execute on function public.get_support_conversation_messages(uuid) to authenticated;
grant execute on function public.send_support_message(uuid,text) to authenticated;