revoke all on function private.enqueue_webhook_for_event(uuid,text,jsonb) from public,anon,authenticated,service_role;
revoke all on function private.enqueue_business_webhook_row_event() from public,anon,authenticated,service_role;
