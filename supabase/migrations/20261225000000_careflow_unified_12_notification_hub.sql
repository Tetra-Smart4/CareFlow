-- ============================================================================
-- CAREFLOW MIGRATION: Unified 12-Type Notification Hub
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261225000000
--
-- Reconciles cleanly with existing tables:
--   - Legacy `public.careflow_notifications` is left untouched so existing
--     RPCs (`careflow_clinic_notify_patient`, `medication-scheduler`) keep working.
--   - Creates unified `public.notifications` inbox + outbound dispatch queue,
--     `public.notification_preferences`, and `public.doctor_follows`.
--   - Preserves `medication_reminders`, `medication_dose_logs`, sync triggers,
--     and `user_fcm_tokens` from 20261224000000.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. TABLE: public.notifications (unified inbox + outbound dispatch queue)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  dependent_patient_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  type TEXT NOT NULL,
  category TEXT NOT NULL CHECK (
    category IN (
      'medicine_reminders',
      'appointments_queue',
      'reports_records',
      'clinic_updates',
      'security_alerts'
    )
  ),
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  target_screen TEXT NOT NULL DEFAULT 'notifications_inbox',
  target_id TEXT,
  data_payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_read BOOLEAN NOT NULL DEFAULT false,
  read_at TIMESTAMPTZ,
  delivery_status TEXT NOT NULL DEFAULT 'pending' CHECK (
    delivery_status IN (
      'pending',
      'scheduled',
      'sent',
      'cancelled',
      'skipped_muted',
      'failed'
    )
  ),
  scheduled_for TIMESTAMPTZ,
  sent_at TIMESTAMPTZ,
  dedupe_key TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_notifications_user_created
  ON public.notifications (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notifications_user_unread
  ON public.notifications (user_id, is_read)
  WHERE is_read = false;

CREATE INDEX IF NOT EXISTS idx_notifications_delivery_due
  ON public.notifications (delivery_status, scheduled_for)
  WHERE delivery_status IN ('pending', 'scheduled');

CREATE INDEX IF NOT EXISTS idx_notifications_target_type
  ON public.notifications (target_id, type)
  WHERE target_id IS NOT NULL;

-- ============================================================================
-- 2. TABLE: public.notification_preferences
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.notification_preferences (
  user_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  medicine_reminders BOOLEAN NOT NULL DEFAULT true,
  appointments_queue BOOLEAN NOT NULL DEFAULT true,
  reports_records BOOLEAN NOT NULL DEFAULT true,
  clinic_updates BOOLEAN NOT NULL DEFAULT true,
  follow_ups BOOLEAN NOT NULL DEFAULT true,
  quiet_hours_enabled BOOLEAN NOT NULL DEFAULT true,
  quiet_start TEXT NOT NULL DEFAULT '22:00',
  quiet_end TEXT NOT NULL DEFAULT '07:30',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 3. TABLE: public.doctor_follows (for unbooked patients to follow doctors)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.doctor_follows (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  doctor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_doctor_follows_patient_doctor UNIQUE (patient_id, doctor_id)
);

CREATE INDEX IF NOT EXISTS idx_doctor_follows_doctor_id
  ON public.doctor_follows (doctor_id);

-- ============================================================================
-- 4. MINIMAL LIVE AVAILABILITY / DELAY COLUMNS ON doctors & clinics
-- ============================================================================
ALTER TABLE IF EXISTS public.doctors
  ADD COLUMN IF NOT EXISTS is_available_now BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS opd_delay_minutes INT DEFAULT 0;

ALTER TABLE IF EXISTS public.clinics
  ADD COLUMN IF NOT EXISTS opd_delay_minutes INT DEFAULT 0;

-- Allow doctors to update their own availability/delay status safely
DO $$
BEGIN
  IF to_regclass('public.doctors') IS NOT NULL THEN
    GRANT UPDATE (is_available_now, opd_delay_minutes) ON TABLE public.doctors TO authenticated;
    DROP POLICY IF EXISTS "Doctors can update own live availability" ON public.doctors;
    CREATE POLICY "Doctors can update own live availability"
      ON public.doctors
      FOR UPDATE
      TO authenticated
      USING (id = auth.uid())
      WITH CHECK (id = auth.uid());
  END IF;
END $$;

-- Realtime publication (idempotent)
DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;

-- ============================================================================
-- 5. STRICT ROW LEVEL SECURITY (RLS)
-- ============================================================================

-- A) public.notifications
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.notifications FROM PUBLIC, anon;
GRANT SELECT ON TABLE public.notifications TO authenticated;
GRANT UPDATE (is_read, read_at) ON TABLE public.notifications TO authenticated;
GRANT ALL ON TABLE public.notifications TO service_role;

DROP POLICY IF EXISTS "Users can read own notifications" ON public.notifications;
CREATE POLICY "Users can read own notifications"
  ON public.notifications
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users can mark own notifications read" ON public.notifications;
CREATE POLICY "Users can mark own notifications read"
  ON public.notifications
  FOR UPDATE
  TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Belt-and-suspenders guard: clients cannot rewrite title/body/status even if granted later
CREATE OR REPLACE FUNCTION public.careflow_guard_notification_client_update()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF auth.role() = 'service_role' OR current_user IN ('postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.dependent_patient_id IS DISTINCT FROM OLD.dependent_patient_id
     OR NEW.type IS DISTINCT FROM OLD.type
     OR NEW.category IS DISTINCT FROM OLD.category
     OR NEW.title IS DISTINCT FROM OLD.title
     OR NEW.body IS DISTINCT FROM OLD.body
     OR NEW.target_screen IS DISTINCT FROM OLD.target_screen
     OR NEW.target_id IS DISTINCT FROM OLD.target_id
     OR NEW.data_payload IS DISTINCT FROM OLD.data_payload
     OR NEW.delivery_status IS DISTINCT FROM OLD.delivery_status
     OR NEW.scheduled_for IS DISTINCT FROM OLD.scheduled_for
     OR NEW.sent_at IS DISTINCT FROM OLD.sent_at
     OR NEW.dedupe_key IS DISTINCT FROM OLD.dedupe_key THEN
    RAISE EXCEPTION 'Only read status (is_read, read_at) may be updated by clients.';
  END IF;

  IF NEW.is_read = true AND NEW.read_at IS NULL THEN
    NEW.read_at := now();
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_notifications_client_update ON public.notifications;
CREATE TRIGGER trg_guard_notifications_client_update
  BEFORE UPDATE ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_guard_notification_client_update();

-- B) public.notification_preferences
ALTER TABLE public.notification_preferences ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.notification_preferences FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.notification_preferences TO authenticated;
GRANT ALL ON TABLE public.notification_preferences TO service_role;

DROP POLICY IF EXISTS "Users manage own notification preferences" ON public.notification_preferences;
CREATE POLICY "Users manage own notification preferences"
  ON public.notification_preferences
  FOR ALL
  TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- C) public.doctor_follows
ALTER TABLE public.doctor_follows ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.doctor_follows FROM PUBLIC, anon;
GRANT SELECT, INSERT, DELETE ON TABLE public.doctor_follows TO authenticated;
GRANT ALL ON TABLE public.doctor_follows TO service_role;

DROP POLICY IF EXISTS "Patients manage own doctor follows" ON public.doctor_follows;
CREATE POLICY "Patients manage own doctor follows"
  ON public.doctor_follows
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

-- ============================================================================
-- 6. HELPERS: IST QUIET HOURS & SHARED careflow_enqueue_notification(...)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.careflow_clean_doctor_name(p_doctor_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_name TEXT;
BEGIN
  IF p_doctor_id IS NULL THEN
    RETURN 'your doctor';
  END IF;

  SELECT trim(full_name) INTO v_name
  FROM public.profiles
  WHERE id = p_doctor_id;

  v_name := COALESCE(NULLIF(v_name, ''), '');
  IF v_name = '' THEN
    RETURN 'your doctor';
  END IF;

  RETURN regexp_replace(v_name, '^dr\.?\s*', '', 'i');
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_apply_ist_quiet_hours(
  p_target_ts TIMESTAMPTZ,
  p_quiet_enabled BOOLEAN,
  p_quiet_start TEXT,
  p_quiet_end TEXT
)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_ts TIMESTAMPTZ := COALESCE(p_target_ts, now());
  v_local TIMESTAMP;
  v_local_time TIME;
  v_local_date DATE;
  v_start_time TIME;
  v_end_time TIME;
BEGIN
  IF NOT COALESCE(p_quiet_enabled, true) THEN
    RETURN v_ts;
  END IF;

  BEGIN
    v_start_time := COALESCE(NULLIF(trim(p_quiet_start), ''), '22:00')::TIME;
  EXCEPTION WHEN OTHERS THEN
    v_start_time := '22:00'::TIME;
  END;

  BEGIN
    v_end_time := COALESCE(NULLIF(trim(p_quiet_end), ''), '07:30')::TIME;
  EXCEPTION WHEN OTHERS THEN
    v_end_time := '07:30'::TIME;
  END;

  v_local := v_ts AT TIME ZONE 'Asia/Kolkata';
  v_local_time := v_local::TIME;
  v_local_date := v_local::DATE;

  -- Overnight window (e.g., 22:00 -> 07:30 IST)
  IF v_start_time > v_end_time THEN
    IF v_local_time >= v_start_time THEN
      RETURN ((v_local_date + 1) + v_end_time) AT TIME ZONE 'Asia/Kolkata';
    ELSIF v_local_time < v_end_time THEN
      RETURN (v_local_date + v_end_time) AT TIME ZONE 'Asia/Kolkata';
    END IF;
  ELSIF v_start_time < v_end_time THEN
    IF v_local_time >= v_start_time AND v_local_time < v_end_time THEN
      RETURN (v_local_date + v_end_time) AT TIME ZONE 'Asia/Kolkata';
    END IF;
  END IF;

  RETURN v_ts;
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_enqueue_notification(
  p_user_id UUID,
  p_type TEXT,
  p_category TEXT,
  p_title TEXT,
  p_body TEXT,
  p_target_screen TEXT DEFAULT 'notifications_inbox',
  p_target_id TEXT DEFAULT NULL,
  p_data_payload JSONB DEFAULT '{}'::jsonb,
  p_scheduled_for TIMESTAMPTZ DEFAULT NULL,
  p_dedupe_key TEXT DEFAULT NULL,
  p_dependent_patient_id UUID DEFAULT NULL,
  p_is_dependent_mirror BOOLEAN DEFAULT false
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_notif_id UUID;
  v_pref RECORD;
  v_effective_sched TIMESTAMPTZ := p_scheduled_for;
  v_status TEXT := 'pending';
  v_quiet_enabled BOOLEAN := true;
  v_quiet_start TEXT := '22:00';
  v_quiet_end TEXT := '07:30';
  v_patient_first TEXT;
  v_fam RECORD;
BEGIN
  IF p_user_id IS NULL THEN
    RETURN NULL;
  END IF;

  -- Respect IST quiet hours strictly for non-urgent reports_records & follow_up_due
  -- NEVER apply quiet hours to security_alerts, medicine_reminders, or appointments_queue.
  IF p_category = 'reports_records' OR p_type = 'follow_up_due' THEN
    SELECT quiet_hours_enabled, quiet_start, quiet_end
    INTO v_pref
    FROM public.notification_preferences
    WHERE user_id = p_user_id;

    IF FOUND THEN
      v_quiet_enabled := COALESCE(v_pref.quiet_hours_enabled, true);
      v_quiet_start := COALESCE(v_pref.quiet_start, '22:00');
      v_quiet_end := COALESCE(v_pref.quiet_end, '07:30');
    END IF;

    v_effective_sched := public.careflow_apply_ist_quiet_hours(
      COALESCE(p_scheduled_for, now()),
      v_quiet_enabled,
      v_quiet_start,
      v_quiet_end
    );
  END IF;

  IF v_effective_sched IS NOT NULL AND v_effective_sched > (now() + interval '30 seconds') THEN
    v_status := 'scheduled';
  ELSE
    v_status := 'pending';
  END IF;

  INSERT INTO public.notifications (
    user_id,
    dependent_patient_id,
    type,
    category,
    title,
    body,
    target_screen,
    target_id,
    data_payload,
    is_read,
    delivery_status,
    scheduled_for,
    dedupe_key,
    created_at
  ) VALUES (
    p_user_id,
    p_dependent_patient_id,
    p_type,
    p_category,
    p_title,
    p_body,
    COALESCE(NULLIF(trim(p_target_screen), ''), 'notifications_inbox'),
    p_target_id,
    COALESCE(p_data_payload, '{}'::jsonb),
    false,
    v_status,
    v_effective_sched,
    p_dedupe_key,
    now()
  )
  ON CONFLICT (dedupe_key) DO NOTHING
  RETURNING id INTO v_notif_id;

  -- Type 11: Companion dependent_care_alert for linked caregiver/parent accounts
  IF NOT COALESCE(p_is_dependent_mirror, false)
     AND p_category != 'security_alerts'
     AND p_type NOT IN ('dependent_care_alert', 'staff_ops_alert', 'medicine_emergency')
     AND to_regclass('public.careflow_family_access') IS NOT NULL THEN
    SELECT COALESCE(
      NULLIF(split_part(trim(COALESCE(full_name, '')), ' ', 1), ''),
      'Your family member'
    )
    INTO v_patient_first
    FROM public.profiles
    WHERE id = p_user_id;
    v_patient_first := COALESCE(v_patient_first, 'Your family member');

    FOR v_fam IN (
      SELECT fa.family_user_id
      FROM public.careflow_family_access fa
      WHERE fa.patient_id = p_user_id
        AND COALESCE(fa.active, true) = true
        AND COALESCE(fa.can_view_notifications, true) = true
        AND fa.family_user_id IS NOT NULL
        AND fa.family_user_id != p_user_id
    ) LOOP
      PERFORM public.careflow_enqueue_notification(
        p_user_id := v_fam.family_user_id,
        p_type := 'dependent_care_alert',
        p_category := p_category,
        p_title := v_patient_first || ' — ' || p_title,
        p_body := v_patient_first || ': ' || p_body,
        p_target_screen := p_target_screen,
        p_target_id := p_target_id,
        p_data_payload := COALESCE(p_data_payload, '{}'::jsonb) ||
          jsonb_build_object(
            'underlying_type', p_type,
            'dependent_patient_id', p_user_id
          ),
        p_scheduled_for := v_effective_sched,
        p_dedupe_key := CASE
          WHEN p_dedupe_key IS NOT NULL
            THEN 'dep:' || v_fam.family_user_id::TEXT || ':' || p_dedupe_key
          ELSE NULL
        END,
        p_dependent_patient_id := p_user_id,
        p_is_dependent_mirror := true
      );
    END LOOP;
  END IF;

  RETURN v_notif_id;
END;
$$;

-- ============================================================================
-- 7. CLIENT & SERVICE RPCS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.careflow_mark_all_notifications_read()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INT := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Must be signed in.';
  END IF;

  UPDATE public.notifications
  SET is_read = true,
      read_at = COALESCE(read_at, now())
  WHERE user_id = auth.uid()
    AND is_read = false;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('success', true, 'updated', v_count);
END;
$$;

-- Daily sweep RPC (service_role only): Refill reminders & Follow-up / preventive reminders
CREATE OR REPLACE FUNCTION public.careflow_enqueue_refill_and_followup_reminders()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rem RECORD;
  v_fu RECORD;
  v_risk RECORD;
  v_today_ist DATE := (now() AT TIME ZONE 'Asia/Kolkata')::DATE;
  v_total_days INT;
  v_elapsed_days INT;
  v_days_left INT;
  v_doc_name TEXT;
  v_refills INT := 0;
  v_followups INT := 0;
  v_id UUID;
BEGIN
  -- 1. Type 4b: Refill reminder (~70% course elapsed OR <= 3 days remaining)
  IF to_regclass('public.medication_reminders') IS NOT NULL THEN
    FOR v_rem IN (
      SELECT *
      FROM public.medication_reminders
      WHERE is_active = true
        AND end_date IS NOT NULL
        AND end_date >= v_today_ist
    ) LOOP
      v_total_days := GREATEST((v_rem.end_date - COALESCE(v_rem.start_date, v_today_ist)) + 1, 1);
      v_elapsed_days := GREATEST((v_today_ist - COALESCE(v_rem.start_date, v_today_ist)) + 1, 0);
      v_days_left := GREATEST((v_rem.end_date - v_today_ist), 0);

      IF v_days_left <= 3 OR (v_elapsed_days::NUMERIC / v_total_days::NUMERIC) >= 0.70 THEN
        v_id := public.careflow_enqueue_notification(
          p_user_id := v_rem.patient_id,
          p_type := 'refill_reminder',
          p_category := 'medicine_reminders',
          p_title := 'Refill Reminder',
          p_body := 'Your prescribed course may run out in about ' ||
            CASE WHEN v_days_left <= 0 THEN '1 day'
                 WHEN v_days_left = 1 THEN '1 day'
                 ELSE v_days_left || ' days' END || '.',
          p_target_screen := 'medicine_tracker',
          p_target_id := v_rem.id::TEXT,
          p_data_payload := jsonb_build_object('reminder_id', v_rem.id),
          p_scheduled_for := NULL,
          p_dedupe_key := 'refill:' || v_rem.id::TEXT
        );
        IF v_id IS NOT NULL THEN
          v_refills := v_refills + 1;
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- 2. Type 10: Follow-up due reminders (0..2 days ahead)
  IF to_regclass('public.careflow_followups') IS NOT NULL THEN
    FOR v_fu IN (
      SELECT id, patient_id, doctor_id,
             COALESCE(follow_up_date, followup_date) AS due_date,
             lower(COALESCE(status, 'scheduled')) AS st
      FROM public.careflow_followups
      WHERE COALESCE(follow_up_date, followup_date) BETWEEN v_today_ist AND (v_today_ist + 2)
        AND lower(COALESCE(status, 'scheduled')) IN ('scheduled', 'pending', 'confirmed')
    ) LOOP
      v_doc_name := public.careflow_clean_doctor_name(v_fu.doctor_id);
      v_id := public.careflow_enqueue_notification(
        p_user_id := v_fu.patient_id,
        p_type := 'follow_up_due',
        p_category := 'clinic_updates',
        p_title := 'Follow-Up Reminder',
        p_body := CASE
          WHEN v_fu.doctor_id IS NOT NULL AND v_doc_name != 'your doctor'
            THEN 'Time to plan your follow-up visit with Dr. ' || v_doc_name || '.'
          ELSE 'Time to plan your upcoming follow-up or preventive checkup.'
        END,
        p_target_screen := 'appointment_detail',
        p_target_id := v_fu.id::TEXT,
        p_data_payload := jsonb_build_object(
          'follow_up_id', v_fu.id,
          'due_date', v_fu.due_date
        ),
        p_scheduled_for := NULL,
        p_dedupe_key := 'followup:' || v_fu.id::TEXT
      );
      IF v_id IS NOT NULL THEN
        v_followups := v_followups + 1;
      END IF;
    END LOOP;
  END IF;

  -- 3. Preventive checkup nudge from active early_risk_alerts (privacy-safe: no lab values)
  IF to_regclass('public.early_risk_alerts') IS NOT NULL THEN
    FOR v_risk IN (
      SELECT id, patient_id, recommended_specialty
      FROM public.early_risk_alerts
      WHERE COALESCE(doctor_reviewed, false) = false
        AND created_at <= now() - interval '3 days'
      LIMIT 100
    ) LOOP
      v_id := public.careflow_enqueue_notification(
        p_user_id := v_risk.patient_id,
        p_type := 'follow_up_due',
        p_category := 'clinic_updates',
        p_title := 'Preventive Checkup Reminder',
        p_body := 'A preventive visit with a specialist is recommended when convenient.',
        p_target_screen := 'doctor_clinic',
        p_target_id := v_risk.id::TEXT,
        p_data_payload := jsonb_build_object('early_risk_alert_id', v_risk.id),
        p_scheduled_for := NULL,
        p_dedupe_key := 'preventive:' || v_risk.id::TEXT
      );
      IF v_id IS NOT NULL THEN
        v_followups := v_followups + 1;
      END IF;
    END LOOP;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'refills_enqueued', v_refills,
    'followups_enqueued', v_followups
  );
END;
$$;

-- ============================================================================
-- 8. TRIGGERS FOR TYPES 4, 5, 6, 7, 8 & 12
-- ============================================================================

-- TYPE 4: New prescription added -> patient push + silent sync_reminders
CREATE OR REPLACE FUNCTION public.careflow_trg_prescription_notify()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_doc_name TEXT;
BEGIN
  IF COALESCE(lower(NEW.added_by_role), 'doctor') = 'patient' OR NEW.doctor_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_doc_name := public.careflow_clean_doctor_name(NEW.doctor_id);
  PERFORM public.careflow_enqueue_notification(
    p_user_id := NEW.patient_id,
    p_type := 'prescription_added',
    p_category := 'medicine_reminders',
    p_title := 'New Prescription Added',
    p_body := 'Dr. ' || v_doc_name || ' added a new prescription. Your reminders are updated.',
    p_target_screen := 'medicine_tracker',
    p_target_id := NEW.id::TEXT,
    p_data_payload := jsonb_build_object(
      'silent_action', 'sync_reminders',
      'prescription_id', NEW.id
    ),
    p_dedupe_key := 'rx_added:' || NEW.id::TEXT
  );
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_prescription_added ON public.careflow_prescriptions;
CREATE TRIGGER trg_notify_prescription_added
  AFTER INSERT ON public.careflow_prescriptions
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_prescription_notify();

-- TYPE 5 (+ TYPE 12 staff cancellation): Appointment updates & timed reminders (24h, 90m)
CREATE OR REPLACE FUNCTION public.careflow_trg_appointment_notify()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_doc_name TEXT;
  v_slot_text TEXT;
  v_visit_ts TIMESTAMPTZ;
  v_date_label TEXT;
  v_status_new TEXT := lower(COALESCE(NEW.status, 'booked'));
  v_status_old TEXT := CASE WHEN TG_OP = 'UPDATE' THEN lower(COALESCE(OLD.status, '')) ELSE '' END;
  v_date_changed BOOLEAN := (TG_OP = 'UPDATE' AND (NEW.appointment_date IS DISTINCT FROM OLD.appointment_date OR COALESCE(NEW.appointment_time::TEXT, '') IS DISTINCT FROM COALESCE(OLD.appointment_time::TEXT, '')));
  v_ver TEXT := extract(epoch FROM now())::BIGINT::TEXT;
BEGIN
  v_doc_name := public.careflow_clean_doctor_name(NEW.doctor_id);
  v_slot_text := COALESCE(NULLIF(trim(NEW.appointment_time::TEXT), ''), '09:00');
  v_date_label := to_char(COALESCE(NEW.appointment_date, CURRENT_DATE), 'DD Mon') || ' at ' || v_slot_text;

  BEGIN
    IF v_slot_text ~ '^\d{1,2}:\d{2}' THEN
      v_visit_ts := make_timestamp(
        EXTRACT(YEAR FROM NEW.appointment_date)::INT,
        EXTRACT(MONTH FROM NEW.appointment_date)::INT,
        EXTRACT(DAY FROM NEW.appointment_date)::INT,
        split_part(v_slot_text, ':', 1)::INT,
        substring(split_part(v_slot_text, ':', 2) FROM '^\d{1,2}')::INT,
        0
      ) AT TIME ZONE 'Asia/Kolkata';
    ELSE
      v_visit_ts := (NEW.appointment_date || ' 09:00:00')::TIMESTAMP AT TIME ZONE 'Asia/Kolkata';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_visit_ts := NULL;
  END;

  IF TG_OP = 'INSERT' THEN
    PERFORM public.careflow_enqueue_notification(
      p_user_id := NEW.patient_id,
      p_type := 'appointment_update',
      p_category := 'appointments_queue',
      p_title := 'Appointment Confirmed',
      p_body := 'Your visit with Dr. ' || v_doc_name || ' is ' || v_date_label || '.',
      p_target_screen := 'appointment_detail',
      p_target_id := NEW.id::TEXT,
      p_data_payload := jsonb_build_object('appointment_id', NEW.id, 'clinic_id', NEW.clinic_id),
      p_dedupe_key := 'appt_confirmed:' || NEW.id::TEXT
    );

    -- Schedule 24h & 90m reminders if window is still in the future
    IF v_visit_ts IS NOT NULL AND (v_visit_ts - interval '24 hours') > now() THEN
      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.patient_id,
        p_type := 'appointment_reminder',
        p_category := 'appointments_queue',
        p_title := 'Appointment Tomorrow',
        p_body := 'Reminder: Your visit with Dr. ' || v_doc_name || ' is ' || v_date_label || '.',
        p_target_screen := 'appointment_detail',
        p_target_id := NEW.id::TEXT,
        p_scheduled_for := v_visit_ts - interval '24 hours',
        p_dedupe_key := 'appt_rem_24h:' || NEW.id::TEXT
      );
    END IF;

    IF v_visit_ts IS NOT NULL AND (v_visit_ts - interval '90 minutes') > now() THEN
      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.patient_id,
        p_type := 'appointment_reminder',
        p_category := 'appointments_queue',
        p_title := 'Appointment in 90 Minutes',
        p_body := 'Reminder: Your visit with Dr. ' || v_doc_name || ' is ' || v_date_label || '.',
        p_target_screen := 'appointment_detail',
        p_target_id := NEW.id::TEXT,
        p_scheduled_for := v_visit_ts - interval '90 minutes',
        p_dedupe_key := 'appt_rem_90m:' || NEW.id::TEXT
      );
    END IF;

  ELSIF TG_OP = 'UPDATE' THEN
    -- Cancelled / rejected -> cancel pending reminders + notify patient & staff
    IF v_status_new IN ('cancelled', 'rejected') AND v_status_old NOT IN ('cancelled', 'rejected') THEN
      UPDATE public.notifications
      SET delivery_status = 'cancelled'
      WHERE target_id = NEW.id::TEXT
        AND type = 'appointment_reminder'
        AND delivery_status IN ('pending', 'scheduled');

      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.patient_id,
        p_type := 'appointment_update',
        p_category := 'appointments_queue',
        p_title := 'Appointment Cancelled',
        p_body := 'Your visit with Dr. ' || v_doc_name || ' (' || v_date_label || ') was cancelled.',
        p_target_screen := 'appointment_detail',
        p_target_id := NEW.id::TEXT,
        p_dedupe_key := 'appt_cancelled:' || NEW.id::TEXT
      );

      IF NEW.doctor_id IS NOT NULL THEN
        PERFORM public.careflow_enqueue_notification(
          p_user_id := NEW.doctor_id,
          p_type := 'staff_ops_alert',
          p_category := 'appointments_queue',
          p_title := 'Slot Cancelled',
          p_body := v_date_label || ' slot was cancelled.',
          p_target_screen := 'doctor_opd',
          p_target_id := NEW.id::TEXT,
          p_dedupe_key := 'staff_cancel_doc:' || NEW.id::TEXT
        );
      END IF;
      IF NEW.clinic_id IS NOT NULL AND NEW.clinic_id IS DISTINCT FROM NEW.doctor_id THEN
        PERFORM public.careflow_enqueue_notification(
          p_user_id := NEW.clinic_id,
          p_type := 'staff_ops_alert',
          p_category := 'appointments_queue',
          p_title := 'Slot Cancelled',
          p_body := v_date_label || ' slot was cancelled.',
          p_target_screen := 'doctor_opd',
          p_target_id := NEW.id::TEXT,
          p_dedupe_key := 'staff_cancel_clin:' || NEW.id::TEXT
        );
      END IF;

    ELSIF v_date_changed THEN
      UPDATE public.notifications
      SET delivery_status = 'cancelled'
      WHERE target_id = NEW.id::TEXT
        AND type = 'appointment_reminder'
        AND delivery_status IN ('pending', 'scheduled');

      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.patient_id,
        p_type := 'appointment_update',
        p_category := 'appointments_queue',
        p_title := 'Appointment Rescheduled',
        p_body := 'Your visit with Dr. ' || v_doc_name || ' is now ' || v_date_label || '.',
        p_target_screen := 'appointment_detail',
        p_target_id := NEW.id::TEXT,
        p_dedupe_key := 'appt_resched:' || NEW.id::TEXT || ':' || v_ver
      );

      IF v_visit_ts IS NOT NULL AND (v_visit_ts - interval '24 hours') > now() THEN
        PERFORM public.careflow_enqueue_notification(
          p_user_id := NEW.patient_id,
          p_type := 'appointment_reminder',
          p_category := 'appointments_queue',
          p_title := 'Appointment Tomorrow',
          p_body := 'Reminder: Your visit with Dr. ' || v_doc_name || ' is ' || v_date_label || '.',
          p_target_screen := 'appointment_detail',
          p_target_id := NEW.id::TEXT,
          p_scheduled_for := v_visit_ts - interval '24 hours',
          p_dedupe_key := 'appt_rem_24h:' || NEW.id::TEXT || ':' || v_ver
        );
      END IF;

      IF v_visit_ts IS NOT NULL AND (v_visit_ts - interval '90 minutes') > now() THEN
        PERFORM public.careflow_enqueue_notification(
          p_user_id := NEW.patient_id,
          p_type := 'appointment_reminder',
          p_category := 'appointments_queue',
          p_title := 'Appointment in 90 Minutes',
          p_body := 'Reminder: Your visit with Dr. ' || v_doc_name || ' is ' || v_date_label || '.',
          p_target_screen := 'appointment_detail',
          p_target_id := NEW.id::TEXT,
          p_scheduled_for := v_visit_ts - interval '90 minutes',
          p_dedupe_key := 'appt_rem_90m:' || NEW.id::TEXT || ':' || v_ver
        );
      END IF;
    END IF;
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_appointment_events ON public.careflow_appointments;
CREATE TRIGGER trg_notify_appointment_events
  AFTER INSERT OR UPDATE ON public.careflow_appointments
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_appointment_notify();

-- TYPE 6 (+ TYPE 12 staff QR check-in): careflow_queue inserts & turn called
CREATE OR REPLACE FUNCTION public.careflow_trg_queue_notify()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ahead INT := 0;
  v_wait INT := 0;
  v_clinic_name TEXT := 'the consultation room';
  v_first_name TEXT := 'A patient';
  v_status_new TEXT := upper(COALESCE(NEW.status, 'WAITING'));
  v_status_old TEXT := CASE WHEN TG_OP = 'UPDATE' THEN upper(COALESCE(OLD.status, '')) ELSE '' END;
  v_dedupe_id TEXT := COALESCE(NEW.appointment_id::TEXT, NEW.id::TEXT);
BEGIN
  SELECT COALESCE(NULLIF(trim(name), ''), 'the consultation room')
  INTO v_clinic_name
  FROM public.clinics
  WHERE id = NEW.clinic_id;

  IF NEW.patient_id IS NOT NULL THEN
    SELECT COALESCE(
      NULLIF(split_part(trim(COALESCE(full_name, '')), ' ', 1), ''),
      'A patient'
    )
    INTO v_first_name
    FROM public.profiles
    WHERE id = NEW.patient_id;
  END IF;

  IF TG_OP = 'INSERT' AND v_status_new IN ('WAITING', 'CHECKED_IN') THEN
    SELECT count(*) INTO v_ahead
    FROM public.careflow_queue q
    WHERE q.clinic_id = NEW.clinic_id
      AND q.doctor_id = NEW.doctor_id
      AND upper(COALESCE(q.status, 'WAITING')) IN ('WAITING', 'CHECKED_IN')
      AND q.token_no < NEW.token_no
      AND q.created_at::DATE = CURRENT_DATE;
    v_wait := GREATEST(v_ahead * 10, 5);

    IF NEW.patient_id IS NOT NULL THEN
      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.patient_id,
        p_type := 'qr_checkin_confirmed',
        p_category := 'appointments_queue',
        p_title := 'QR Check-In Done',
        p_body := v_ahead || ' patients ahead of you (est. ~' || v_wait || ' min).',
        p_target_screen := 'queue_status',
        p_target_id := v_dedupe_id,
        p_data_payload := jsonb_build_object(
          'silent_action', 'refresh_queue',
          'clinic_id', NEW.clinic_id,
          'queue_id', NEW.id
        ),
        p_dedupe_key := 'qr_checkin:' || v_dedupe_id
      );
    END IF;

    IF NEW.doctor_id IS NOT NULL THEN
      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.doctor_id,
        p_type := 'staff_ops_alert',
        p_category := 'appointments_queue',
        p_title := 'Patient Checked In',
        p_body := v_first_name || ' checked in via QR (Token #' || NEW.token_no || ').',
        p_target_screen := 'doctor_opd',
        p_target_id := v_dedupe_id,
        p_data_payload := jsonb_build_object(
          'silent_action', 'refresh_queue',
          'clinic_id', NEW.clinic_id
        ),
        p_dedupe_key := 'staff_qr_doc:' || v_dedupe_id
      );
    END IF;

    IF NEW.clinic_id IS NOT NULL AND NEW.clinic_id IS DISTINCT FROM NEW.doctor_id THEN
      PERFORM public.careflow_enqueue_notification(
        p_user_id := NEW.clinic_id,
        p_type := 'staff_ops_alert',
        p_category := 'appointments_queue',
        p_title := 'Patient Checked In',
        p_body := v_first_name || ' checked in via QR (Token #' || NEW.token_no || ').',
        p_target_screen := 'doctor_opd',
        p_target_id := v_dedupe_id,
        p_data_payload := jsonb_build_object(
          'silent_action', 'refresh_queue',
          'clinic_id', NEW.clinic_id
        ),
        p_dedupe_key := 'staff_qr_clin:' || v_dedupe_id
      );
    END IF;

  ELSIF TG_OP = 'UPDATE'
        AND v_status_new IN ('CALLED', 'IN_CONSULTATION')
        AND v_status_old NOT IN ('CALLED', 'IN_CONSULTATION')
        AND NEW.patient_id IS NOT NULL THEN
    PERFORM public.careflow_enqueue_notification(
      p_user_id := NEW.patient_id,
      p_type := 'queue_turn_now',
      p_category := 'appointments_queue',
      p_title := 'Your Turn Is Now',
      p_body := 'Please proceed to ' || v_clinic_name || '.',
      p_target_screen := 'queue_status',
      p_target_id := NEW.id::TEXT,
      p_data_payload := jsonb_build_object(
        'silent_action', 'refresh_queue',
        'clinic_id', NEW.clinic_id,
        'queue_id', NEW.id
      ),
      p_dedupe_key := 'queue_turn:' || NEW.id::TEXT
    );
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_queue_events ON public.careflow_queue;
CREATE TRIGGER trg_notify_queue_events
  AFTER INSERT OR UPDATE ON public.careflow_queue
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_queue_notify();

-- TYPE 7a: Doctor flips Available Now ON or sets OPD delay minutes
CREATE OR REPLACE FUNCTION public.careflow_trg_doctor_status_notify()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_doc_name TEXT;
  v_clinic_name TEXT := 'the clinic';
  v_today_ist DATE := (now() AT TIME ZONE 'Asia/Kolkata')::DATE;
  v_pat RECORD;
BEGIN
  v_doc_name := public.careflow_clean_doctor_name(NEW.id);

  SELECT COALESCE(NULLIF(trim(c.name), ''), 'the clinic')
  INTO v_clinic_name
  FROM public.clinic_doctors cd
  JOIN public.clinics c ON c.id = cd.clinic_id
  WHERE cd.doctor_id = NEW.id AND COALESCE(cd.active, true) = true
  LIMIT 1;
  v_clinic_name := COALESCE(v_clinic_name, 'the clinic');

  -- Doctor flipped Available Now ON
  IF COALESCE(NEW.is_available_now, false) = true
     AND COALESCE(OLD.is_available_now, false) = false THEN
    FOR v_pat IN (
      SELECT DISTINCT patient_id FROM (
        SELECT a.patient_id
        FROM public.careflow_appointments a
        WHERE a.doctor_id = NEW.id
          AND a.appointment_date = v_today_ist
          AND lower(COALESCE(a.status, '')) NOT IN ('cancelled', 'rejected', 'completed')
        UNION
        SELECT f.patient_id
        FROM public.doctor_follows f
        WHERE f.doctor_id = NEW.id
      ) recipients
      WHERE patient_id IS NOT NULL
    ) LOOP
      PERFORM public.careflow_enqueue_notification(
        p_user_id := v_pat.patient_id,
        p_type := 'doctor_available',
        p_category := 'clinic_updates',
        p_title := 'Doctor Available',
        p_body := 'Dr. ' || v_doc_name || ' is now available at ' || v_clinic_name || '.',
        p_target_screen := 'doctor_clinic',
        p_target_id := NEW.id::TEXT,
        p_dedupe_key := 'doc_avail:' || NEW.id::TEXT || ':' || v_pat.patient_id::TEXT || ':' || v_today_ist::TEXT
      );
    END LOOP;
  END IF;

  -- Doctor set OPD delay (> 0)
  IF COALESCE(NEW.opd_delay_minutes, 0) > 0
     AND COALESCE(NEW.opd_delay_minutes, 0) IS DISTINCT FROM COALESCE(OLD.opd_delay_minutes, 0) THEN
    FOR v_pat IN (
      SELECT DISTINCT a.patient_id
      FROM public.careflow_appointments a
      WHERE a.doctor_id = NEW.id
        AND a.appointment_date = v_today_ist
        AND lower(COALESCE(a.status, '')) NOT IN ('cancelled', 'rejected', 'completed')
    ) LOOP
      PERFORM public.careflow_enqueue_notification(
        p_user_id := v_pat.patient_id,
        p_type := 'clinic_delayed',
        p_category := 'clinic_updates',
        p_title := 'Clinic Delay Update',
        p_body := 'OPD at ' || v_clinic_name || ' is running about ' || NEW.opd_delay_minutes || ' min late today.',
        p_target_screen := 'queue_status',
        p_target_id := NEW.id::TEXT,
        p_dedupe_key := 'doc_delay:' || NEW.id::TEXT || ':' || v_pat.patient_id::TEXT || ':' || v_today_ist::TEXT || ':' || NEW.opd_delay_minutes
      );
    END LOOP;
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_doctor_status ON public.doctors;
CREATE TRIGGER trg_notify_doctor_status
  AFTER UPDATE ON public.doctors
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_doctor_status_notify();

-- TYPE 7b: Clinic sets OPD delay (> 0)
CREATE OR REPLACE FUNCTION public.careflow_trg_clinic_delay_notify()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today_ist DATE := (now() AT TIME ZONE 'Asia/Kolkata')::DATE;
  v_clinic_name TEXT := COALESCE(NULLIF(trim(NEW.name), ''), 'the clinic');
  v_pat RECORD;
BEGIN
  IF COALESCE(NEW.opd_delay_minutes, 0) > 0
     AND COALESCE(NEW.opd_delay_minutes, 0) IS DISTINCT FROM COALESCE(OLD.opd_delay_minutes, 0) THEN
    FOR v_pat IN (
      SELECT DISTINCT a.patient_id
      FROM public.careflow_appointments a
      WHERE a.clinic_id = NEW.id
        AND a.appointment_date = v_today_ist
        AND lower(COALESCE(a.status, '')) NOT IN ('cancelled', 'rejected', 'completed')
    ) LOOP
      PERFORM public.careflow_enqueue_notification(
        p_user_id := v_pat.patient_id,
        p_type := 'clinic_delayed',
        p_category := 'clinic_updates',
        p_title := 'Clinic Delay Update',
        p_body := 'OPD at ' || v_clinic_name || ' is running about ' || NEW.opd_delay_minutes || ' min late today.',
        p_target_screen := 'queue_status',
        p_target_id := NEW.id::TEXT,
        p_dedupe_key := 'clin_delay:' || NEW.id::TEXT || ':' || v_pat.patient_id::TEXT || ':' || v_today_ist::TEXT || ':' || NEW.opd_delay_minutes
      );
    END LOOP;
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_clinic_delay ON public.clinics;
CREATE TRIGGER trg_notify_clinic_delay
  AFTER UPDATE ON public.clinics
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_clinic_delay_notify();

-- TYPE 8: Lab Report Uploaded (respects IST quiet hours via careflow_enqueue_notification)
CREATE OR REPLACE FUNCTION public.careflow_trg_report_uploaded_notify()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_first_name TEXT := 'Your patient';
BEGIN
  IF NEW.patient_id IS NOT NULL THEN
    PERFORM public.careflow_enqueue_notification(
      p_user_id := NEW.patient_id,
      p_type := 'report_uploaded',
      p_category := 'reports_records',
      p_title := 'Lab Report Uploaded',
      p_body := 'Your lab report is uploaded and ready to view in CareFlow.',
      p_target_screen := 'medical_history',
      p_target_id := NEW.id::TEXT,
      p_data_payload := jsonb_build_object('report_id', NEW.id),
      p_dedupe_key := 'report_uploaded:' || NEW.id::TEXT
    );

    SELECT COALESCE(
      NULLIF(split_part(trim(COALESCE(full_name, '')), ' ', 1), ''),
      'Your patient'
    )
    INTO v_first_name
    FROM public.profiles
    WHERE id = NEW.patient_id;
  END IF;

  IF NEW.doctor_id IS NOT NULL AND NEW.doctor_id IS DISTINCT FROM NEW.patient_id THEN
    PERFORM public.careflow_enqueue_notification(
      p_user_id := NEW.doctor_id,
      p_type := 'report_uploaded',
      p_category := 'reports_records',
      p_title := 'New Lab Report',
      p_body := v_first_name || ' has a new lab report ready to review.',
      p_target_screen := 'medical_history',
      p_target_id := NEW.id::TEXT,
      p_data_payload := jsonb_build_object('report_id', NEW.id, 'patient_id', NEW.patient_id),
      p_dedupe_key := 'report_uploaded_doc:' || NEW.id::TEXT
    );
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_report_uploaded ON public.careflow_reports;
CREATE TRIGGER trg_notify_report_uploaded
  AFTER INSERT ON public.careflow_reports
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_report_uploaded_notify();

-- TYPE 12a: New distinct device FCM token -> security_alert (bypasses quiet hours & muting)
CREATE OR REPLACE FUNCTION public.careflow_trg_new_device_login_security()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_has_other_token BOOLEAN := false;
BEGIN
  SELECT EXISTS (
    SELECT 1
    FROM public.user_fcm_tokens
    WHERE user_id = NEW.user_id
      AND fcm_token != NEW.fcm_token
  ) INTO v_has_other_token;

  IF v_has_other_token THEN
    PERFORM public.careflow_enqueue_notification(
      p_user_id := NEW.user_id,
      p_type := 'security_alert',
      p_category := 'security_alerts',
      p_title := 'Security Alert',
      p_body := 'New login detected on your CareFlow account.',
      p_target_screen := 'security_settings',
      p_target_id := NEW.id::TEXT,
      p_dedupe_key := 'sec_login:' || NEW.user_id::TEXT || ':' || md5(NEW.fcm_token)
    );
  END IF;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_new_device_login ON public.user_fcm_tokens;
CREATE TRIGGER trg_notify_new_device_login
  BEFORE INSERT ON public.user_fcm_tokens
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_new_device_login_security();

-- TYPE 12b: Record deleted from medical history or reports -> security_alert
CREATE OR REPLACE FUNCTION public.careflow_trg_record_deleted_security()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF OLD.patient_id IS NOT NULL THEN
    PERFORM public.careflow_enqueue_notification(
      p_user_id := OLD.patient_id,
      p_type := 'security_alert',
      p_category := 'security_alerts',
      p_title := 'Security Alert',
      p_body := 'A record was removed from your medical history.',
      p_target_screen := 'security_settings',
      p_target_id := OLD.id::TEXT,
      p_dedupe_key := 'sec_del:' || TG_TABLE_NAME || ':' || OLD.id::TEXT
    );
  END IF;
  RETURN OLD;
EXCEPTION WHEN OTHERS THEN
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_report_deleted ON public.careflow_reports;
CREATE TRIGGER trg_notify_report_deleted
  AFTER DELETE ON public.careflow_reports
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_record_deleted_security();

DROP TRIGGER IF EXISTS trg_notify_med_history_deleted ON public.careflow_patient_medical_history;
CREATE TRIGGER trg_notify_med_history_deleted
  AFTER DELETE ON public.careflow_patient_medical_history
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_record_deleted_security();

-- ============================================================================
-- 9. FUNCTION PRIVILEGES HARDENING
-- ============================================================================
REVOKE EXECUTE ON FUNCTION public.careflow_enqueue_notification(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT, UUID, BOOLEAN) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_enqueue_notification(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT, UUID, BOOLEAN) TO service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_enqueue_refill_and_followup_reminders() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_enqueue_refill_and_followup_reminders() TO service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_mark_all_notifications_read() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_mark_all_notifications_read() TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';

-- ============================================================================
-- 10. OPTIONAL pg_cron + pg_net + Database Webhook SQL (Run in SQL Editor)
-- ============================================================================
--
-- CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;
-- CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA extensions;
-- 
-- 1. Store secrets once in Supabase Vault (replace placeholders):
-- SELECT vault.create_secret('https://cwzymgamqijeoeqnnkvc.supabase.co', 'careflow_project_url');
-- SELECT vault.create_secret('<YOUR_SUPABASE_SERVICE_ROLE_KEY>', 'careflow_service_role_key');
-- 
-- 2. Job A: Dispatch due notifications every 5 minutes
-- SELECT cron.schedule(
--   'careflow-send-notification-5m',
--   '*/5 * * * *',
--   $$
--   SELECT net.http_post(
--     url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'careflow_project_url' LIMIT 1)
--            || '/functions/v1/send-notification',
--     headers := jsonb_build_object(
--       'Content-Type', 'application/json',
--       'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'careflow_service_role_key' LIMIT 1)
--     ),
--     body := '{"mode":"dispatch_due"}'::jsonb
--   );
--   $$
-- );
-- 
-- 3. Job B: Missed-dose medicine reminder check every 15 minutes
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
-- 4. Job C: Daily refill & follow-up sweep at 04:00 UTC (09:30 IST)
-- SELECT cron.schedule(
--   'careflow-daily-notification-sweep',
--   '0 4 * * *',
--   $$
--   SELECT net.http_post(
--     url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'careflow_project_url' LIMIT 1)
--            || '/functions/v1/send-notification',
--     headers := jsonb_build_object(
--       'Content-Type', 'application/json',
--       'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'careflow_service_role_key' LIMIT 1)
--     ),
--     body := '{"mode":"daily_sweep"}'::jsonb
--   );
--   $$
-- );
-- 
-- Optional Database Webhook (instant push on INSERT into public.notifications):
-- Dashboard -> Database -> Webhooks -> Create webhook on `public.notifications` (INSERT)
-- URL: https://cwzymgamqijeoeqnnkvc.supabase.co/functions/v1/send-notification
-- Header: Authorization: Bearer <YOUR_SUPABASE_SERVICE_ROLE_KEY>
-- Body matches { "notification_id": "<record.id>" } (send-notification handles both direct and webhook record payloads!).
--
