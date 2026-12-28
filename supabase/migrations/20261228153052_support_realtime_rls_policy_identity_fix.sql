drop policy if exists support_conversation_read_authorized on private.support_conversation_messages;
drop function if exists private.can_access_support_request(uuid,uuid);
create or replace function private.can_access_support_request(p_request_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select auth.uid() is not null and (
  private.is_yemzy_support_admin(auth.uid()) or exists(
   select 1 from private.enterprise_service_requests s
   where s.id=p_request_id and s.created_by=auth.uid()
  )
 );
$$;
revoke all on function private.can_access_support_request(uuid) from public,anon;
grant execute on function private.can_access_support_request(uuid) to authenticated;
create policy support_conversation_read_authorized on private.support_conversation_messages
for select to authenticated
using (private.can_access_support_request(request_id));