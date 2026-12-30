do $$ declare c record; begin
 for c in select conname from pg_constraint where conrelid='private.payment_security_audit_log'::regclass and contype='f'
 loop execute format('alter table private.payment_security_audit_log drop constraint %I',c.conname); end loop;
end $$;