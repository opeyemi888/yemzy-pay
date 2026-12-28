create or replace function private.can_access_support_request(p_user_id uuid,p_request_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_yemzy_support_admin(p_user_id) or exists(
  select 1 from private.enterprise_service_requests s
  where s.id=p_request_id and s.created_by=p_user_id
 );
$$;
revoke all on function private.can_access_support_request(uuid,uuid) from public,anon,authenticated;

alter table private.support_conversation_messages enable row level security;
drop policy if exists support_conversation_read_authorized on private.support_conversation_messages;
create policy support_conversation_read_authorized on private.support_conversation_messages
for select to authenticated
using (private.can_access_support_request((select auth.uid()),request_id));

do $$
begin
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='private' and tablename='support_conversation_messages') then
  alter publication supabase_realtime add table private.support_conversation_messages;
 end if;
end $$;