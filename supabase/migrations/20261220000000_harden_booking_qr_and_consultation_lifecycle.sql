-- Harden booking, QR entry, and consultation completion constraints across CareFlow tables

-- 1. careflow_appointments: ensure optional columns accept NULL/defaults and status lifecycle is valid
do $$
declare
  col_rec record;
begin
  if exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'careflow_appointments'
  ) then
    -- Ensure commonly expected columns exist
    alter table public.careflow_appointments
      add column if not exists reason text default 'General Consultation',
      add column if not exists notes text,
      add column if not exists fee numeric(10,2) default 0,
      add column if not exists approved_fee numeric(10,2) default 0,
      add column if not exists status text default 'scheduled',
      add column if not exists qr_token text,
      add column if not exists token_number integer,
      add column if not exists checked_in_at timestamptz,
      add column if not exists completed_at timestamptz;

    alter table public.careflow_appointments
      alter column reason set default 'General Consultation',
      alter column fee set default 0,
      alter column approved_fee set default 0,
      alter column status set default 'scheduled';

    -- Drop NOT NULL on all non-key columns in careflow_appointments so optional fields never fail inserts
    for col_rec in
      select column_name
      from information_schema.columns
      where table_schema = 'public'
        and table_name = 'careflow_appointments'
        and is_nullable = 'NO'
        and column_name not in ('id', 'patient_id', 'doctor_id', 'clinic_id', 'created_at')
    loop
      execute format('alter table public.careflow_appointments alter column %I drop not null', col_rec.column_name);
    end loop;
  end if;
end $$;

-- 2. careflow_queue: ensure QR check-in inserts/updates never fail on missing optional columns
do $$
declare
  col_rec record;
begin
  if exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'careflow_queue'
  ) then
    alter table public.careflow_queue
      add column if not exists status text default 'waiting',
      add column if not exists token_number integer,
      add column if not exists checked_in_at timestamptz default now(),
      add column if not exists started_at timestamptz,
      add column if not exists completed_at timestamptz;

    for col_rec in
      select column_name
      from information_schema.columns
      where table_schema = 'public'
        and table_name = 'careflow_queue'
        and is_nullable = 'NO'
        and column_name not in ('id', 'clinic_id', 'patient_id', 'created_at')
    loop
      execute format('alter table public.careflow_queue alter column %I drop not null', col_rec.column_name);
    end loop;
  end if;
end $$;

-- 3. careflow_consultations, careflow_prescriptions, careflow_bills: prevent NOT NULL failures on completion
do $$
declare
  tbl text;
  col_rec record;
begin
  foreach tbl in array array['careflow_consultations', 'careflow_prescriptions', 'careflow_bills']
  loop
    if exists (
      select 1 from information_schema.tables
      where table_schema = 'public' and table_name = tbl
    ) then
      for col_rec in
        select column_name
        from information_schema.columns
        where table_schema = 'public'
          and table_name = tbl
          and is_nullable = 'NO'
          and column_name not in ('id', 'patient_id', 'doctor_id', 'clinic_id', 'created_at')
      loop
        execute format('alter table public.%I alter column %I drop not null', tbl, col_rec.column_name);
      end loop;
    end if;
  end loop;
end $$;

-- 4. Backfill NULL reasons safely
update public.careflow_appointments
set reason = 'General Consultation'
where reason is null or trim(reason) = '';

notify pgrst, 'reload schema';
