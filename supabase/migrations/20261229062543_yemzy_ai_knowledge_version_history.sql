create table if not exists private.yemzy_ai_knowledge_versions (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references private.yemzy_ai_knowledge_documents(id) on delete cascade,
  version integer not null,
  slug text not null,
  title text not null,
  category text not null,
  content text not null,
  status text not null check (status in ('draft','published','retired')),
  changed_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(document_id,version)
);
alter table private.yemzy_ai_knowledge_versions enable row level security;
revoke all on private.yemzy_ai_knowledge_versions from public,anon,authenticated;

create or replace function private.capture_yemzy_ai_knowledge_version()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  insert into private.yemzy_ai_knowledge_versions(
    document_id,version,slug,title,category,content,status,changed_by
  ) values (
    new.id,new.version,new.slug,new.title,new.category,new.content,new.status,new.updated_by
  ) on conflict(document_id,version) do nothing;
  return new;
end;
$$;
revoke all on function private.capture_yemzy_ai_knowledge_version() from public,anon,authenticated;
drop trigger if exists yemzy_ai_knowledge_version_snapshot on private.yemzy_ai_knowledge_documents;
create trigger yemzy_ai_knowledge_version_snapshot
after insert or update on private.yemzy_ai_knowledge_documents
for each row execute function private.capture_yemzy_ai_knowledge_version();

insert into private.yemzy_ai_knowledge_versions(document_id,version,slug,title,category,content,status,changed_by)
select id,version,slug,title,category,content,status,updated_by
from private.yemzy_ai_knowledge_documents d
on conflict(document_id,version) do nothing;

create or replace function public.list_yemzy_ai_knowledge_versions(p_slug text)
returns table(version integer,title text,category text,content text,status text,changed_by uuid,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not private.is_yemzy_support_admin(v_actor) then
    raise exception 'Founder AI knowledge access required' using errcode='42501';
  end if;
  return query
    select v.version,v.title,v.category,v.content,v.status,v.changed_by,v.created_at
    from private.yemzy_ai_knowledge_versions v
    where v.slug=lower(btrim(p_slug))
    order by v.version desc;
end;
$$;
revoke all on function public.list_yemzy_ai_knowledge_versions(text) from public,anon;
grant execute on function public.list_yemzy_ai_knowledge_versions(text) to authenticated;