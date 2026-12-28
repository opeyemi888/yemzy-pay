grant usage on schema private to authenticated;
grant select on private.support_conversation_messages to authenticated;

create or replace function public.get_support_message_email_payload(p_message_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_message record; v_admin boolean;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_admin:=private.is_yemzy_support_admin(v_actor);
 select m.id,m.sender_user_id,m.sender_role,m.message,m.created_at,
   s.id as request_id,s.support_reference,s.subject,s.submitter_email,s.submitter_name,s.business_name,s.plan_code
 into v_message
 from private.support_conversation_messages m
 join private.enterprise_service_requests s on s.id=m.request_id
 where m.id=p_message_id;
 if not found then raise exception 'Support message not found' using errcode='P0002'; end if;
 if v_message.sender_user_id<>v_actor then raise exception 'Only the message sender can request its notification' using errcode='42501'; end if;
 if not v_admin and v_message.sender_role<>'customer' then raise exception 'Not authorized' using errcode='42501'; end if;
 return jsonb_build_object(
  'message_id',v_message.id,'request_id',v_message.request_id,'sender_role',v_message.sender_role,
  'message',v_message.message,'created_at',v_message.created_at,'support_reference',v_message.support_reference,
  'subject',v_message.subject,'submitter_email',v_message.submitter_email,'submitter_name',v_message.submitter_name,
  'business_name',v_message.business_name,'plan_code',v_message.plan_code,
  'recipient_email',case when v_message.sender_role='customer' then 'yemzycare@outlook.com' else v_message.submitter_email end,
  'recipient_name',case when v_message.sender_role='customer' then 'YEMZY PAY Support' else coalesce(v_message.submitter_name,'YEMZY PAY customer') end,
  'reply_to',case when v_message.sender_role='customer' then v_message.submitter_email else 'yemzycare@outlook.com' end
 );
end;
$$;
revoke all on function public.get_support_message_email_payload(uuid) from public,anon;
grant execute on function public.get_support_message_email_payload(uuid) to authenticated;