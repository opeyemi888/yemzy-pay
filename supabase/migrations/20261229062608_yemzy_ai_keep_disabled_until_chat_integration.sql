alter table private.yemzy_ai_settings
  alter column ai_enabled set default false;
update private.yemzy_ai_settings
set ai_enabled=false,updated_at=now()
where id=true;