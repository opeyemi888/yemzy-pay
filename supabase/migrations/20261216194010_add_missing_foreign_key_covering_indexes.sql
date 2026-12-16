do $block$
declare r record; v_cols text; v_index_name text;
begin
 for r in
  select c.oid as constraint_oid,n.nspname as schema_name,t.relname as table_name,c.conname,
         c.conkey,c.conrelid
  from pg_constraint c
  join pg_class t on t.oid=c.conrelid
  join pg_namespace n on n.oid=t.relnamespace
  where c.contype='f' and n.nspname in ('public','private')
    and not exists (
      select 1 from pg_index i
      where i.indrelid=c.conrelid and i.indisvalid and i.indisready
        and i.indnkeyatts>=cardinality(c.conkey)
        and (select array_agg(k.attnum::smallint order by k.ord)
             from unnest(i.indkey::smallint[]) with ordinality as k(attnum,ord)
             where k.ord<=cardinality(c.conkey))=c.conkey
    )
 loop
  select string_agg(format('%I',a.attname),', ' order by x.ord)
    into v_cols
  from unnest(r.conkey) with ordinality x(attnum,ord)
  join pg_attribute a on a.attrelid=r.conrelid and a.attnum=x.attnum;
  v_index_name:=left('idx_fk_'||r.table_name||'_'||r.conname,50)||'_'||substr(md5(r.constraint_oid::text),1,8);
  execute format('create index if not exists %I on %I.%I (%s)',v_index_name,r.schema_name,r.table_name,v_cols);
 end loop;
end;
$block$;
