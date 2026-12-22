-- ============================================================================
-- CAREFLOW MIGRATION: Medicine Reminders, Extended Dose Logs & FCM Push Tokens
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261224000000
-- Strictly additive & idempotent. Preserves existing tables & RPCs cleanly.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. TABLE: public.medication_reminders
--    Stores BOTH doctor-added and patient-added medication reminders.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.medication_reminders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  added_by_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  source TEXT NOT NULL CHECK (source IN ('doctor', 'patient')),
  prescription_id UUID REFERENCES public.careflow_prescriptions(id) ON DELETE SET NULL,
  doctor_name TEXT,
  medicine_name TEXT NOT NULL,
  dosage TEXT NOT NULL DEFAULT '1 tablet',
  meal_instruction TEXT NOT NULL DEFAULT 'After food',
  reminder_times JSONB NOT NULL DEFAULT '["09:30","19:30"]'::jsonb,
  start_date DATE NOT NULL DEFAULT CURRENT_DATE,
  end_date DATE,
  grace_minutes INT NOT NULL DEFAULT 30 CHECK (grace_minutes >= 0),
  is_active BOOLEAN NOT NULL DEFAULT true,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_medication_reminders_patient_active
  ON public.medication_reminders (patient_id, is_active, start_date);

CREATE INDEX IF NOT EXISTS idx_medication_reminders_added_by
  ON public.medication_reminders (added_by_user_id)
  WHERE added_by_user_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_medication_reminders_prescription
  ON public.medication_reminders (prescription_id)
  WHERE prescription_id IS NOT NULL;

-- ============================================================================
-- 2. TABLE: public.medication_dose_logs (extend existing table safely)
--    Reuses CareFlow's existing medication_dose_logs without breaking legacy
--    queries using scheduled_time / adherence_id.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.medication_dose_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reminder_id UUID REFERENCES public.medication_reminders(id) ON DELETE CASCADE,
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  prescription_id UUID REFERENCES public.careflow_prescriptions(id) ON DELETE CASCADE,
  medicine_name TEXT NOT NULL DEFAULT 'Scheduled Medicine',
  dosage TEXT,
  scheduled_at TIMESTAMPTZ,
  scheduled_time TIMESTAMPTZ,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'scheduled', 'taken', 'missed', 'not_taken')),
  taken_at TIMESTAMPTZ,
  notified_missed_at TIMESTAMPTZ,
  reported_at TIMESTAMPTZ,
  notes TEXT,
  caretaker_notified BOOLEAN NOT NULL DEFAULT false,
  caretaker_name TEXT,
  caretaker_phone TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.medication_dose_logs
  ADD COLUMN IF NOT EXISTS reminder_id UUID REFERENCES public.medication_reminders(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS scheduled_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS notified_missed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS scheduled_time TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- Backfill scheduled_at from legacy scheduled_time where missing
UPDATE public.medication_dose_logs
SET scheduled_at = scheduled_time
WHERE scheduled_at IS NULL
  AND scheduled_time IS NOT NULL;

-- Backfill scheduled_time from scheduled_at where missing
UPDATE public.medication_dose_logs
SET scheduled_time = scheduled_at
WHERE scheduled_time IS NULL
  AND scheduled_at IS NOT NULL;

-- Ensure status CHECK supports 'pending', 'taken', 'missed' + legacy values
DO $$
DECLARE
  v_con_name text;
BEGIN
  FOR v_con_name IN (
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.medication_dose_logs'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%status%'
  ) LOOP
    EXECUTE 'ALTER TABLE public.medication_dose_logs DROP CONSTRAINT ' || quote_ident(v_con_name);
  END LOOP;
END $$;

ALTER TABLE public.medication_dose_logs
  ADD CONSTRAINT medication_dose_logs_status_check
  CHECK (status IN ('pending', 'scheduled', 'taken', 'missed', 'not_taken'));

-- Keep scheduled_at and scheduled_time synchronized automatically
CREATE OR REPLACE FUNCTION public.careflow_sync_dose_log_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.scheduled_at IS NULL AND NEW.scheduled_time IS NOT NULL THEN
    NEW.scheduled_at := NEW.scheduled_time;
  ELSIF NEW.scheduled_time IS NULL AND NEW.scheduled_at IS NOT NULL THEN
    NEW.scheduled_time := NEW.scheduled_at;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_dose_log_columns ON public.medication_dose_logs;
CREATE TRIGGER trg_sync_dose_log_columns
  BEFORE INSERT OR UPDATE ON public.medication_dose_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_sync_dose_log_columns();

CREATE UNIQUE INDEX IF NOT EXISTS idx_uq_dose_logs_reminder_scheduled_at
  ON public.medication_dose_logs (reminder_id, scheduled_at)
  WHERE reminder_id IS NOT NULL AND scheduled_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_dose_logs_missed_due
  ON public.medication_dose_logs (status, scheduled_at)
  WHERE status = 'pending' AND notified_missed_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_dose_logs_reminder_id
  ON public.medication_dose_logs (reminder_id)
  WHERE reminder_id IS NOT NULL;

-- ============================================================================
-- 3. TABLE: public.user_fcm_tokens
--    Stores FCM push tokens for patients and emergency contacts.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.user_fcm_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  fcm_token TEXT NOT NULL UNIQUE,
  device_platform TEXT NOT NULL DEFAULT 'android',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_fcm_tokens_user_id
  ON public.user_fcm_tokens (user_id);

-- Realtime publication (idempotent)
DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.medication_reminders;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.medication_dose_logs;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;

-- ============================================================================
-- 4. ROW LEVEL SECURITY (RLS)
-- ============================================================================

-- A) medication_reminders
ALTER TABLE public.medication_reminders ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.medication_reminders TO authenticated, service_role;

DROP POLICY IF EXISTS "Patients can read own reminders" ON public.medication_reminders;
CREATE POLICY "Patients can read own reminders"
  ON public.medication_reminders
  FOR SELECT
  TO authenticated
  USING (patient_id = auth.uid());

DROP POLICY IF EXISTS "Patients can insert own reminders" ON public.medication_reminders;
CREATE POLICY "Patients can insert own reminders"
  ON public.medication_reminders
  FOR INSERT
  TO authenticated
  WITH CHECK (
    patient_id = auth.uid()
    AND source = 'patient'
    AND (added_by_user_id IS NULL OR added_by_user_id = auth.uid())
  );

DROP POLICY IF EXISTS "Patients can update own reminders" ON public.medication_reminders;
CREATE POLICY "Patients can update own reminders"
  ON public.medication_reminders
  FOR UPDATE
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Patients can delete own patient reminders" ON public.medication_reminders;
CREATE POLICY "Patients can delete own patient reminders"
  ON public.medication_reminders
  FOR DELETE
  TO authenticated
  USING (patient_id = auth.uid() AND source = 'patient');

DROP POLICY IF EXISTS "Doctors can read assigned patient reminders" ON public.medication_reminders;
CREATE POLICY "Doctors can read assigned patient reminders"
  ON public.medication_reminders
  FOR SELECT
  TO authenticated
  USING (
    added_by_user_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = medication_reminders.patient_id
        AND a.doctor_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_consultations c
      WHERE c.patient_id = medication_reminders.patient_id
        AND c.doctor_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_prescriptions p
      WHERE p.patient_id = medication_reminders.patient_id
        AND p.doctor_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "Doctors can insert reminders for assigned patients" ON public.medication_reminders;
CREATE POLICY "Doctors can insert reminders for assigned patients"
  ON public.medication_reminders
  FOR INSERT
  TO authenticated
  WITH CHECK (
    source = 'doctor'
    AND added_by_user_id = auth.uid()
    AND (
      public.careflow_has_active_access(patient_id, auth.uid())
      OR EXISTS (
        SELECT 1 FROM public.careflow_appointments a
        WHERE a.patient_id = medication_reminders.patient_id
          AND a.doctor_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_consultations c
        WHERE c.patient_id = medication_reminders.patient_id
          AND c.doctor_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_prescriptions p
        WHERE p.patient_id = medication_reminders.patient_id
          AND p.doctor_id = auth.uid()
      )
    )
  );

DROP POLICY IF EXISTS "Doctors can update own doctor reminders" ON public.medication_reminders;
CREATE POLICY "Doctors can update own doctor reminders"
  ON public.medication_reminders
  FOR UPDATE
  TO authenticated
  USING (source = 'doctor' AND added_by_user_id = auth.uid())
  WITH CHECK (source = 'doctor' AND added_by_user_id = auth.uid());

-- B) medication_dose_logs
--    Ensure RLS enabled; preserve patient + assigned doctor access.
--    Note: emergency_contacts receive alerts ONLY via the Edge Function (never full rows).
ALTER TABLE public.medication_dose_logs ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON TABLE public.medication_dose_logs TO authenticated, service_role;

-- C) user_fcm_tokens
ALTER TABLE public.user_fcm_tokens ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_fcm_tokens TO authenticated, service_role;

DROP POLICY IF EXISTS "Users can manage own fcm tokens" ON public.user_fcm_tokens;
CREATE POLICY "Users can manage own fcm tokens"
  ON public.user_fcm_tokens
  FOR ALL
  TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Keep updated_at fresh on medication_reminders
CREATE OR REPLACE FUNCTION public.careflow_touch_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_touch_medication_reminders_updated_at ON public.medication_reminders;
CREATE TRIGGER trg_touch_medication_reminders_updated_at
  BEFORE UPDATE ON public.medication_reminders
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_touch_updated_at();

-- ============================================================================
-- 5. RPCS FOR FCM TOKEN MANAGEMENT, DOSE LOG GENERATION & MISSED-DOSE DISPATCH
-- ============================================================================

-- A) Upsert FCM token safely (handles account switching on the same device)
CREATE OR REPLACE FUNCTION public.careflow_upsert_fcm_token(
  p_fcm_token TEXT,
  p_device_platform TEXT DEFAULT 'android'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_token TEXT := trim(COALESCE(p_fcm_token, ''));
  v_platform TEXT := lower(COALESCE(NULLIF(trim(p_device_platform), ''), 'android'));
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Must be signed in to register an FCM token.';
  END IF;

  IF v_token = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Token cannot be empty');
  END IF;

  INSERT INTO public.user_fcm_tokens (user_id, fcm_token, device_platform, updated_at)
  VALUES (v_user_id, v_token, v_platform, now())
  ON CONFLICT (fcm_token) DO UPDATE
    SET user_id = EXCLUDED.user_id,
        device_platform = EXCLUDED.device_platform,
        updated_at = now();

  -- Best-effort mirror into legacy careflow_device_tokens for existing scheduler compatibility
  IF to_regclass('public.careflow_device_tokens') IS NOT NULL THEN
    BEGIN
      INSERT INTO public.careflow_device_tokens (user_id, fcm_token, platform, is_active, last_seen_at)
      VALUES (v_user_id, v_token, v_platform, true, now())
      ON CONFLICT (user_id, fcm_token) DO UPDATE
        SET is_active = true,
            platform = EXCLUDED.platform,
            last_seen_at = now();
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN jsonb_build_object('success', true);
END;
$$;

-- B) Remove current device FCM token on logout
CREATE OR REPLACE FUNCTION public.careflow_delete_fcm_token(p_fcm_token TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_token TEXT := trim(COALESCE(p_fcm_token, ''));
BEGIN
  IF v_token = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Token cannot be empty');
  END IF;

  IF auth.uid() IS NOT NULL THEN
    DELETE FROM public.user_fcm_tokens
    WHERE fcm_token = v_token
      AND user_id = auth.uid();
  END IF;

  IF to_regclass('public.careflow_device_tokens') IS NOT NULL AND auth.uid() IS NOT NULL THEN
    BEGIN
      UPDATE public.careflow_device_tokens
      SET is_active = false,
          last_seen_at = now()
      WHERE fcm_token = v_token
        AND user_id = auth.uid();
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN jsonb_build_object('success', true);
END;
$$;

-- C) Idempotently generate 'pending' medication_dose_logs for active reminders
CREATE OR REPLACE FUNCTION public.careflow_generate_reminder_dose_logs(
  p_reminder_id UUID DEFAULT NULL,
  p_days_ahead INT DEFAULT 1
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rem RECORD;
  v_tz TEXT;
  v_today_local DATE;
  v_day DATE;
  v_end_day DATE;
  v_time_text TEXT;
  v_hour INT;
  v_min INT;
  v_sched_at TIMESTAMPTZ;
  v_created INT := 0;
  v_horizon INT := LEAST(GREATEST(COALESCE(p_days_ahead, 1), 0), 30);
  v_caller UUID := auth.uid();
  v_is_service BOOLEAN := (auth.role() = 'service_role' OR v_caller IS NULL);
BEGIN
  FOR v_rem IN (
    SELECT *
    FROM public.medication_reminders r
    WHERE r.is_active = true
      AND (p_reminder_id IS NULL OR r.id = p_reminder_id)
      AND (
        v_is_service
        OR r.patient_id = v_caller
        OR r.added_by_user_id = v_caller
        OR public.careflow_has_active_access(r.patient_id, v_caller)
        OR EXISTS (
          SELECT 1 FROM public.careflow_appointments a
          WHERE a.patient_id = r.patient_id AND a.doctor_id = v_caller
        )
      )
  ) LOOP
    v_tz := COALESCE(NULLIF(trim(v_rem.timezone), ''), 'Asia/Kolkata');
    BEGIN
      v_today_local := (now() AT TIME ZONE v_tz)::DATE;
    EXCEPTION WHEN OTHERS THEN
      v_tz := 'Asia/Kolkata';
      v_today_local := (now() AT TIME ZONE v_tz)::DATE;
    END;

    v_day := GREATEST(COALESCE(v_rem.start_date, v_today_local), v_today_local);
    v_end_day := v_today_local + v_horizon;
    IF v_rem.end_date IS NOT NULL AND v_rem.end_date < v_end_day THEN
      v_end_day := v_rem.end_date;
    END IF;

    IF v_day > v_end_day THEN
      CONTINUE;
    END IF;

    WHILE v_day <= v_end_day LOOP
      FOR v_time_text IN
        SELECT jsonb_array_elements_text(COALESCE(v_rem.reminder_times, '[]'::jsonb))
      LOOP
        v_time_text := trim(v_time_text);
        IF v_time_text ~ '^\d{1,2}:\d{2}$' THEN
          v_hour := split_part(v_time_text, ':', 1)::INT;
          v_min := split_part(v_time_text, ':', 2)::INT;
          IF v_hour >= 0 AND v_hour <= 23 AND v_min >= 0 AND v_min <= 59 THEN
            v_sched_at := make_timestamp(
              EXTRACT(YEAR FROM v_day)::INT,
              EXTRACT(MONTH FROM v_day)::INT,
              EXTRACT(DAY FROM v_day)::INT,
              v_hour,
              v_min,
              0
            ) AT TIME ZONE v_tz;

            INSERT INTO public.medication_dose_logs (
              reminder_id,
              patient_id,
              prescription_id,
              medicine_name,
              dosage,
              scheduled_at,
              scheduled_time,
              status,
              notes,
              created_at,
              updated_at
            ) VALUES (
              v_rem.id,
              v_rem.patient_id,
              v_rem.prescription_id,
              v_rem.medicine_name,
              v_rem.dosage,
              v_sched_at,
              v_sched_at,
              'pending',
              v_rem.meal_instruction,
              now(),
              now()
            )
            ON CONFLICT (reminder_id, scheduled_at)
              WHERE reminder_id IS NOT NULL AND scheduled_at IS NOT NULL
              DO NOTHING;

            IF FOUND THEN
              v_created := v_created + 1;
            END IF;
          END IF;
        END IF;
      END LOOP;
      v_day := v_day + 1;
    END LOOP;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'logs_created', v_created);
END;
$$;

-- D) Mark a reminder dose log as 'taken' (used by UI and notification action)
CREATE OR REPLACE FUNCTION public.careflow_mark_reminder_dose_taken(p_log_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_log RECORD;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Must be signed in to mark a dose taken.';
  END IF;

  SELECT * INTO v_log
  FROM public.medication_dose_logs
  WHERE id = p_log_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Dose log not found');
  END IF;

  IF v_log.patient_id != auth.uid() THEN
    RAISE EXCEPTION 'Unauthorized: You can only update your own dose logs.';
  END IF;

  UPDATE public.medication_dose_logs
  SET status = 'taken',
      taken_at = COALESCE(taken_at, now()),
      reported_at = now(),
      updated_at = now()
  WHERE id = p_log_id;

  RETURN jsonb_build_object(
    'success', true,
    'id', p_log_id,
    'status', 'taken',
    'taken_at', now()
  );
END;
$$;

-- E) Edge Function query RPC: returns overdue pending doses past grace_minutes
CREATE OR REPLACE FUNCTION public.careflow_get_due_missed_dose_logs(p_limit INT DEFAULT 100)
RETURNS TABLE (
  log_id UUID,
  reminder_id UUID,
  patient_id UUID,
  scheduled_at TIMESTAMPTZ,
  medicine_name TEXT,
  dosage TEXT,
  meal_instruction TEXT,
  grace_minutes INT,
  timezone TEXT,
  patient_first_name TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Ensure today's dose logs exist for all active reminders even if app wasn't opened today
  PERFORM public.careflow_generate_reminder_dose_logs(NULL, 0);

  RETURN QUERY
  SELECT
    l.id AS log_id,
    r.id AS reminder_id,
    r.patient_id,
    l.scheduled_at,
    r.medicine_name,
    r.dosage,
    r.meal_instruction,
    r.grace_minutes,
    r.timezone,
    COALESCE(
      NULLIF(split_part(trim(COALESCE(p.full_name, '')), ' ', 1), ''),
      'Your family member'
    ) AS patient_first_name
  FROM public.medication_dose_logs l
  JOIN public.medication_reminders r
    ON r.id = l.reminder_id
  LEFT JOIN public.profiles p
    ON p.id = r.patient_id
  WHERE l.status = 'pending'
    AND r.is_active = true
    AND l.scheduled_at IS NOT NULL
    AND l.notified_missed_at IS NULL
    AND (l.scheduled_at + (COALESCE(r.grace_minutes, 30) * interval '1 minute')) <= now()
  ORDER BY l.scheduled_at ASC
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 500);
END;
$$;

-- Privileges hardening
REVOKE EXECUTE ON FUNCTION public.careflow_get_due_missed_dose_logs(INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_get_due_missed_dose_logs(INT) TO service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_upsert_fcm_token(TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_upsert_fcm_token(TEXT, TEXT) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_delete_fcm_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_delete_fcm_token(TEXT) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_generate_reminder_dose_logs(UUID, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_generate_reminder_dose_logs(UUID, INT) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_mark_reminder_dose_taken(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_mark_reminder_dose_taken(UUID) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';

-- ============================================================================
-- 6. OPTIONAL pg_cron SCHEDULE SNIPPET (Run manually in Supabase SQL Editor)
--    Invokes send-medicine-reminder every 15 minutes using Supabase Vault.
-- ============================================================================
--
-- CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;
-- CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA extensions;
-- 
-- 1. Store secrets once in Supabase Vault (replace placeholders):
-- SELECT vault.create_secret('https://cwzymgamqijeoeqnnkvc.supabase.co', 'careflow_project_url');
-- SELECT vault.create_secret('<YOUR_SUPABASE_SERVICE_ROLE_KEY>', 'careflow_service_role_key');
-- 
-- 2. Schedule every 15 minutes:
-- SELECT cron.schedule(
--   'careflow-send-medicine-reminder-15m',
--   '*/15 * * * *',
--   $$
--   SELECT net.http_post(
--     url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'careflow_project_url' LIMIT 1)
--            || '/functions/v1/send-medicine-reminder',
--     headers := jsonb_build_object(
--       'Content-Type', 'application/json',
--       'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'careflow_service_role_key' LIMIT 1)
--     ),
--     body := '{"source":"pg_cron"}'::jsonb
--   );
--   $$
-- );
-- 
-- To inspect or unschedule later:
-- SELECT * FROM cron.job;
-- SELECT cron.unschedule('careflow-send-medicine-reminder-15m');
--
