-- ============================================================
-- DEV BASELINE ONLY — NEVER APPLY TO PRODUCTION.
-- Reconstructed from production schema metadata for the isolated
-- YEMZY PAY development project. This is not a chronological
-- production migration and must not be marked applied in prod.
-- The final DO block bootstraps a DEV-ONLY Vault encryption key.
-- No production rows or production encryption secrets are copied.
-- See supabase/MIGRATION_HISTORY.md before changing migration flow.
-- ============================================================

create extension if not exists pgcrypto with schema extensions;

create extension if not exists "uuid-ossp" with schema extensions;

create schema if not exists private;

revoke all on schema private from public, anon, authenticated; grant usage on schema private to service_role;

create table private.bank_details_audit_log (
  id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  employee_id uuid not null,
  actor_user_id uuid,
  operation text not null,
  encryption_key_version integer,
  account_number_last4 text,
  created_at timestamp with time zone default clock_timestamp() not null
);

create table private.business_financial_audit_log (
  id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  transaction_id uuid not null,
  actor_user_id uuid not null,
  operation text not null,
  reason text,
  before_record jsonb,
  after_record jsonb,
  created_at timestamp with time zone default clock_timestamp() not null
);

create table private.business_transactions (
  id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  transaction_type text not null,
  amount_kobo bigint not null,
  payment_method text not null,
  category text not null,
  description text,
  transaction_date date not null,
  status text default 'completed'::text not null,
  voided_at timestamp with time zone,
  void_reason text,
  created_by uuid not null,
  updated_by uuid,
  created_at timestamp with time zone default now() not null,
  updated_at timestamp with time zone default now() not null,
  idempotency_key text,
  correction_of_transaction_id uuid
);

create table public.business_members (
  id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  user_id uuid not null,
  role text not null,
  added_by uuid not null,
  created_at timestamp with time zone default now() not null
);

create table public.businesses (
  id uuid default gen_random_uuid() not null,
  name text not null,
  email text,
  phone text,
  address text,
  city text,
  state text,
  industry text,
  company_size text,
  currency text default 'NGN'::text not null,
  created_by uuid not null,
  created_at timestamp with time zone default now() not null,
  updated_at timestamp with time zone default now() not null,
  verification_status text default 'unverified'::text not null,
  verification_submitted_at timestamp with time zone,
  verified_at timestamp with time zone
);

create table public.employee_bank_details (
  employee_id uuid not null,
  business_id uuid not null,
  encrypted_payload bytea not null,
  account_number_last4 text not null,
  encryption_key_version smallint not null,
  created_by uuid not null,
  created_at timestamp with time zone default now() not null,
  updated_at timestamp with time zone default now() not null
);

create table public.employees (
  id uuid default gen_random_uuid() not null,
  business_id uuid not null,
  full_name text not null,
  email text,
  phone text,
  job_title text,
  department text,
  employment_type text not null,
  salary_kobo bigint not null,
  pay_frequency text default 'monthly'::text not null,
  start_date date,
  status text default 'active'::text not null,
  archived_at timestamp with time zone,
  archived_reason text,
  created_by uuid not null,
  created_at timestamp with time zone default now() not null,
  updated_at timestamp with time zone default now() not null,
  custom_interval_value integer,
  custom_interval_unit text
);

create table public.profiles (
  id uuid not null,
  full_name text,
  business_name text,
  email text,
  created_at timestamp with time zone default now() not null
);

alter table private.bank_details_audit_log add constraint bank_details_audit_log_pkey PRIMARY KEY (id);

alter table private.business_financial_audit_log add constraint business_financial_audit_log_pkey PRIMARY KEY (id);

alter table private.business_transactions add constraint business_transactions_pkey PRIMARY KEY (id);

alter table public.business_members add constraint business_members_business_user_unique UNIQUE (business_id, user_id);

alter table public.business_members add constraint business_members_pkey PRIMARY KEY (id);

alter table public.businesses add constraint businesses_pkey PRIMARY KEY (id);

alter table public.employee_bank_details add constraint employee_bank_details_pkey PRIMARY KEY (employee_id);

alter table public.employees add constraint employees_id_business_unique UNIQUE (id, business_id);

alter table public.employees add constraint employees_pkey PRIMARY KEY (id);

alter table public.profiles add constraint profiles_pkey PRIMARY KEY (id);

alter table private.bank_details_audit_log add constraint bank_details_audit_log_operation_check CHECK ((operation = ANY (ARRAY['ADD'::text, 'UPDATE'::text, 'DECRYPT_READ'::text])));

alter table private.business_financial_audit_log add constraint business_financial_audit_log_operation_check CHECK ((operation = ANY (ARRAY['CREATE'::text, 'UPDATE'::text, 'UPDATE_METADATA'::text, 'VOID'::text])));

alter table private.business_transactions add constraint business_transactions_amount_kobo_check CHECK ((amount_kobo > 0));

alter table private.business_transactions add constraint business_transactions_category_check CHECK (((char_length(btrim(category)) >= 1) AND (char_length(btrim(category)) <= 80)));

alter table private.business_transactions add constraint business_transactions_description_check CHECK (((description IS NULL) OR (char_length(description) <= 500)));

alter table private.business_transactions add constraint business_transactions_payment_method_check CHECK ((payment_method = ANY (ARRAY['bank_transfer'::text, 'cash'::text, 'card'::text, 'other'::text])));

alter table private.business_transactions add constraint business_transactions_status_check CHECK ((status = ANY (ARRAY['completed'::text, 'voided'::text])));

alter table private.business_transactions add constraint business_transactions_transaction_type_check CHECK ((transaction_type = ANY (ARRAY['income'::text, 'expense'::text])));

alter table private.business_transactions add constraint business_transactions_void_state CHECK ((((status = 'completed'::text) AND (voided_at IS NULL) AND (void_reason IS NULL)) OR ((status = 'voided'::text) AND (voided_at IS NOT NULL) AND (char_length(btrim(void_reason)) >= 10))));

alter table public.business_members add constraint business_members_role_check CHECK ((role = ANY (ARRAY['owner'::text, 'admin'::text, 'manager'::text])));

alter table public.businesses add constraint businesses_currency_check CHECK ((currency = 'NGN'::text));

alter table public.businesses add constraint businesses_name_check CHECK ((char_length(btrim(name)) > 0));

alter table public.businesses add constraint businesses_verification_status_check CHECK ((verification_status = ANY (ARRAY['unverified'::text, 'pending'::text, 'verified'::text, 'rejected'::text])));

alter table public.businesses add constraint businesses_verification_timestamps_check CHECK ((((verification_status = 'unverified'::text) AND (verification_submitted_at IS NULL) AND (verified_at IS NULL)) OR ((verification_status = 'pending'::text) AND (verification_submitted_at IS NOT NULL) AND (verified_at IS NULL)) OR ((verification_status = 'verified'::text) AND (verification_submitted_at IS NOT NULL) AND (verified_at IS NOT NULL)) OR ((verification_status = 'rejected'::text) AND (verification_submitted_at IS NOT NULL) AND (verified_at IS NULL))));

alter table public.employee_bank_details add constraint employee_bank_details_account_number_last4_check CHECK ((account_number_last4 ~ '^[0-9]{4}$'::text));

alter table public.employee_bank_details add constraint employee_bank_details_encrypted_payload_check CHECK ((octet_length(encrypted_payload) > 0));

alter table public.employee_bank_details add constraint employee_bank_details_encryption_key_version_check CHECK ((encryption_key_version > 0));

alter table public.employees add constraint employees_archive_reason_check CHECK (((archived_reason IS NULL) OR (archived_at IS NOT NULL)));

alter table public.employees add constraint employees_archive_status_check CHECK (((archived_at IS NULL) OR (status = 'inactive'::text)));

alter table public.employees add constraint employees_employment_type_check CHECK ((employment_type = ANY (ARRAY['full-time'::text, 'part-time'::text, 'contract'::text])));

alter table public.employees add constraint employees_full_name_check CHECK ((char_length(btrim(full_name)) > 0));

alter table public.employees add constraint employees_pay_frequency_check CHECK ((((pay_frequency = ANY (ARRAY['daily'::text, 'weekly'::text, 'monthly'::text, 'quarterly'::text])) AND (custom_interval_value IS NULL) AND (custom_interval_unit IS NULL)) OR ((pay_frequency = 'custom'::text) AND (custom_interval_value IS NOT NULL) AND (custom_interval_unit IS NOT NULL) AND
CASE custom_interval_unit
    WHEN 'hours'::text THEN ((custom_interval_value >= 24) AND (custom_interval_value <= 17520))
    WHEN 'days'::text THEN ((custom_interval_value >= 1) AND (custom_interval_value <= 730))
    WHEN 'weeks'::text THEN ((custom_interval_value >= 1) AND (custom_interval_value <= 104))
    WHEN 'months'::text THEN ((custom_interval_value >= 1) AND (custom_interval_value <= 24))
    WHEN 'years'::text THEN ((custom_interval_value >= 1) AND (custom_interval_value <= 2))
    ELSE false
END)));

alter table public.employees add constraint employees_salary_kobo_check CHECK ((salary_kobo >= 0));

alter table public.employees add constraint employees_status_check CHECK ((status = ANY (ARRAY['active'::text, 'inactive'::text])));

alter table private.business_financial_audit_log add constraint business_financial_audit_log_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES auth.users(id);

alter table private.business_financial_audit_log add constraint business_financial_audit_log_business_id_fkey FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT;

alter table private.business_financial_audit_log add constraint business_financial_audit_log_transaction_id_fkey FOREIGN KEY (transaction_id) REFERENCES private.business_transactions(id) ON DELETE RESTRICT;

alter table private.business_transactions add constraint business_transactions_business_id_fkey FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT;

alter table private.business_transactions add constraint business_transactions_correction_of_transaction_id_fkey FOREIGN KEY (correction_of_transaction_id) REFERENCES private.business_transactions(id);

alter table private.business_transactions add constraint business_transactions_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id);

alter table private.business_transactions add constraint business_transactions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES auth.users(id);

alter table public.business_members add constraint business_members_added_by_fkey FOREIGN KEY (added_by) REFERENCES auth.users(id) ON DELETE RESTRICT;

alter table public.business_members add constraint business_members_business_id_fkey FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT;

alter table public.business_members add constraint business_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE RESTRICT;

alter table public.businesses add constraint businesses_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE RESTRICT;

alter table public.employee_bank_details add constraint employee_bank_details_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE RESTRICT;

alter table public.employee_bank_details add constraint employee_bank_details_employee_business_fk FOREIGN KEY (employee_id, business_id) REFERENCES employees(id, business_id) ON DELETE RESTRICT;

alter table public.employees add constraint employees_business_id_fkey FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT;

alter table public.employees add constraint employees_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE RESTRICT;

alter table public.profiles add constraint profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;

CREATE INDEX bank_details_audit_business_time_idx ON private.bank_details_audit_log USING btree (business_id, created_at DESC);

CREATE INDEX bank_details_audit_employee_time_idx ON private.bank_details_audit_log USING btree (employee_id, created_at DESC);

CREATE INDEX business_financial_audit_business_created_idx ON private.business_financial_audit_log USING btree (business_id, created_at DESC);

CREATE INDEX business_transactions_business_date_idx ON private.business_transactions USING btree (business_id, transaction_date DESC, created_at DESC);

CREATE INDEX business_transactions_business_status_idx ON private.business_transactions USING btree (business_id, status, transaction_type);

CREATE UNIQUE INDEX business_transactions_business_idempotency_uidx ON private.business_transactions USING btree (business_id, idempotency_key) WHERE (idempotency_key IS NOT NULL);

CREATE UNIQUE INDEX business_transactions_single_correction_uidx ON private.business_transactions USING btree (correction_of_transaction_id) WHERE (correction_of_transaction_id IS NOT NULL);

CREATE INDEX business_members_user_id_idx ON public.business_members USING btree (user_id);

CREATE INDEX businesses_created_by_idx ON public.businesses USING btree (created_by);

CREATE INDEX employee_bank_details_business_id_idx ON public.employee_bank_details USING btree (business_id);

CREATE INDEX employees_business_created_at_idx ON public.employees USING btree (business_id, created_at DESC);

CREATE INDEX employees_business_status_idx ON public.employees USING btree (business_id, status);

CREATE UNIQUE INDEX employees_business_email_unique_idx ON public.employees USING btree (business_id, lower(btrim(email))) WHERE ((email IS NOT NULL) AND (btrim(email) <> ''::text));

CREATE OR REPLACE FUNCTION private.audit_bank_details_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
                                                                            BEGIN
                                                                                INSERT INTO private.bank_details_audit_log (business_id, employee_id, actor_user_id, operation, encryption_key_version, account_number_last4)
                                                                                    VALUES (NEW.business_id, NEW.employee_id, auth.uid(), CASE WHEN TG_OP = 'INSERT' THEN 'ADD' ELSE 'UPDATE' END, NEW.encryption_key_version, NEW.account_number_last4);
                                                                                        RETURN NEW;
                                                                                        END;
                                                                                        $function$
;

CREATE OR REPLACE FUNCTION private.decrypt_bank_payload(p_encrypted bytea, p_key_version integer)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
                            DECLARE v_key TEXT; v_secret_name TEXT;
                            BEGIN
                                IF p_encrypted IS NULL THEN RAISE EXCEPTION 'Encrypted payload is required' USING ERRCODE = '22023'; END IF;
                                    IF p_key_version IS NULL THEN RAISE EXCEPTION 'Key version is required' USING ERRCODE = '22023'; END IF;
                                        v_secret_name := CASE p_key_version WHEN 1 THEN 'bank_payload_key_v1' ELSE NULL END;
                                            IF v_secret_name IS NULL THEN RAISE EXCEPTION 'Unsupported encryption key version' USING ERRCODE = '22023'; END IF;
                                                SELECT decrypted_secret INTO v_key FROM vault.decrypted_secrets WHERE name = v_secret_name LIMIT 1;
                                                    IF v_key IS NULL OR pg_catalog.btrim(v_key) = '' THEN RAISE EXCEPTION 'Encryption key is missing or empty in Vault' USING ERRCODE = 'P0001'; END IF;
                                                        RETURN extensions.pgp_sym_decrypt(p_encrypted, v_key);
                                                        END;
                                                        $function$
;

CREATE OR REPLACE FUNCTION private.encrypt_bank_payload(p_plaintext text, p_key_version integer)
 RETURNS bytea
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_key TEXT; v_secret_name TEXT;
BEGIN
    IF p_plaintext IS NULL OR pg_catalog.btrim(p_plaintext) = '' THEN RAISE EXCEPTION 'Payload is required' USING ERRCODE = '22023'; END IF;
        IF p_key_version IS NULL THEN RAISE EXCEPTION 'Key version is required' USING ERRCODE = '22023'; END IF;
            v_secret_name := CASE p_key_version WHEN 1 THEN 'bank_payload_key_v1' ELSE NULL END;
                IF v_secret_name IS NULL THEN RAISE EXCEPTION 'Unsupported encryption key version' USING ERRCODE = '22023'; END IF;
                    SELECT decrypted_secret INTO v_key FROM vault.decrypted_secrets WHERE name = v_secret_name LIMIT 1;
                        IF v_key IS NULL OR pg_catalog.btrim(v_key) = '' THEN RAISE EXCEPTION 'Encryption key is missing or empty in Vault' USING ERRCODE = 'P0001'; END IF;
                            RETURN extensions.pgp_sym_encrypt(p_plaintext, v_key, 'cipher-algo=aes256, compress-algo=0, s2k-mode=3, s2k-count=65536');
                            END;
                            $function$
;

CREATE OR REPLACE FUNCTION private.log_bank_details_decrypt_read(p_business_id uuid, p_employee_id uuid, p_key_version integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
                                                                                        DECLARE v_last4 TEXT; v_actor UUID;
                                                                                        BEGIN
                                                                                            v_actor := auth.uid();
                                                                                                IF v_actor IS NULL THEN RAISE EXCEPTION 'Authenticated user required' USING ERRCODE = '42501'; END IF;
                                                                                                    IF p_business_id IS NULL OR p_employee_id IS NULL OR p_key_version IS NULL THEN RAISE EXCEPTION 'Required audit information is missing' USING ERRCODE = '22023'; END IF;
                                                                                                        IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Business owner permission required' USING ERRCODE = '42501'; END IF;
                                                                                                            SELECT account_number_last4 INTO v_last4 FROM public.employee_bank_details WHERE business_id = p_business_id AND employee_id = p_employee_id AND encryption_key_version = p_key_version;
                                                                                                                IF NOT FOUND THEN RAISE EXCEPTION 'Matching bank detail record not found' USING ERRCODE = 'P0002'; END IF;
                                                                                                                    INSERT INTO private.bank_details_audit_log (business_id, employee_id, actor_user_id, operation, encryption_key_version, account_number_last4)
                                                                                                                        VALUES (p_business_id, p_employee_id, v_actor, 'DECRYPT_READ', p_key_version, v_last4);
                                                                                                                        END;
                                                                                                                        $function$
;

CREATE OR REPLACE FUNCTION private.prevent_audit_log_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN RAISE EXCEPTION 'Audit log records are append-only'; END; $function$
;

CREATE OR REPLACE FUNCTION public.add_employee_bank_details(p_business_id uuid, p_employee_id uuid, p_bank_name text, p_account_name text, p_account_number text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
                      DECLARE
                          v_account_number TEXT;
                              v_encrypted_payload BYTEA;
                              BEGIN
                                  IF auth.uid() IS NULL THEN
                                          RAISE EXCEPTION 'Unable to save bank details'
                                                      USING ERRCODE = '42501';
                                                          END IF;

                                                              IF p_business_id IS NULL
                                                                     OR p_employee_id IS NULL
                                                                            OR p_bank_name IS NULL
                                                                                   OR p_account_name IS NULL
                                                                                          OR p_account_number IS NULL
                                                                                                 OR pg_catalog.btrim(p_bank_name) = ''
                                                                                                        OR pg_catalog.btrim(p_account_name) = '' THEN
                                                                                                                RAISE EXCEPTION 'Required bank details are missing'
                                                                                                                            USING ERRCODE = '22023';
                                                                                                                                END IF;

                                                                                                                                    v_account_number :=
                                                                                                                                            pg_catalog.regexp_replace(
                                                                                                                                                        pg_catalog.btrim(p_account_number),
                                                                                                                                                                    '[^0-9]',
                                                                                                                                                                                '',
                                                                                                                                                                                            'g'
                                                                                                                                                                                                    );

                                                                                                                                                                                                        IF v_account_number !~ '^[0-9]{10}$' THEN
                                                                                                                                                                                                                RAISE EXCEPTION 'Invalid account number'
                                                                                                                                                                                                                            USING ERRCODE = '22023';
                                                                                                                                                                                                                                END IF;

                                                                                                                                                                                                                                    IF NOT public.is_business_owner(p_business_id)
                                                                                                                                                                                                                                           OR NOT EXISTS (
                                                                                                                                                                                                                                                      SELECT 1
                                                                                                                                                                                                                                                                 FROM public.employees e
                                                                                                                                                                                                                                                                            WHERE e.id = p_employee_id
                                                                                                                                                                                                                                                                                         AND e.business_id = p_business_id
                                                                                                                                                                                                                                                                                                ) THEN
                                                                                                                                                                                                                                                                                                        RAISE EXCEPTION 'Unable to save bank details'
                                                                                                                                                                                                                                                                                                                    USING ERRCODE = '42501';
                                                                                                                                                                                                                                                                                                                        END IF;

                                                                                                                                                                                                                                                                                                                            -- KEEP the , 1 - function needs 2 args
                                                                                                                                                                                                                                                                                                                                v_encrypted_payload :=
                                                                                                                                                                                                                                                                                                                                        private.encrypt_bank_payload(
                                                                                                                                                                                                                                                                                                                                                    pg_catalog.jsonb_build_object(
                                                                                                                                                                                                                                                                                                                                                                    'bank_name', pg_catalog.btrim(p_bank_name),
                                                                                                                                                                                                                                                                                                                                                                                    'account_name', pg_catalog.btrim(p_account_name),
                                                                                                                                                                                                                                                                                                                                                                                                    'account_number', v_account_number
                                                                                                                                                                                                                                                                                                                                                                                                                )::TEXT,
                                                                                                                                                                                                                                                                                                                                                                                                                            1
                                                                                                                                                                                                                                                                                                                                                                                                                                    );

                                                                                                                                                                                                                                                                                                                                                                                                                                        INSERT INTO public.employee_bank_details (
                                                                                                                                                                                                                                                                                                                                                                                                                                                employee_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                        business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                encrypted_payload,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                        account_number_last4,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                encryption_key_version,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        created_by,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                updated_at
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        VALUES (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                p_employee_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        p_business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                v_encrypted_payload,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        pg_catalog.right(v_account_number, 4),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                1,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        auth.uid(),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                pg_catalog.now()
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        ON CONFLICT (employee_id)
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            DO UPDATE SET
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    encrypted_payload = EXCLUDED.encrypted_payload,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            account_number_last4 = EXCLUDED.account_number_last4,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    encryption_key_version = EXCLUDED.encryption_key_version,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            updated_at = pg_catalog.now();

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            $function$
;

CREATE OR REPLACE FUNCTION public.archive_employee(p_business_id uuid, p_employee_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_archived_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can archive employees' using errcode = '42501';
  end if;

  if p_reason is null or char_length(btrim(p_reason)) < 10 then
    raise exception 'Please provide an archive reason of at least 10 characters' using errcode = '22023';
  end if;

  select e.archived_at
    into v_archived_at
    from public.employees e
   where e.id = p_employee_id
     and e.business_id = p_business_id
   for update;

  if not found then
    raise exception 'Employee not found in this business' using errcode = 'P0002';
  end if;

  if v_archived_at is not null then
    raise exception 'This employee is already archived' using errcode = '22023';
  end if;

  update public.employees
     set status = 'inactive',
         archived_at = now(),
         archived_reason = btrim(p_reason),
         updated_at = now()
   where id = p_employee_id
     and business_id = p_business_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.create_business_with_owner(p_name text, p_email text, p_phone text, p_address text, p_city text, p_state text, p_industry text, p_company_size text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
                                DECLARE
                                    v_user_id UUID;
                                        v_business_id UUID;
                                        BEGIN
                                            v_user_id := auth.uid();

                                                IF v_user_id IS NULL THEN
                                                        RAISE EXCEPTION 'Not authenticated'
                                                                    USING ERRCODE = '28000';
                                                                        END IF;

                                                                            IF p_name IS NULL
                                                                                   OR pg_catalog.char_length(pg_catalog.btrim(p_name)) = 0
                                                                                       THEN
                                                                                               RAISE EXCEPTION 'Business name is required'
                                                                                                           USING ERRCODE = '22023';
                                                                                                               END IF;

                                                                                                                   INSERT INTO public.businesses (
                                                                                                                           name,
                                                                                                                                   email,
                                                                                                                                           phone,
                                                                                                                                                   address,
                                                                                                                                                           city,
                                                                                                                                                                   state,
                                                                                                                                                                           industry,
                                                                                                                                                                                   company_size,
                                                                                                                                                                                           currency,
                                                                                                                                                                                                   created_by
                                                                                                                                                                                                       )
                                                                                                                                                                                                           VALUES (
                                                                                                                                                                                                                   pg_catalog.btrim(p_name),
                                                                                                                                                                                                                           p_email,
                                                                                                                                                                                                                                   p_phone,
                                                                                                                                                                                                                                           p_address,
                                                                                                                                                                                                                                                   p_city,
                                                                                                                                                                                                                                                           p_state,
                                                                                                                                                                                                                                                                   p_industry,
                                                                                                                                                                                                                                                                           p_company_size,
                                                                                                                                                                                                                                                                                   'NGN',
                                                                                                                                                                                                                                                                                           v_user_id
                                                                                                                                                                                                                                                                                               )
                                                                                                                                                                                                                                                                                                   RETURNING id INTO v_business_id;

                                                                                                                                                                                                                                                                                                       INSERT INTO public.business_members (
                                                                                                                                                                                                                                                                                                               business_id,
                                                                                                                                                                                                                                                                                                                       user_id,
                                                                                                                                                                                                                                                                                                                               role,
                                                                                                                                                                                                                                                                                                                                       added_by
                                                                                                                                                                                                                                                                                                                                           )
                                                                                                                                                                                                                                                                                                                                               VALUES (
                                                                                                                                                                                                                                                                                                                                                       v_business_id,
                                                                                                                                                                                                                                                                                                                                                               v_user_id,
                                                                                                                                                                                                                                                                                                                                                                       'owner',
                                                                                                                                                                                                                                                                                                                                                                               v_user_id
                                                                                                                                                                                                                                                                                                                                                                                   );

                                                                                                                                                                                                                                                                                                                                                                                       RETURN v_business_id;
                                                                                                                                                                                                                                                                                                                                                                                       END;
                                                                                                                                                                                                                                                                                                                                                                                       $function$
;

CREATE OR REPLACE FUNCTION public.create_employee(p_business_id uuid, p_full_name text, p_email text, p_phone text, p_job_title text, p_department text, p_employment_type text, p_salary_kobo bigint, p_pay_frequency text, p_custom_interval_value integer, p_custom_interval_unit text, p_start_date date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

                                                DECLARE
                                                    v_user_id UUID;
                                                        v_employee_id UUID;
                                                            v_email TEXT;
                                                                v_constraint_name TEXT;

                                                                BEGIN

                                                                    -- Authentication
                                                                        v_user_id := auth.uid();

                                                                            IF v_user_id IS NULL THEN
                                                                                    RAISE EXCEPTION 'Authentication required'
                                                                                                USING ERRCODE = '28000';
                                                                                                    END IF;

                                                                                                        -- Business ownership
                                                                                                            IF p_business_id IS NULL
                                                                                                                   OR NOT public.is_business_owner(p_business_id) THEN
                                                                                                                           RAISE EXCEPTION
                                                                                                                                       'You are not authorised to add employees to this business'
                                                                                                                                                   USING ERRCODE = '42501';
                                                                                                                                                       END IF;

                                                                                                                                                           -- Required full name
                                                                                                                                                               IF p_full_name IS NULL OR BTRIM(p_full_name) = '' THEN
                                                                                                                                                                       RAISE EXCEPTION 'Employee full name is required'
                                                                                                                                                                                   USING ERRCODE = '22023';
                                                                                                                                                                                       END IF;

                                                                                                                                                                                           -- Employment type
                                                                                                                                                                                               IF p_employment_type IS NULL
                                                                                                                                                                                                      OR p_employment_type NOT IN (
                                                                                                                                                                                                                 'full-time',
                                                                                                                                                                                                                            'part-time',
                                                                                                                                                                                                                                       'contract'
                                                                                                                                                                                                                                              ) THEN
                                                                                                                                                                                                                                                      RAISE EXCEPTION 'Invalid employment type'
                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                      END IF;

                                                                                                                                                                                                                                                                          -- Salary validation
                                                                                                                                                                                                                                                                              IF p_salary_kobo IS NULL OR p_salary_kobo < 0 THEN
                                                                                                                                                                                                                                                                                      RAISE EXCEPTION 'Salary must be zero or greater'
                                                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                      END IF;

                                                                                                                                                                                                                                                                                                          -- Salary frequency validation
                                                                                                                                                                                                                                                                                                              IF p_pay_frequency IS NULL
                                                                                                                                                                                                                                                                                                                     OR p_pay_frequency NOT IN (
                                                                                                                                                                                                                                                                                                                                'daily',
                                                                                                                                                                                                                                                                                                                                           'weekly',
                                                                                                                                                                                                                                                                                                                                                      'monthly',
                                                                                                                                                                                                                                                                                                                                                                 'quarterly',
                                                                                                                                                                                                                                                                                                                                                                            'custom'
                                                                                                                                                                                                                                                                                                                                                                                   ) THEN
                                                                                                                                                                                                                                                                                                                                                                                           RAISE EXCEPTION 'Invalid salary frequency'
                                                                                                                                                                                                                                                                                                                                                                                                       USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                           END IF;

                                                                                                                                                                                                                                                                                                                                                                                                               -- Custom interval validation
                                                                                                                                                                                                                                                                                                                                                                                                                   IF p_pay_frequency = 'custom' THEN

                                                                                                                                                                                                                                                                                                                                                                                                                           IF p_custom_interval_value IS NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                      OR p_custom_interval_unit IS NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE EXCEPTION 'Custom salary interval is required'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  IF NOT (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              CASE p_custom_interval_unit
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              WHEN 'hours' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_custom_interval_value BETWEEN 24 AND 17520
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  WHEN 'days' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_custom_interval_value BETWEEN 1 AND 730
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      WHEN 'weeks' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          p_custom_interval_value BETWEEN 1 AND 104
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          WHEN 'months' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_custom_interval_value BETWEEN 1 AND 24
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              WHEN 'years' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_custom_interval_value BETWEEN 1 AND 2
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  ELSE FALSE
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              END
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      ) THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  'Custom interval must be between 24 hours and 2 years'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              ELSE

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      IF p_custom_interval_value IS NOT NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 OR p_custom_interval_unit IS NOT NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             'Custom interval is only allowed for custom frequency'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             -- Normalize email
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 v_email := NULLIF(LOWER(BTRIM(p_email)), '');

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     -- Validate email when provided
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         IF v_email IS NOT NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                AND v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        RAISE EXCEPTION 'Please provide a valid email address'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    USING ERRCODE = '22023';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            -- Friendly duplicate email check
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                IF v_email IS NOT NULL AND EXISTS (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        SELECT 1
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                FROM public.employees e
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        WHERE e.business_id = p_business_id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  AND LOWER(BTRIM(e.email)) = v_email
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      ) THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          'An employee with this email already exists in this business'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      USING ERRCODE = '23505';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              -- Insert employee
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  BEGIN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          INSERT INTO public.employees (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  full_name,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              email,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          phone,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      job_title,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  department,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              employment_type,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          salary_kobo,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      pay_frequency,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  custom_interval_value,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              custom_interval_unit,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          start_date,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      status,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  created_by
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  VALUES (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          BTRIM(p_full_name),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      v_email,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  NULLIF(BTRIM(p_phone), ''),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              NULLIF(BTRIM(p_job_title), ''),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          NULLIF(BTRIM(p_department), ''),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_employment_type,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_salary_kobo,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_pay_frequency,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          p_custom_interval_value,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_custom_interval_unit,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  p_start_date,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              'active',
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          v_user_id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          RETURNING id INTO v_employee_id;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      WHEN unique_violation THEN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  GET STACKED DIAGNOSTICS
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  v_constraint_name = CONSTRAINT_NAME;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              IF v_constraint_name =
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              'employees_business_email_unique_idx' THEN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              RAISE EXCEPTION
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  'An employee with this email already exists in this business'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      USING ERRCODE = '23505';

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  ELSE
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  END;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      RETURN v_employee_id;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      $function$
;

CREATE OR REPLACE FUNCTION public.create_employee(p_business_id uuid, p_full_name text, p_email text, p_phone text, p_job_title text, p_department text, p_employment_type text, p_salary_kobo bigint, p_start_date date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          BEGIN

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              RETURN public.create_employee(
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_business_id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_full_name,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_email,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_phone,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_job_title,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_department,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      p_employment_type,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_salary_kobo,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      'monthly',
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              NULL,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      NULL,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              p_start_date
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  );

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  $function$
;

CREATE OR REPLACE FUNCTION public.get_business_financial_overview(p_business_id uuid, p_days integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_days integer;
  v_start date;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  if p_days is null or p_days not in (7,30,90) then
    raise exception 'Invalid period. Choose 7, 30 or 90 days.';
  end if;
  v_days := p_days;
  if not exists (select 1 from public.businesses b where b.id=p_business_id and b.currency='NGN') then
    raise exception 'Business not found or unsupported currency';
  end if;
  v_start := current_date - (v_days - 1);

  select jsonb_build_object(
    'days',v_days,
    'summary',jsonb_build_object(
      'total_income_kobo',coalesce(sum(t.amount_kobo) filter (where t.transaction_type='income'),0),
      'total_expenses_kobo',coalesce(sum(t.amount_kobo) filter (where t.transaction_type='expense'),0),
      'transaction_count',count(t.id),
      'net_kobo',coalesce(sum(t.amount_kobo) filter (where t.transaction_type='income'),0)
        - coalesce(sum(t.amount_kobo) filter (where t.transaction_type='expense'),0)
    ),
    'trend',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'date',to_char(d.day::date,'YYYY-MM-DD'),
        'income_kobo',coalesce(x.income_kobo,0),
        'expense_kobo',coalesce(x.expense_kobo,0),
        'net_kobo',coalesce(x.income_kobo,0)-coalesce(x.expense_kobo,0)
      ) order by d.day),'[]'::jsonb)
      from generate_series(v_start,current_date,interval '1 day') as d(day)
      left join (
        select transaction_date,
          sum(amount_kobo) filter (where transaction_type='income') as income_kobo,
          sum(amount_kobo) filter (where transaction_type='expense') as expense_kobo
        from private.business_transactions
        where business_id=p_business_id and status='completed'
          and transaction_date between v_start and current_date
        group by transaction_date
      ) x on x.transaction_date=d.day::date
    ),
    'channels',(
      select coalesce(jsonb_agg(jsonb_build_object('payment_method',c.payment_method,'amount_kobo',c.amount_kobo) order by c.amount_kobo desc),'[]'::jsonb)
      from (
        select payment_method,sum(amount_kobo) as amount_kobo
        from private.business_transactions
        where business_id=p_business_id and status='completed' and transaction_type='income'
          and transaction_date between v_start and current_date
        group by payment_method
      ) c
    ),
    'transactions',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'id',r.id,'transaction_type',r.transaction_type,'amount_kobo',r.amount_kobo,
        'payment_method',r.payment_method,'category',r.category,'description',r.description,
        'transaction_date',r.transaction_date,'status',r.status,'created_at',r.created_at,
        'correction_of_transaction_id',r.correction_of_transaction_id
      ) order by r.transaction_date desc,r.created_at desc),'[]'::jsonb)
      from (
        select * from private.business_transactions
        where business_id=p_business_id and transaction_date between v_start and current_date
        order by transaction_date desc,created_at desc limit 30
      ) r
    )
  ) into v_result
  from private.business_transactions t
  where t.business_id=p_business_id and t.status='completed'
    and t.transaction_date between v_start and current_date;

  return v_result;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.get_employee_bank_details(p_business_id uuid, p_employee_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
        DECLARE
            v_bank_record public.employee_bank_details%ROWTYPE;
                v_decrypted_payload JSONB;
                BEGIN
                    -- Verify authenticated user
                        IF auth.uid() IS NULL THEN
                                RAISE EXCEPTION 'Unable to retrieve bank details'
                                            USING ERRCODE = '42501';
                                                END IF;

                                                    IF p_business_id IS NULL OR p_employee_id IS NULL THEN
                                                            RAISE EXCEPTION 'Required information is missing'
                                                                        USING ERRCODE = '22023';
                                                                            END IF;

                                                                                -- Verify business ownership
                                                                                    IF NOT public.is_business_owner(p_business_id) THEN
                                                                                            RAISE EXCEPTION 'Unable to retrieve bank details'
                                                                                                        USING ERRCODE = '42501';
                                                                                                            END IF;

                                                                                                                -- Retrieve the employee's bank record
                                                                                                                    SELECT *
                                                                                                                        INTO v_bank_record
                                                                                                                            FROM public.employee_bank_details
                                                                                                                                WHERE business_id = p_business_id
                                                                                                                                      AND employee_id = p_employee_id;

                                                                                                                                          IF NOT FOUND THEN
                                                                                                                                                  RAISE EXCEPTION 'Bank details not found'
                                                                                                                                                              USING ERRCODE = 'P0002';
                                                                                                                                                                  END IF;

                                                                                                                                                                      -- Decrypt using the stored key version
                                                                                                                                                                          v_decrypted_payload :=
                                                                                                                                                                                  private.decrypt_bank_payload(
                                                                                                                                                                                              v_bank_record.encrypted_payload,
                                                                                                                                                                                                          v_bank_record.encryption_key_version
                                                                                                                                                                                                                  )::JSONB;

                                                                                                                                                                                                                      -- Record successful decryption in the audit log
                                                                                                                                                                                                                          PERFORM private.log_bank_details_decrypt_read(
                                                                                                                                                                                                                                  p_business_id,
                                                                                                                                                                                                                                          p_employee_id,
                                                                                                                                                                                                                                                  v_bank_record.encryption_key_version
                                                                                                                                                                                                                                                      );

                                                                                                                                                                                                                                                          -- Return decrypted details and metadata
                                                                                                                                                                                                                                                              RETURN v_decrypted_payload ||
                                                                                                                                                                                                                                                                      pg_catalog.jsonb_build_object(
                                                                                                                                                                                                                                                                                  'account_number_last4',
                                                                                                                                                                                                                                                                                              v_bank_record.account_number_last4,
                                                                                                                                                                                                                                                                                                          'updated_at',
                                                                                                                                                                                                                                                                                                                      v_bank_record.updated_at
                                                                                                                                                                                                                                                                                                                              );
                                                                                                                                                                                                                                                                                                                              END;
                                                                                                                                                                                                                                                                                                                              $function$
;

CREATE OR REPLACE FUNCTION public.get_my_businesses()
 RETURNS TABLE(business_id uuid, business_name text, business_email text, business_phone text, business_city text, business_state text, currency text, member_role text, business_created_at timestamp with time zone, verification_status text, verification_submitted_at timestamp with time zone, verified_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                DECLARE
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    v_user_id UUID;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    BEGIN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        v_user_id := auth.uid();

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            IF v_user_id IS NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    RAISE EXCEPTION 'Not authenticated.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                USING ERRCODE = '28000';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        RETURN QUERY
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            SELECT
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    b.id,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            b.name,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    b.email,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            b.phone,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    b.city,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            b.state,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    b.currency,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            bm.role,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    b.created_at,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            b.verification_status,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    b.verification_submitted_at,
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            b.verified_at
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                FROM public.businesses AS b
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    INNER JOIN public.business_members AS bm
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            ON bm.business_id = b.id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                WHERE bm.user_id = v_user_id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    ORDER BY b.created_at DESC, b.id;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    $function$
;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
          begin
            insert into public.profiles (
                id,
                    full_name,
                        business_name,
                            email
                              )
                                values (
                                    new.id,
                                        nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''),
                                            nullif(btrim(new.raw_user_meta_data ->> 'business_name'), ''),
                                                new.email
                                                  )
                                                    on conflict (id) do nothing;

                                                      return new;
                                                      end;
                                                      $function$
;

CREATE OR REPLACE FUNCTION public.is_business_member(p_business_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
      SELECT 1
          FROM public.business_members AS bm
              WHERE bm.business_id = p_business_id
                    AND bm.user_id = auth.uid()
                      );
                      $function$
;

CREATE OR REPLACE FUNCTION public.is_business_owner(p_business_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
                        SELECT EXISTS (
                            SELECT 1
                                FROM public.business_members AS bm
                                    WHERE bm.business_id = p_business_id
                                          AND bm.user_id = auth.uid()
                                                AND bm.role = 'owner'
                                                  );
                                                  $function$
;

CREATE OR REPLACE FUNCTION public.list_archived_employees(p_business_id uuid)
 RETURNS TABLE(id uuid, business_id uuid, full_name text, email text, phone text, job_title text, department text, employment_type text, salary_kobo bigint, pay_frequency text, custom_interval_value integer, custom_interval_unit text, start_date date, status text, archived_at timestamp with time zone, archived_reason text, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can view archived employee records' using errcode = '42501';
  end if;

  return query
    select e.id, e.business_id, e.full_name, e.email, e.phone,
           e.job_title, e.department, e.employment_type, e.salary_kobo,
           e.pay_frequency, e.custom_interval_value, e.custom_interval_unit,
           e.start_date, e.status, e.archived_at, e.archived_reason,
           e.created_at, e.updated_at
      from public.employees e
     where e.business_id = p_business_id
       and e.archived_at is not null
     order by e.archived_at desc, e.id asc;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_employees(p_business_id uuid)
 RETURNS TABLE(id uuid, business_id uuid, full_name text, email text, phone text, job_title text, department text, employment_type text, salary_kobo bigint, pay_frequency text, custom_interval_value integer, custom_interval_unit text, start_date date, status text, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_business_id is null or not public.is_business_member(p_business_id) then
    raise exception 'You are not authorised to view employees in this business'
      using errcode = '42501';
  end if;

  return query
  select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,
         e.employment_type,
         case when public.is_business_owner(p_business_id) then e.salary_kobo else null::bigint end,
         case when public.is_business_owner(p_business_id) then e.pay_frequency else null::text end,
         case when public.is_business_owner(p_business_id) then e.custom_interval_value else null::integer end,
         case when public.is_business_owner(p_business_id) then e.custom_interval_unit else null::text end,
         e.start_date,e.status,e.created_at,e.updated_at
  from public.employees e
  where e.business_id=p_business_id and e.archived_at is null
  order by e.created_at desc,e.id asc;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_employees_owner(p_business_id uuid)
 RETURNS TABLE(id uuid, business_id uuid, full_name text, email text, phone text, job_title text, department text, employment_type text, salary_kobo bigint, pay_frequency text, custom_interval_value integer, custom_interval_unit text, start_date date, status text, archived_at timestamp with time zone, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'You are not authorised to view payroll information'
      using errcode = '42501';
  end if;

  return query
  select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,
         e.employment_type,e.salary_kobo,e.pay_frequency,e.custom_interval_value,
         e.custom_interval_unit,e.start_date,e.status,e.archived_at,e.created_at,e.updated_at
  from public.employees e
  where e.business_id=p_business_id and e.archived_at is null
  order by e.created_at desc,e.id asc;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_employees_safe(p_business_id uuid, p_include_archived boolean DEFAULT false)
 RETURNS TABLE(id uuid, business_id uuid, full_name text, email text, phone text, job_title text, department text, employment_type text, start_date date, status text, archived_at timestamp with time zone, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;
  if p_business_id is null or not public.is_business_member(p_business_id) then
    raise exception 'You are not authorised to view employees in this business'
      using errcode = '42501';
  end if;
  return query
  select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,
         e.employment_type,e.start_date,e.status,e.archived_at,e.created_at,e.updated_at
  from public.employees e
  where e.business_id=p_business_id
    and (p_include_archived or e.archived_at is null)
  order by e.created_at desc,e.id asc;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.protect_business_verification()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            BEGIN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                IF TG_OP = 'INSERT' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        IF current_user <> 'postgres'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   AND (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  NEW.verification_status <> 'unverified'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 OR NEW.verification_submitted_at IS NOT NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                OR NEW.verified_at IS NOT NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               RAISE EXCEPTION 'Verification fields cannot be set directly.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               USING ERRCODE = '42501';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               RETURN NEW;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       IF (
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               NEW.verification_status IS DISTINCT FROM OLD.verification_status
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       OR NEW.verification_submitted_at IS DISTINCT FROM OLD.verification_submitted_at
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               OR NEW.verified_at IS DISTINCT FROM OLD.verified_at
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   )
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       AND current_user <> 'postgres'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   RAISE EXCEPTION 'Verification fields cannot be changed directly.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               USING ERRCODE = '42501';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       RETURN NEW;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       $function$
;

CREATE OR REPLACE FUNCTION public.record_business_transaction(p_business_id uuid, p_transaction_type text, p_amount_kobo bigint, p_payment_method text, p_category text, p_transaction_date date, p_description text DEFAULT NULL::text, p_idempotency_key text DEFAULT NULL::text, p_correction_of_transaction_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_id uuid;
  v_row jsonb;
  v_key text := coalesce(nullif(btrim(p_idempotency_key),''),gen_random_uuid()::text);
  v_existing private.business_transactions%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  if p_transaction_type not in ('income','expense') then raise exception 'Choose income or expense'; end if;
  if p_amount_kobo is null or p_amount_kobo <= 0 then raise exception 'Amount must be greater than zero'; end if;
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_transaction_date is null or p_transaction_date > current_date then raise exception 'Transaction date cannot be in the future'; end if;
  if p_description is not null and char_length(p_description) > 500 then raise exception 'Description is too long'; end if;
  if char_length(v_key) not between 8 and 128 then raise exception 'Invalid idempotency key'; end if;
  if not exists (select 1 from public.businesses b where b.id=p_business_id and b.currency='NGN') then
    raise exception 'Business not found or unsupported currency';
  end if;

  if p_correction_of_transaction_id is not null and not exists (
    select 1 from private.business_transactions original
    where original.id=p_correction_of_transaction_id
      and original.business_id=p_business_id and original.status='voided'
  ) then
    raise exception 'A correction must link to a voided transaction in this business';
  end if;

  insert into private.business_transactions (
    business_id,transaction_type,amount_kobo,payment_method,category,
    description,transaction_date,created_by,idempotency_key,correction_of_transaction_id
  ) values (
    p_business_id,p_transaction_type,p_amount_kobo,p_payment_method,btrim(p_category),
    nullif(btrim(coalesce(p_description,'')),''),p_transaction_date,v_user,v_key,
    p_correction_of_transaction_id
  )
  on conflict do nothing
  returning id into v_id;

  if v_id is null then
    select * into v_existing
    from private.business_transactions
    where business_id=p_business_id and idempotency_key=v_key;
    if v_existing.id is null then
      raise exception 'Transaction could not be recorded because of a conflicting record';
    end if;
    if v_existing.transaction_type is distinct from p_transaction_type
       or v_existing.amount_kobo is distinct from p_amount_kobo
       or v_existing.payment_method is distinct from p_payment_method
       or v_existing.category is distinct from btrim(p_category)
       or v_existing.transaction_date is distinct from p_transaction_date
       or v_existing.description is distinct from nullif(btrim(coalesce(p_description,'')),'')
       or v_existing.correction_of_transaction_id is distinct from p_correction_of_transaction_id then
      raise exception 'This idempotency key was already used for different transaction details';
    end if;
    return v_existing.id;
  end if;

  select to_jsonb(t) into v_row from private.business_transactions t where t.id=v_id;
  insert into private.business_financial_audit_log (
    business_id,transaction_id,actor_user_id,operation,after_record
  ) values (p_business_id,v_id,v_user,'CREATE',v_row);
  return v_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.restore_employee(p_business_id uuid, p_employee_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_archived_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can restore employees' using errcode = '42501';
  end if;

  select e.archived_at
    into v_archived_at
    from public.employees e
   where e.id = p_employee_id
     and e.business_id = p_business_id
   for update;

  if not found then
    raise exception 'Employee not found in this business' using errcode = 'P0002';
  end if;

  if v_archived_at is null then
    raise exception 'This employee is not archived' using errcode = '22023';
  end if;

  update public.employees
     set status = 'inactive',
         archived_at = null,
         archived_reason = null,
         updated_at = now()
   where id = p_employee_id
     and business_id = p_business_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.rls_auto_enable()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.set_employee_status(p_business_id uuid, p_employee_id uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_archived_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_status not in ('active', 'inactive') then
    raise exception 'Status must be active or inactive' using errcode = '22023';
  end if;

  if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can change employee status' using errcode = '42501';
  end if;

  select e.archived_at
    into v_archived_at
    from public.employees e
   where e.id = p_employee_id
     and e.business_id = p_business_id
   for update;

  if not found then
    raise exception 'Employee not found in this business' using errcode = 'P0002';
  end if;

  if v_archived_at is not null then
    raise exception 'Restore this archived employee before changing status' using errcode = '22023';
  end if;

  update public.employees
     set status = p_status,
         updated_at = now()
   where id = p_employee_id
     and business_id = p_business_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.submit_business_verification(p_business_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           DECLARE
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               v_status TEXT;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               BEGIN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   IF auth.uid() IS NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           RAISE EXCEPTION 'Not authenticated.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       USING ERRCODE = '28000';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               IF p_business_id IS NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      OR NOT public.is_business_owner(p_business_id)
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  RAISE EXCEPTION 'Business not found or owner access denied.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              USING ERRCODE = '42501';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      SELECT b.verification_status
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          INTO v_status
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              FROM public.businesses AS b
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  WHERE b.id = p_business_id;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      IF v_status IS NULL THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              RAISE EXCEPTION 'Business not found or owner access denied.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          USING ERRCODE = '42501';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  IF v_status = 'pending' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          RAISE EXCEPTION 'Verification is already pending.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      USING ERRCODE = 'P0001';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              IF v_status = 'verified' THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      RAISE EXCEPTION 'Business is already verified.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  USING ERRCODE = 'P0001';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          UPDATE public.businesses
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              SET
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      verification_status = 'pending',
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              verification_submitted_at = pg_catalog.now(),
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      verified_at = NULL
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          WHERE id = p_business_id
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                AND verification_status IN ('unverified', 'rejected');

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    IF NOT FOUND THEN
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            RAISE EXCEPTION 'Verification submission could not be completed.'
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        USING ERRCODE = 'P0001';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            END IF;

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                RETURN 'pending';
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                END;
                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                $function$
;

CREATE OR REPLACE FUNCTION public.update_business_registration(p_business_id uuid, p_name text, p_email text, p_phone text, p_address text, p_city text, p_state text, p_industry text, p_company_size text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_user_id uuid;
  v_updated_id uuid;
  v_registration_changed boolean;
begin
  v_user_id := auth.uid();

  if v_user_id is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  if p_business_id is null then
    raise exception 'Business ID is required' using errcode = '22023';
  end if;

  if nullif(pg_catalog.btrim(p_name), '') is null
     or nullif(pg_catalog.btrim(p_phone), '') is null
     or nullif(pg_catalog.btrim(p_address), '') is null
     or nullif(pg_catalog.btrim(p_city), '') is null
     or nullif(pg_catalog.btrim(p_state), '') is null
     or nullif(pg_catalog.btrim(p_industry), '') is null
     or nullif(pg_catalog.btrim(p_company_size), '') is null then
    raise exception 'Complete all required business registration fields'
      using errcode = '22023';
  end if;

  if p_email is not null
     and pg_catalog.btrim(p_email) <> ''
     and p_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' then
    raise exception 'Business email is invalid' using errcode = '22023';
  end if;

  update public.businesses as b
  set
    name = pg_catalog.btrim(p_name),
    email = nullif(pg_catalog.btrim(p_email), ''),
    phone = pg_catalog.btrim(p_phone),
    address = pg_catalog.btrim(p_address),
    city = pg_catalog.btrim(p_city),
    state = pg_catalog.btrim(p_state),
    industry = pg_catalog.btrim(p_industry),
    company_size = pg_catalog.btrim(p_company_size),
    verification_status = case
      when (
        b.name,
        b.email,
        b.phone,
        b.address,
        b.city,
        b.state,
        b.industry,
        b.company_size
      ) is distinct from (
        pg_catalog.btrim(p_name),
        nullif(pg_catalog.btrim(p_email), ''),
        pg_catalog.btrim(p_phone),
        pg_catalog.btrim(p_address),
        pg_catalog.btrim(p_city),
        pg_catalog.btrim(p_state),
        pg_catalog.btrim(p_industry),
        pg_catalog.btrim(p_company_size)
      ) then 'unverified'
      else b.verification_status
    end,
    verification_submitted_at = case
      when (
        b.name,
        b.email,
        b.phone,
        b.address,
        b.city,
        b.state,
        b.industry,
        b.company_size
      ) is distinct from (
        pg_catalog.btrim(p_name),
        nullif(pg_catalog.btrim(p_email), ''),
        pg_catalog.btrim(p_phone),
        pg_catalog.btrim(p_address),
        pg_catalog.btrim(p_city),
        pg_catalog.btrim(p_state),
        pg_catalog.btrim(p_industry),
        pg_catalog.btrim(p_company_size)
      ) then null
      else b.verification_submitted_at
    end,
    verified_at = case
      when (
        b.name,
        b.email,
        b.phone,
        b.address,
        b.city,
        b.state,
        b.industry,
        b.company_size
      ) is distinct from (
        pg_catalog.btrim(p_name),
        nullif(pg_catalog.btrim(p_email), ''),
        pg_catalog.btrim(p_phone),
        pg_catalog.btrim(p_address),
        pg_catalog.btrim(p_city),
        pg_catalog.btrim(p_state),
        pg_catalog.btrim(p_industry),
        pg_catalog.btrim(p_company_size)
      ) then null
      else b.verified_at
    end,
    updated_at = pg_catalog.now()
  where b.id = p_business_id
    and exists (
      select 1
      from public.business_members as bm
      where bm.business_id = b.id
        and bm.user_id = v_user_id
        and bm.role = 'owner'
    )
  returning b.id into v_updated_id;

  if v_updated_id is null then
    raise exception 'Business not found or current user is not its owner'
      using errcode = '42501';
  end if;

  return v_updated_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.update_business_transaction(p_business_id uuid, p_transaction_id uuid, p_transaction_type text, p_amount_kobo bigint, p_payment_method text, p_category text, p_transaction_date date, p_description text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
  v_old_type text;
  v_old_amount bigint;
  v_old_date date;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_reason is null or char_length(btrim(p_reason)) < 10 or char_length(p_reason) > 500 then
    raise exception 'Please provide an edit reason of at least 10 characters';
  end if;
  if p_description is not null and char_length(p_description) > 500 then raise exception 'Description is too long'; end if;

  select t.transaction_type,t.amount_kobo,t.transaction_date,to_jsonb(t)
    into v_old_type,v_old_amount,v_old_date,v_before
  from private.business_transactions t
  where t.id=p_transaction_id and t.business_id=p_business_id and t.status='completed'
  for update;

  if v_before is null then raise exception 'Transaction not found or already voided'; end if;
  if p_transaction_type is distinct from v_old_type
     or p_amount_kobo is distinct from v_old_amount
     or p_transaction_date is distinct from v_old_date then
    raise exception 'Amount, transaction type and date cannot be edited. Void the original and record a corrected transaction.';
  end if;

  update private.business_transactions
  set payment_method=p_payment_method,
      category=btrim(p_category),
      description=nullif(btrim(coalesce(p_description,'')),''),
      updated_by=v_user,
      updated_at=now()
  where id=p_transaction_id and business_id=p_business_id
  returning to_jsonb(private.business_transactions.*) into v_after;

  insert into private.business_financial_audit_log (
    business_id,transaction_id,actor_user_id,operation,reason,before_record,after_record
  ) values (
    p_business_id,p_transaction_id,v_user,'UPDATE_METADATA',btrim(p_reason),v_before,v_after
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.update_transaction_metadata(p_business_id uuid, p_transaction_id uuid, p_payment_method text, p_category text, p_description text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_description is not null and char_length(p_description)>500 then raise exception 'Description is too long'; end if;
  if p_reason is null or char_length(btrim(p_reason))<10 or char_length(p_reason)>500 then
    raise exception 'Please provide an edit reason of at least 10 characters';
  end if;

  select to_jsonb(t) into v_before
  from private.business_transactions t
  where t.id=p_transaction_id and t.business_id=p_business_id and t.status='completed'
  for update;
  if v_before is null then raise exception 'Transaction not found or already voided'; end if;

  update private.business_transactions
  set payment_method=p_payment_method,
      category=btrim(p_category),
      description=nullif(btrim(coalesce(p_description,'')),''),
      updated_by=v_user,
      updated_at=now()
  where id=p_transaction_id and business_id=p_business_id
  returning to_jsonb(private.business_transactions.*) into v_after;

  insert into private.business_financial_audit_log (
    business_id,transaction_id,actor_user_id,operation,reason,before_record,after_record
  ) values (
    p_business_id,p_transaction_id,v_user,'UPDATE_METADATA',btrim(p_reason),v_before,v_after
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.void_business_transaction(p_business_id uuid, p_transaction_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  if p_reason is null or char_length(btrim(p_reason)) < 10 or char_length(p_reason) > 500 then
    raise exception 'Please provide a reason of at least 10 characters';
  end if;
  select to_jsonb(t) into v_before
  from private.business_transactions t
  where t.id=p_transaction_id and t.business_id=p_business_id and t.status='completed'
  for update;
  if v_before is null then raise exception 'Transaction not found or already voided'; end if;
  update private.business_transactions
  set status='voided', voided_at=now(), void_reason=btrim(p_reason),
      updated_by=v_user, updated_at=now()
  where id=p_transaction_id and business_id=p_business_id
  returning to_jsonb(private.business_transactions.*) into v_after;
  insert into private.business_financial_audit_log (
    business_id, transaction_id, actor_user_id, operation, reason, before_record, after_record
  ) values (p_business_id,p_transaction_id,v_user,'VOID',btrim(p_reason),v_before,v_after);
end;
$function$
;

CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_new_user();

CREATE TRIGGER prevent_bank_audit_log_mutation BEFORE DELETE OR UPDATE ON private.bank_details_audit_log FOR EACH ROW EXECUTE FUNCTION private.prevent_audit_log_mutation();

CREATE TRIGGER protect_business_verification_trigger BEFORE INSERT OR UPDATE ON public.businesses FOR EACH ROW EXECUTE FUNCTION protect_business_verification();

CREATE TRIGGER employee_bank_details_audit_trigger AFTER INSERT OR UPDATE ON public.employee_bank_details FOR EACH ROW EXECUTE FUNCTION private.audit_bank_details_change();

create policy business_members_select_member on public.business_members as permissive for select to authenticated using (is_business_member(business_id));

create policy businesses_select_member on public.businesses as permissive for select to authenticated using (is_business_member(id));

create policy businesses_update_owner on public.businesses as permissive for update to authenticated using (is_business_owner(id)) with check (is_business_owner(id));

create policy bank_details_insert_owner on public.employee_bank_details as permissive for insert to authenticated with check (is_business_owner(business_id));

create policy bank_details_select_owner on public.employee_bank_details as permissive for select to authenticated using (is_business_owner(business_id));

create policy bank_details_update_owner on public.employee_bank_details as permissive for update to authenticated using (is_business_owner(business_id)) with check (is_business_owner(business_id));

create policy employees_insert_owner on public.employees as permissive for insert to authenticated with check (is_business_owner(business_id));

create policy employees_select_member on public.employees as permissive for select to authenticated using (is_business_member(business_id));

create policy employees_update_owner on public.employees as permissive for update to authenticated using (is_business_owner(business_id)) with check (is_business_owner(business_id));

create policy "Users can update own profile" on public.profiles as permissive for update to authenticated using ((auth.uid() = id)) with check ((auth.uid() = id));

create policy "Users can view own profile" on public.profiles as permissive for select to authenticated using ((auth.uid() = id));

grant REFERENCES, TRIGGER, TRUNCATE on table public.business_members to service_role;

grant SELECT on table public.business_members to authenticated;

grant REFERENCES, TRIGGER, TRUNCATE on table public.businesses to service_role;

grant SELECT on table public.businesses to authenticated;

grant REFERENCES, TRIGGER, TRUNCATE on table public.employee_bank_details to service_role;

grant SELECT on table public.employee_bank_details to authenticated;

grant REFERENCES, TRIGGER, TRUNCATE on table public.employees to service_role;

grant REFERENCES, TRIGGER, TRUNCATE on table public.profiles to service_role;

grant SELECT on table public.profiles to authenticated;

revoke all on all functions in schema public from public, anon, authenticated, service_role;

revoke all on all functions in schema private from public, anon, authenticated, service_role;

grant execute on function private.decrypt_bank_payload(p_encrypted bytea, p_key_version integer) to service_role;

grant execute on function private.encrypt_bank_payload(p_plaintext text, p_key_version integer) to service_role;

grant execute on function private.log_bank_details_decrypt_read(p_business_id uuid, p_employee_id uuid, p_key_version integer) to service_role;

grant execute on function public.add_employee_bank_details(p_business_id uuid, p_employee_id uuid, p_bank_name text, p_account_name text, p_account_number text) to authenticated;

grant execute on function public.archive_employee(p_business_id uuid, p_employee_id uuid, p_reason text) to authenticated;

grant execute on function public.create_business_with_owner(p_name text, p_email text, p_phone text, p_address text, p_city text, p_state text, p_industry text, p_company_size text) to authenticated;

grant execute on function public.create_employee(p_business_id uuid, p_full_name text, p_email text, p_phone text, p_job_title text, p_department text, p_employment_type text, p_salary_kobo bigint, p_pay_frequency text, p_custom_interval_value integer, p_custom_interval_unit text, p_start_date date) to authenticated;

grant execute on function public.create_employee(p_business_id uuid, p_full_name text, p_email text, p_phone text, p_job_title text, p_department text, p_employment_type text, p_salary_kobo bigint, p_start_date date) to authenticated;

grant execute on function public.get_business_financial_overview(p_business_id uuid, p_days integer) to authenticated;

grant execute on function public.get_employee_bank_details(p_business_id uuid, p_employee_id uuid) to authenticated;

grant execute on function public.get_my_businesses() to authenticated;

grant execute on function public.is_business_member(p_business_id uuid) to authenticated;

grant execute on function public.is_business_member(p_business_id uuid) to service_role;

grant execute on function public.is_business_owner(p_business_id uuid) to authenticated;

grant execute on function public.is_business_owner(p_business_id uuid) to service_role;

grant execute on function public.list_archived_employees(p_business_id uuid) to authenticated;

grant execute on function public.list_employees(p_business_id uuid) to authenticated;

grant execute on function public.list_employees_owner(p_business_id uuid) to authenticated;

grant execute on function public.list_employees_safe(p_business_id uuid, p_include_archived boolean) to authenticated;

grant execute on function public.record_business_transaction(p_business_id uuid, p_transaction_type text, p_amount_kobo bigint, p_payment_method text, p_category text, p_transaction_date date, p_description text, p_idempotency_key text, p_correction_of_transaction_id uuid) to authenticated;

grant execute on function public.restore_employee(p_business_id uuid, p_employee_id uuid) to authenticated;

grant execute on function public.set_employee_status(p_business_id uuid, p_employee_id uuid, p_status text) to authenticated;

grant execute on function public.submit_business_verification(p_business_id uuid) to authenticated;

grant execute on function public.update_business_registration(p_business_id uuid, p_name text, p_email text, p_phone text, p_address text, p_city text, p_state text, p_industry text, p_company_size text) to authenticated;

grant execute on function public.update_business_transaction(p_business_id uuid, p_transaction_id uuid, p_transaction_type text, p_amount_kobo bigint, p_payment_method text, p_category text, p_transaction_date date, p_description text, p_reason text) to authenticated;

grant execute on function public.update_transaction_metadata(p_business_id uuid, p_transaction_id uuid, p_payment_method text, p_category text, p_description text, p_reason text) to authenticated;

grant execute on function public.void_business_transaction(p_business_id uuid, p_transaction_id uuid, p_reason text) to authenticated;

alter table private.bank_details_audit_log enable row level security;

alter table private.business_financial_audit_log enable row level security;

alter table private.business_transactions enable row level security;

alter table public.business_members enable row level security;

alter table public.businesses enable row level security;

alter table public.employee_bank_details enable row level security;

alter table public.employees enable row level security;

alter table public.profiles enable row level security;

alter default privileges for role postgres in schema public revoke execute on functions from public;

alter default privileges for role postgres in schema private revoke execute on functions from public;

create event trigger ensure_rls on ddl_command_end when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO') execute function public.rls_auto_enable();

do $do$ begin if not exists (select 1 from vault.secrets where name='bank_payload_key_v1') then perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'bank_payload_key_v1','YEMZY PAY development-only employee bank encryption key'); end if; end $do$;
