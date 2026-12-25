-- ============================================================================
-- CAREFLOW MIGRATION: Fix Medicine Delete, Pause/Resume & Dropdown Fields
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261231000000
-- Strictly additive & idempotent. Does NOT edit prior applied migrations.
-- Preserves permanent taken/missed dose history and non-deletion triggers.
-- ============================================================================

-- 1. ADDITIVE COLUMNS ON public.medication_reminders
ALTER TABLE IF EXISTS public.medication_reminders
  ADD COLUMN IF NOT EXISTS medicine_type TEXT,
  ADD COLUMN IF NOT EXISTS frequency TEXT,
  ADD COLUMN IF NOT EXISTS caretaker_contact_id UUID REFERENCES public.emergency_contacts(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS paused_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS resumed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS removed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_medication_reminders_patient_live
  ON public.medication_reminders (patient_id, is_active, start_date)
  WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_medication_reminders_caretaker_contact
  ON public.medication_reminders (caretaker_contact_id)
  WHERE caretaker_contact_id IS NOT NULL;

-- 2. EXPAND STATUS CHECK CONSTRAINTS SAFELY TO ALLOW 'cancelled'
DO $$
DECLARE
  v_con_name TEXT;
BEGIN
  IF to_regclass('public.careflow_medication_adherence') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_medication_adherence'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) LIKE '%status%'
        AND pg_get_constraintdef(oid) NOT LIKE '%escalation_status%'
    ) LOOP
      EXECUTE 'ALTER TABLE public.careflow_medication_adherence DROP CONSTRAINT ' || quote_ident(v_con_name);
    END LOOP;

    ALTER TABLE public.careflow_medication_adherence
      ADD CONSTRAINT careflow_medication_adherence_status_check
      CHECK (status IN ('scheduled', 'taken', 'not_taken', 'unconfirmed', 'missed', 'cancelled'));
  END IF;

  IF to_regclass('public.careflow_scheduled_doses') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_scheduled_doses'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) LIKE '%status%'
    ) LOOP
      EXECUTE 'ALTER TABLE public.careflow_scheduled_doses DROP CONSTRAINT ' || quote_ident(v_con_name);
    END LOOP;

    ALTER TABLE public.careflow_scheduled_doses
      ADD CONSTRAINT careflow_scheduled_doses_status_check
      CHECK (status IN ('pending', 'scheduled', 'taken', 'skipped', 'missed', 'not_taken', 'cancelled'));
  END IF;
END $$;

-- 3. RLS POLICIES ON public.medication_reminders
--    - Allow patient owners to manage/delete BOTH patient & doctor reminders they own.
--    - Allow authorized active family managers (careflow_family_access) to read & update.
ALTER TABLE public.medication_reminders ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.medication_reminders TO authenticated, service_role;

DROP POLICY IF EXISTS "Patients can delete own patient reminders" ON public.medication_reminders;
DROP POLICY IF EXISTS "Patients can delete own reminders" ON public.medication_reminders;
CREATE POLICY "Patients can delete own reminders"
  ON public.medication_reminders
  FOR DELETE
  TO authenticated
  USING (patient_id = auth.uid());

DROP POLICY IF EXISTS "Family managers can read linked patient reminders" ON public.medication_reminders;
CREATE POLICY "Family managers can read linked patient reminders"
  ON public.medication_reminders
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = medication_reminders.patient_id
        AND fa.family_user_id = auth.uid()
        AND COALESCE(fa.active, true) = true
    )
  );

DROP POLICY IF EXISTS "Family managers can update linked patient reminders" ON public.medication_reminders;
CREATE POLICY "Family managers can update linked patient reminders"
  ON public.medication_reminders
  FOR UPDATE
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = medication_reminders.patient_id
        AND fa.family_user_id = auth.uid()
        AND COALESCE(fa.active, true) = true
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = medication_reminders.patient_id
        AND fa.family_user_id = auth.uid()
        AND COALESCE(fa.active, true) = true
    )
  );

-- 4. DROP OLD 2-ARG SIGNATURE & CREATE 3-ARG careflow_generate_reminder_dose_logs
--    Filters out paused, removed, and deleted reminders, and skips past doses when
--    p_skip_past = true (or earlier than resumed_at) so resuming never spams alerts.
DROP FUNCTION IF EXISTS public.careflow_generate_reminder_dose_logs(UUID, INT);
DROP FUNCTION IF EXISTS public.careflow_generate_reminder_dose_logs(UUID, INT, BOOLEAN);

CREATE OR REPLACE FUNCTION public.careflow_generate_reminder_dose_logs(
  p_reminder_id UUID DEFAULT NULL,
  p_days_ahead INT DEFAULT 1,
  p_skip_past BOOLEAN DEFAULT false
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
      AND r.deleted_at IS NULL
      AND r.removed_at IS NULL
      AND (p_reminder_id IS NULL OR r.id = p_reminder_id)
      AND (
        v_is_service
        OR r.patient_id = v_caller
        OR r.added_by_user_id = v_caller
        OR EXISTS (
          SELECT 1 FROM public.careflow_family_access fa
          WHERE fa.patient_id = r.patient_id
            AND fa.family_user_id = v_caller
            AND COALESCE(fa.active, true) = true
        )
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

            -- Do not regenerate historical doses from before resume or before now when p_skip_past = true
            IF v_rem.resumed_at IS NOT NULL AND v_sched_at < v_rem.resumed_at THEN
              CONTINUE;
            END IF;
            IF p_skip_past AND v_sched_at < (now() - interval '1 minute') THEN
              CONTINUE;
            END IF;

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

-- 5. ATOMIC RPC: careflow_delete_medicine_reminder
--    Soft-deletes cleanly without tripping clinical non-deletion triggers / FKs.
--    Preserves permanent taken/missed dose history forever while cancelling all
--    pending/scheduled doses, alerts, and future notifications immediately.
CREATE OR REPLACE FUNCTION public.careflow_delete_medicine_reminder(
  p_reminder_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rem RECORD;
  v_caller UUID := auth.uid();
  v_is_service BOOLEAN := (auth.role() = 'service_role' OR v_caller IS NULL);
  v_cancelled_logs INT := 0;
  v_cancelled_alerts INT := 0;
BEGIN
  IF p_reminder_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Reminder ID is required.');
  END IF;

  SELECT * INTO v_rem
  FROM public.medication_reminders
  WHERE id = p_reminder_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Medicine reminder not found.');
  END IF;

  IF NOT v_is_service AND NOT (
    v_rem.patient_id = v_caller
    OR v_rem.added_by_user_id = v_caller
    OR EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = v_rem.patient_id
        AND fa.family_user_id = v_caller
        AND COALESCE(fa.active, true) = true
    )
    OR public.careflow_is_platform_admin(v_caller)
  ) THEN
    RAISE EXCEPTION 'Unauthorized: You do not have permission to delete this medicine.';
  END IF;

  UPDATE public.medication_reminders
  SET is_active = false,
      paused_at = NULL,
      removed_at = COALESCE(removed_at, now()),
      deleted_at = COALESCE(deleted_at, now()),
      updated_at = now()
  WHERE id = p_reminder_id;

  -- Cancel all pending/scheduled dose logs (keeps taken/missed history intact)
  UPDATE public.medication_dose_logs
  SET status = 'cancelled',
      superseded_at = COALESCE(superseded_at, now()),
      updated_at = now()
  WHERE reminder_id = p_reminder_id
    AND status IN ('pending', 'scheduled')
    AND superseded_at IS NULL;

  GET DIAGNOSTICS v_cancelled_logs = ROW_COUNT;

  -- Clean up linked legacy prescription/adherence/scheduled rows if present
  IF v_rem.prescription_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.medication_reminders other
      WHERE other.prescription_id = v_rem.prescription_id
        AND other.id <> p_reminder_id
        AND other.deleted_at IS NULL
    ) THEN
      UPDATE public.careflow_prescriptions
      SET status = 'discontinued'
      WHERE id = v_rem.prescription_id
        AND status = 'active';
    END IF;

    IF to_regclass('public.careflow_medication_alert_events') IS NOT NULL
       AND to_regclass('public.careflow_medication_adherence') IS NOT NULL THEN
      UPDATE public.careflow_medication_alert_events ae
      SET status = 'dose_resolved',
          failure_reason = 'Medicine deleted by user',
          updated_at = now()
      FROM public.careflow_medication_adherence ma
      WHERE ae.dose_id = ma.id
        AND ma.prescription_id = v_rem.prescription_id
        AND ae.status IN ('created', 'attempted', 'processing');

      GET DIAGNOSTICS v_cancelled_alerts = ROW_COUNT;
    END IF;

    IF to_regclass('public.careflow_medication_adherence') IS NOT NULL THEN
      UPDATE public.careflow_medication_adherence
      SET status = 'cancelled',
          escalation_status = 'resolved',
          updated_at = now()
      WHERE prescription_id = v_rem.prescription_id
        AND status IN ('scheduled', 'unconfirmed');
    END IF;

    IF to_regclass('public.careflow_scheduled_doses') IS NOT NULL THEN
      UPDATE public.careflow_scheduled_doses
      SET status = 'cancelled'
      WHERE prescription_id = v_rem.prescription_id
        AND status IN ('pending', 'scheduled');
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'id', p_reminder_id,
    'deleted_at', now(),
    'cancelled_logs', v_cancelled_logs,
    'cancelled_alerts', v_cancelled_alerts
  );
END;
$$;

-- 6. ATOMIC RPC: careflow_set_medicine_reminder_active (Pause / Resume)
CREATE OR REPLACE FUNCTION public.careflow_set_medicine_reminder_active(
  p_reminder_id UUID,
  p_is_active BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rem RECORD;
  v_caller UUID := auth.uid();
  v_is_service BOOLEAN := (auth.role() = 'service_role' OR v_caller IS NULL);
  v_affected_logs INT := 0;
BEGIN
  IF p_reminder_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Reminder ID is required.');
  END IF;

  SELECT * INTO v_rem
  FROM public.medication_reminders
  WHERE id = p_reminder_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Medicine reminder not found.');
  END IF;

  IF v_rem.deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Cannot modify a deleted medicine reminder.');
  END IF;

  IF NOT v_is_service AND NOT (
    v_rem.patient_id = v_caller
    OR v_rem.added_by_user_id = v_caller
    OR EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = v_rem.patient_id
        AND fa.family_user_id = v_caller
        AND COALESCE(fa.active, true) = true
    )
    OR public.careflow_is_platform_admin(v_caller)
  ) THEN
    RAISE EXCEPTION 'Unauthorized: You do not have permission to update this medicine.';
  END IF;

  IF p_is_active THEN
    UPDATE public.medication_reminders
    SET is_active = true,
        paused_at = NULL,
        removed_at = NULL,
        resumed_at = now(),
        updated_at = now()
    WHERE id = p_reminder_id;

    -- Restore ONLY upcoming doses within the active course window (skip past doses)
    PERFORM public.careflow_generate_reminder_dose_logs(p_reminder_id, 1, true);
  ELSE
    UPDATE public.medication_reminders
    SET is_active = false,
        paused_at = now(),
        updated_at = now()
    WHERE id = p_reminder_id;

    UPDATE public.medication_dose_logs
    SET status = 'cancelled',
        superseded_at = COALESCE(superseded_at, now()),
        updated_at = now()
    WHERE reminder_id = p_reminder_id
      AND status IN ('pending', 'scheduled')
      AND notified_missed_at IS NULL
      AND superseded_at IS NULL;

    GET DIAGNOSTICS v_affected_logs = ROW_COUNT;

    IF v_rem.prescription_id IS NOT NULL
       AND to_regclass('public.careflow_medication_alert_events') IS NOT NULL
       AND to_regclass('public.careflow_medication_adherence') IS NOT NULL THEN
      UPDATE public.careflow_medication_alert_events ae
      SET status = 'dose_resolved',
          failure_reason = 'Medicine paused by user',
          updated_at = now()
      FROM public.careflow_medication_adherence ma
      WHERE ae.dose_id = ma.id
        AND ma.prescription_id = v_rem.prescription_id
        AND ae.status IN ('created', 'attempted', 'processing');
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'id', p_reminder_id,
    'is_active', p_is_active,
    'superseded_logs', v_affected_logs
  );
END;
$$;

-- 7. UPDATE careflow_get_due_missed_dose_logs
--    Excludes paused, removed, deleted reminders and pre-resume historical doses.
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
  PERFORM public.careflow_generate_reminder_dose_logs(NULL, 0, false);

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
    AND r.deleted_at IS NULL
    AND r.removed_at IS NULL
    AND l.scheduled_at IS NOT NULL
    AND l.notified_missed_at IS NULL
    AND l.superseded_at IS NULL
    AND (r.resumed_at IS NULL OR l.scheduled_at >= r.resumed_at)
    AND (
      r.end_date IS NULL
      OR (l.scheduled_at AT TIME ZONE COALESCE(NULLIF(trim(r.timezone), ''), 'Asia/Kolkata'))::DATE <= r.end_date
    )
    AND (l.scheduled_at + (COALESCE(r.grace_minutes, 30) * interval '1 minute')) <= now()
  ORDER BY l.scheduled_at ASC
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 500);
END;
$$;

-- 8. UPDATE careflow_claim_and_process_due_doses
--    Skips legacy careflow_medication_adherence rows linked to discontinued/completed
--    prescriptions OR paused/removed/deleted medication_reminders (or pre-resume times).
CREATE OR REPLACE FUNCTION public.careflow_claim_and_process_due_doses(p_limit INT DEFAULT 50)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dose RECORD;
  v_family RECORD;
  v_em RECORD;
  v_processed_count INT := 0;
  v_escalated_count INT := 0;
BEGIN
  FOR v_dose IN (
    SELECT a.*
    FROM public.careflow_medication_adherence a
    LEFT JOIN public.careflow_prescriptions rx
      ON rx.id = a.prescription_id
    WHERE a.scheduled_time <= now()
      AND a.status = 'scheduled'
      AND (rx.id IS NULL OR COALESCE(lower(rx.status), 'active') = 'active')
      AND NOT EXISTS (
        SELECT 1
        FROM public.medication_reminders r
        WHERE r.patient_id = a.patient_id
          AND (
            (a.prescription_id IS NOT NULL AND r.prescription_id = a.prescription_id)
            OR lower(trim(r.medicine_name)) = lower(trim(COALESCE(a.medicine_name, '')))
          )
          AND (
            r.is_active = false
            OR r.removed_at IS NOT NULL
            OR r.deleted_at IS NOT NULL
            OR (r.resumed_at IS NOT NULL AND a.scheduled_time < r.resumed_at)
          )
      )
    ORDER BY a.scheduled_time ASC
    LIMIT p_limit
    FOR UPDATE OF a SKIP LOCKED
  ) LOOP
    UPDATE public.careflow_medication_adherence
    SET status = 'unconfirmed',
        reminder_sent_at = now(),
        caregiver_escalated_at = now(),
        escalation_status = 'escalated',
        updated_at = now()
    WHERE id = v_dose.id;

    INSERT INTO public.careflow_medication_alert_events (
      dose_id,
      event_type,
      recipient_type,
      recipient_id,
      delivery_channel,
      payload,
      status,
      dispatched_at
    ) VALUES (
      v_dose.id,
      'patient_reminder',
      'patient',
      v_dose.patient_id::TEXT,
      'in_app',
      jsonb_build_object(
        'title', 'Time for your medicine',
        'body', 'Your scheduled dose of ' || v_dose.medicine_name || ' is due. Please confirm your dose.',
        'dose_id', v_dose.id,
        'medicine_name', v_dose.medicine_name,
        'scheduled_time', v_dose.scheduled_time,
        'actions', jsonb_build_array('Taken', 'Not taken')
      ),
      'delivered',
      now()
    ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;

    INSERT INTO public.careflow_notifications (
      user_id,
      title,
      body,
      type,
      dose_id,
      action_type,
      is_read,
      fcm_status,
      created_at
    ) VALUES (
      v_dose.patient_id,
      'Time for your medicine',
      'Your scheduled dose of ' || v_dose.medicine_name || ' is due. Please confirm your dose.',
      'medication_reminder',
      v_dose.id,
      'dose_confirmation',
      false,
      'skipped',
      now()
    );

    IF EXISTS (
      SELECT 1 FROM public.careflow_device_tokens
      WHERE user_id = v_dose.patient_id AND is_active = true
    ) THEN
      INSERT INTO public.careflow_medication_alert_events (
        dose_id,
        event_type,
        recipient_type,
        recipient_id,
        delivery_channel,
        payload,
        status,
        created_at
      ) VALUES (
        v_dose.id,
        'patient_reminder',
        'patient',
        v_dose.patient_id::TEXT,
        'fcm',
        jsonb_build_object(
          'title', 'CareFlow Reminder',
          'body', 'You have a scheduled dose due. Tap to confirm in CareFlow.',
          'dose_id', v_dose.id,
          'type', 'medication_reminder',
          'scheduled_time', v_dose.scheduled_time
        ),
        'created',
        now()
      ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
    END IF;

    FOR v_family IN (
      SELECT fa.family_user_id
      FROM public.careflow_family_access fa
      JOIN public.careflow_medication_alert_consents mac
        ON mac.patient_id = fa.patient_id
       AND mac.family_user_id = fa.family_user_id
       AND mac.consent_status = 'granted'
       AND mac.medication_alert_permission = true
      WHERE fa.patient_id = v_dose.patient_id
        AND fa.active = true
    ) LOOP
      INSERT INTO public.careflow_medication_alert_events (
        dose_id,
        event_type,
        recipient_type,
        recipient_id,
        delivery_channel,
        payload,
        status,
        dispatched_at
      ) VALUES (
        v_dose.id,
        'caregiver_escalation',
        'family',
        v_family.family_user_id::TEXT,
        'in_app',
        jsonb_build_object(
          'title', 'CareFlow — Medicine dose not confirmed',
          'body', 'A scheduled dose was not confirmed on schedule.',
          'dose_id', v_dose.id,
          'patient_id', v_dose.patient_id,
          'scheduled_time', v_dose.scheduled_time
        ),
        'delivered',
        now()
      ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;

      INSERT INTO public.careflow_notifications (
        user_id,
        title,
        body,
        type,
        dose_id,
        action_type,
        is_read,
        fcm_status,
        created_at
      ) VALUES (
        v_family.family_user_id,
        'CareFlow — Medicine dose not confirmed',
        'A scheduled medication dose was not confirmed on schedule. Tap to review.',
        'caregiver_alert',
        v_dose.id,
        'escalation_review',
        false,
        'skipped',
        now()
      );

      IF EXISTS (
        SELECT 1 FROM public.careflow_device_tokens
        WHERE user_id = v_family.family_user_id AND is_active = true
      ) THEN
        INSERT INTO public.careflow_medication_alert_events (
          dose_id,
          event_type,
          recipient_type,
          recipient_id,
          delivery_channel,
          payload,
          status,
          created_at
        ) VALUES (
          v_dose.id,
          'caregiver_escalation',
          'family',
          v_family.family_user_id::TEXT,
          'fcm',
          jsonb_build_object(
            'title', 'CareFlow Caregiver Alert',
            'body', 'A scheduled dose was not confirmed. Tap to review in CareFlow.',
            'dose_id', v_dose.id,
            'patient_id', v_dose.patient_id,
            'type', 'caregiver_alert',
            'scheduled_time', v_dose.scheduled_time
          ),
          'created',
          now()
        ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
      END IF;

      v_escalated_count := v_escalated_count + 1;
    END LOOP;

    FOR v_em IN (
      SELECT ec.id, ec.name, ec.phone
      FROM public.emergency_contacts ec
      JOIN public.careflow_medication_alert_consents mac
        ON mac.patient_id = ec.patient_id
       AND mac.emergency_contact_id = ec.id
       AND mac.consent_status = 'granted'
       AND mac.medication_alert_permission = true
      WHERE ec.patient_id = v_dose.patient_id
    ) LOOP
      INSERT INTO public.careflow_medication_alert_events (
        dose_id,
        event_type,
        recipient_type,
        recipient_id,
        delivery_channel,
        payload,
        status,
        failure_reason,
        created_at
      ) VALUES (
        v_dose.id,
        'caregiver_escalation',
        'emergency_contact',
        v_em.id::TEXT,
        'sms',
        jsonb_build_object(
          'contact_name', v_em.name,
          'phone', v_em.phone,
          'title', 'CareFlow — Medicine dose not confirmed',
          'body', 'A scheduled medication dose was not confirmed on schedule.'
        ),
        'pending_provider_config',
        'External SMS gateway credentials not configured in current environment',
        now()
      ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
    END LOOP;

    v_processed_count := v_processed_count + 1;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'doses_processed', v_processed_count,
    'caregiver_escalations_created', v_escalated_count
  );
END;
$$;

-- 9. UPDATE careflow_enqueue_refill_and_followup_reminders
--    Skips removed/deleted medication reminders so refill alerts never fire for them.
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
  IF to_regclass('public.medication_reminders') IS NOT NULL THEN
    FOR v_rem IN (
      SELECT *
      FROM public.medication_reminders
      WHERE is_active = true
        AND removed_at IS NULL
        AND deleted_at IS NULL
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

-- 10. PRIVILEGES HARDENING
REVOKE EXECUTE ON FUNCTION public.careflow_delete_medicine_reminder(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_delete_medicine_reminder(UUID) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_set_medicine_reminder_active(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_set_medicine_reminder_active(UUID, BOOLEAN) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_generate_reminder_dose_logs(UUID, INT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_generate_reminder_dose_logs(UUID, INT, BOOLEAN) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_get_due_missed_dose_logs(INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_get_due_missed_dose_logs(INT) TO service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_claim_and_process_due_doses(INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_claim_and_process_due_doses(INT) TO service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_enqueue_refill_and_followup_reminders() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_enqueue_refill_and_followup_reminders() TO service_role;

NOTIFY pgrst, 'reload schema';
