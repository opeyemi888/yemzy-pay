-- Permit system-authored AI replies without a human auth.users identity.
alter table private.support_conversation_messages
  alter column sender_user_id drop not null;

alter table private.support_conversation_messages
  drop constraint if exists support_conversation_messages_sender_role_check;

alter table private.support_conversation_messages
  add constraint support_conversation_messages_sender_role_check
  check (sender_role = any (array['customer'::text,'support'::text,'ai'::text]));
