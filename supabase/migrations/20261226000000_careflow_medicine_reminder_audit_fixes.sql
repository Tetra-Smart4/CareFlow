-- ============================================================================
-- CAREFLOW MIGRATION: Medicine Reminder End-to-End Audit Fixes
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261226000000
-- Strictly additive & idempotent. Does NOT edit prior applied migrations.
-- ============================================================================

-- ============================================================================
-- 1. SUPERSEDING STALE PENDING DOSE LOGS (keeps non-deletion trigger intact)
-- ============================================================================
ALTER TABLE IF EXISTS public.medication_dose_logs
  ADD COLUMN IF NOT EXISTS superseded_at TIMESTAMPTZ;

-- Expand status CHECK safely to include 'cancelled' alongside existing values
DO $$
DECLARE
  v_con_name TEXT;
BEGIN
  IF to_regclass('public.medication_dose_logs') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.medication_dose_logs'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) LIKE '%status%'
    ) LOOP
      EXECUTE 'ALTER TABLE public.medication_dose_logs DROP CONSTRAINT ' || quote_ident(v_con_name);
    END LOOP;

    ALTER TABLE public.medication_dose_logs
      ADD CONSTRAINT medication_dose_logs_status_check
      CHECK (status IN ('pending', 'scheduled', 'taken', 'missed', 'not_taken', 'cancelled'));
  END IF;
END $$;

DROP INDEX IF EXISTS public.idx_dose_logs_missed_due;
CREATE INDEX idx_dose_logs_missed_due
  ON public.medication_dose_logs (status, scheduled_at)
  WHERE status = 'pending' AND notified_missed_at IS NULL AND superseded_at IS NULL;

-- RPC to supersede unnotified pending dose logs when reminder times / end_date / active change
CREATE OR REPLACE FUNCTION public.careflow_supersede_pending_reminder_logs(
  p_reminder_id UUID,
  p_only_after TIMESTAMPTZ DEFAULT NULL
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
  v_count INT := 0;
BEGIN
  IF p_reminder_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'reminder_id is required');
  END IF;

  SELECT * INTO v_rem
  FROM public.medication_reminders
  WHERE id = p_reminder_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Reminder not found');
  END IF;

  IF NOT v_is_service AND NOT (
    v_rem.patient_id = v_caller
    OR v_rem.added_by_user_id = v_caller
    OR public.careflow_has_active_access(v_rem.patient_id, v_caller)
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = v_rem.patient_id AND a.doctor_id = v_caller
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_prescriptions p
      WHERE p.patient_id = v_rem.patient_id AND p.doctor_id = v_caller
    )
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Cannot modify dose logs for this reminder.';
  END IF;

  UPDATE public.medication_dose_logs
  SET status = 'cancelled',
      superseded_at = now(),
      updated_at = now()
  WHERE reminder_id = p_reminder_id
    AND status = 'pending'
    AND notified_missed_at IS NULL
    AND superseded_at IS NULL
    AND (p_only_after IS NULL OR scheduled_at >= p_only_after);

  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('success', true, 'superseded_count', v_count);
END;
$$;

-- ============================================================================
-- 2. UPDATE careflow_get_due_missed_dose_logs
--    Excludes superseded/cancelled rows & rows past reminder end_date in local tz
-- ============================================================================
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
    AND l.superseded_at IS NULL
    AND (
      r.end_date IS NULL
      OR (l.scheduled_at AT TIME ZONE COALESCE(NULLIF(trim(r.timezone), ''), 'Asia/Kolkata'))::DATE <= r.end_date
    )
    AND (l.scheduled_at + (COALESCE(r.grace_minutes, 30) * interval '1 minute')) <= now()
  ORDER BY l.scheduled_at ASC
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 500);
END;
$$;

-- ============================================================================
-- 3. FIX SILENT-SYNC RACE CONDITION ON DOCTOR PRESCRIPTION REMINDERS
--    - careflow_prescriptions trigger sends ONE visible banner (no premature sync)
--    - medication_reminders trigger sends deduped silent_only sync_reminders push
--      after the reminder row actually exists
-- ============================================================================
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
      'prescription_id', NEW.id
    ),
    p_dedupe_key := 'rx_added:' || NEW.id::TEXT
  );
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_trg_doctor_reminder_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dedupe TEXT;
BEGIN
  IF COALESCE(lower(NEW.source), 'patient') != 'doctor' OR NEW.is_active IS DISTINCT FROM true THEN
    RETURN NEW;
  END IF;

  -- Dedupe per prescription (or per patient + minute if no prescription_id)
  v_dedupe := 'rx_sync:' || COALESCE(
    NEW.prescription_id::TEXT,
    NEW.patient_id::TEXT || ':' || to_char(now(), 'YYYYMMDDHH24MI')
  );

  PERFORM public.careflow_enqueue_notification(
    p_user_id := NEW.patient_id,
    p_type := 'prescription_added',
    p_category := 'medicine_reminders',
    p_title := 'Medicine Reminders Synced',
    p_body := 'Your offline reminders have been updated.',
    p_target_screen := 'medicine_tracker',
    p_target_id := COALESCE(NEW.prescription_id::TEXT, NEW.id::TEXT),
    p_data_payload := jsonb_build_object(
      'silent_action', 'sync_reminders',
      'silent_only', true,
      'prescription_id', NEW.prescription_id,
      'reminder_id', NEW.id
    ),
    p_dedupe_key := v_dedupe
  );
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_doctor_reminder_sync ON public.medication_reminders;
CREATE TRIGGER trg_notify_doctor_reminder_sync
  AFTER INSERT ON public.medication_reminders
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_trg_doctor_reminder_sync();

-- ============================================================================
-- 4. PRIVACY-SAFE LEGACY careflow_log_dose_and_alert_caretaker
--    Omits medicine_name & dosage from caretaker alert copy & event payload.
--    Only sets caretaker_notified = true when a linked CareFlow user is notified.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.careflow_log_dose_and_alert_caretaker(
  p_dose_id UUID DEFAULT NULL,
  p_prescription_id UUID DEFAULT NULL,
  p_medicine_name TEXT DEFAULT NULL,
  p_dosage TEXT DEFAULT NULL,
  p_scheduled_time TIMESTAMPTZ DEFAULT NULL,
  p_status TEXT DEFAULT 'taken',
  p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_dose RECORD;
  v_patient_id UUID;
  v_prescription_id UUID := p_prescription_id;
  v_med_name TEXT;
  v_dosage TEXT;
  v_sched_dt TIMESTAMPTZ;
  v_raw_status TEXT := lower(COALESCE(trim(p_status), 'taken'));
  v_log_status TEXT;
  v_adh_status TEXT;
  v_taken_at TIMESTAMPTZ := NULL;
  v_esc_status TEXT := 'not_required';
  v_dose_log_id UUID;
  v_patient_name TEXT := 'Patient';
  v_first_name TEXT := 'Your family member';
  v_time_label TEXT;
  v_alert_msg TEXT;
  v_caretaker_name TEXT;
  v_caretaker_phone TEXT;
  v_caretaker_notified BOOLEAN := false;
  v_em RECORD;
  v_family RECORD;
  v_matched_user_id UUID;
  v_phone_digits TEXT;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Must be signed in to log medication doses.';
  END IF;

  IF v_raw_status = 'taken' THEN
    v_log_status := 'taken';
    v_adh_status := 'taken';
    v_taken_at := now();
    v_esc_status := 'resolved';
  ELSE
    v_log_status := 'missed';
    v_adh_status := 'not_taken';
    v_esc_status := 'escalated';
  END IF;

  IF p_dose_id IS NOT NULL THEN
    SELECT * INTO v_dose
    FROM public.careflow_medication_adherence
    WHERE id = p_dose_id
    FOR UPDATE;

    IF FOUND THEN
      IF v_dose.patient_id != v_caller THEN
        RAISE EXCEPTION 'Unauthorized: You can only log your own doses.';
      END IF;
      v_patient_id := v_dose.patient_id;
      v_prescription_id := COALESCE(p_prescription_id, v_dose.prescription_id);
      v_med_name := COALESCE(NULLIF(trim(p_medicine_name), ''), v_dose.medicine_name, 'Prescribed Medicine');
      v_dosage := COALESCE(NULLIF(trim(p_dosage), ''), v_dose.dosage, '');
      v_sched_dt := COALESCE(p_scheduled_time, v_dose.scheduled_time, now());

      UPDATE public.careflow_medication_adherence
      SET status = v_adh_status,
          taken_at = COALESCE(v_taken_at, taken_at),
          reported_at = now(),
          patient_notes = COALESCE(NULLIF(trim(p_reason), ''), patient_notes),
          escalation_status = v_esc_status,
          caregiver_escalated_at = CASE WHEN v_log_status = 'missed' THEN COALESCE(caregiver_escalated_at, now()) ELSE caregiver_escalated_at END,
          updated_at = now()
      WHERE id = p_dose_id;
    ELSE
      v_patient_id := v_caller;
      v_med_name := COALESCE(NULLIF(trim(p_medicine_name), ''), 'Prescribed Medicine');
      v_dosage := COALESCE(NULLIF(trim(p_dosage), ''), '');
      v_sched_dt := COALESCE(p_scheduled_time, now());
    END IF;
  ELSE
    v_patient_id := v_caller;
    v_med_name := COALESCE(NULLIF(trim(p_medicine_name), ''), 'Prescribed Medicine');
    v_dosage := COALESCE(NULLIF(trim(p_dosage), ''), '');
    v_sched_dt := COALESCE(p_scheduled_time, now());
  END IF;

  -- Persist permanently in medication_dose_logs (patient's own private record keeps medicine_name)
  IF p_dose_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.careflow_medication_adherence WHERE id = p_dose_id
  ) THEN
    INSERT INTO public.medication_dose_logs (
      patient_id,
      prescription_id,
      adherence_id,
      medicine_name,
      dosage,
      scheduled_time,
      status,
      taken_at,
      reported_at,
      notes,
      created_at,
      updated_at
    ) VALUES (
      v_patient_id,
      v_prescription_id,
      p_dose_id,
      v_med_name,
      v_dosage,
      v_sched_dt,
      v_log_status,
      v_taken_at,
      now(),
      p_reason,
      now(),
      now()
    )
    ON CONFLICT (adherence_id) WHERE adherence_id IS NOT NULL DO UPDATE
      SET status = EXCLUDED.status,
          taken_at = COALESCE(EXCLUDED.taken_at, medication_dose_logs.taken_at),
          reported_at = now(),
          notes = COALESCE(EXCLUDED.notes, medication_dose_logs.notes),
          updated_at = now()
    RETURNING id INTO v_dose_log_id;
  ELSE
    INSERT INTO public.medication_dose_logs (
      patient_id,
      prescription_id,
      medicine_name,
      dosage,
      scheduled_time,
      status,
      taken_at,
      reported_at,
      notes,
      created_at,
      updated_at
    ) VALUES (
      v_patient_id,
      v_prescription_id,
      v_med_name,
      v_dosage,
      v_sched_dt,
      v_log_status,
      v_taken_at,
      now(),
      p_reason,
      now(),
      now()
    )
    RETURNING id INTO v_dose_log_id;
  END IF;

  IF v_log_status = 'missed' THEN
    SELECT COALESCE(NULLIF(trim(full_name), ''), 'Patient')
    INTO v_patient_name
    FROM public.profiles
    WHERE id = v_patient_id;

    v_first_name := COALESCE(NULLIF(split_part(v_patient_name, ' ', 1), ''), 'Your family member');
    v_time_label := to_char(v_sched_dt AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM');

    -- Privacy-safe wording: NEVER include medicine_name, dosage, or diagnosis
    v_alert_msg := v_first_name || ' missed a scheduled ' || v_time_label || ' medicine reminder in CareFlow.';

    -- 1. Check emergency_contacts (match BOTH email and last-10 phone digits)
    FOR v_em IN (
      SELECT id, name, phone, caretaker_email, caretaker_user_id
      FROM public.emergency_contacts
      WHERE patient_id = v_patient_id
        AND COALESCE(notify_on_missed_dose, true) = true
      ORDER BY created_at DESC
    ) LOOP
      v_caretaker_name := COALESCE(v_caretaker_name, NULLIF(trim(v_em.name), ''));
      v_caretaker_phone := COALESCE(v_caretaker_phone, NULLIF(trim(v_em.phone), ''));

      v_matched_user_id := v_em.caretaker_user_id;
      IF v_matched_user_id IS NULL AND NULLIF(trim(v_em.caretaker_email), '') IS NOT NULL THEN
        SELECT pr.id INTO v_matched_user_id
        FROM public.profiles pr
        WHERE lower(pr.email) = lower(trim(v_em.caretaker_email))
        LIMIT 1;
      END IF;
      IF v_matched_user_id IS NULL AND NULLIF(trim(v_em.phone), '') IS NOT NULL THEN
        v_phone_digits := right(regexp_replace(v_em.phone, '\D', '', 'g'), 10);
        IF length(v_phone_digits) >= 10 THEN
          SELECT pr.id INTO v_matched_user_id
          FROM public.profiles pr
          WHERE right(regexp_replace(COALESCE(pr.phone, ''), '\D', '', 'g'), 10) = v_phone_digits
          LIMIT 1;
        END IF;
      END IF;

      IF v_matched_user_id IS NOT NULL THEN
        INSERT INTO public.careflow_notifications (
          user_id,
          title,
          body,
          message,
          type,
          dose_id,
          action_type,
          is_read,
          created_at
        ) VALUES (
          v_matched_user_id,
          'CareFlow Alert',
          v_alert_msg,
          v_alert_msg,
          'caregiver_alert',
          p_dose_id,
          'missed_dose_alert',
          false,
          now()
        );
        v_caretaker_notified := true;
      END IF;

      IF p_dose_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.careflow_medication_adherence WHERE id = p_dose_id
      ) THEN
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
          p_dose_id,
          'caregiver_escalation',
          'emergency_contact',
          v_em.id::TEXT,
          'in_app',
          jsonb_build_object(
            'title', 'CareFlow Alert',
            'body', v_alert_msg,
            'contact_name', v_em.name,
            'contact_phone', v_em.phone,
            'patient_id', v_patient_id,
            'scheduled_time', v_sched_dt
          ),
          CASE WHEN v_matched_user_id IS NOT NULL THEN 'delivered' ELSE 'pending_provider_config' END,
          CASE WHEN v_matched_user_id IS NOT NULL THEN now() ELSE NULL END
        ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
      END IF;
    END LOOP;

    -- 2. Check linked family caretaker accounts
    FOR v_family IN (
      SELECT fa.family_user_id, COALESCE(pr.full_name, 'Family Caretaker') AS family_name, pr.phone AS family_phone
      FROM public.careflow_family_access fa
      JOIN public.profiles pr ON pr.id = fa.family_user_id
      WHERE fa.patient_id = v_patient_id
        AND fa.active = true
        AND COALESCE(fa.can_view_notifications, true) = true
    ) LOOP
      v_caretaker_name := COALESCE(v_caretaker_name, NULLIF(trim(v_family.family_name), ''));
      v_caretaker_phone := COALESCE(v_caretaker_phone, NULLIF(trim(v_family.family_phone), ''));

      INSERT INTO public.careflow_notifications (
        user_id,
        title,
        body,
        message,
        type,
        dose_id,
        action_type,
        is_read,
        created_at
      ) VALUES (
        v_family.family_user_id,
        'CareFlow Alert',
        v_alert_msg,
        v_alert_msg,
        'caregiver_alert',
        p_dose_id,
        'missed_dose_alert',
        false,
        now()
      );

      IF p_dose_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.careflow_medication_adherence WHERE id = p_dose_id
      ) THEN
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
          p_dose_id,
          'caregiver_escalation',
          'family',
          v_family.family_user_id::TEXT,
          'in_app',
          jsonb_build_object(
            'title', 'CareFlow Alert',
            'body', v_alert_msg,
            'patient_id', v_patient_id,
            'scheduled_time', v_sched_dt
          ),
          'delivered',
          now()
        ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
      END IF;

      v_caretaker_notified := true;
    END LOOP;

    -- 3. Fallback contact display metadata only (do NOT fake caretaker_notified = true)
    IF v_caretaker_name IS NULL AND v_prescription_id IS NOT NULL THEN
      SELECT NULLIF(trim(emergency_contact_name), ''), NULLIF(trim(emergency_contact_phone), '')
      INTO v_caretaker_name, v_caretaker_phone
      FROM public.careflow_prescriptions
      WHERE id = v_prescription_id;
    END IF;

    UPDATE public.medication_dose_logs
    SET caretaker_notified = v_caretaker_notified,
        caretaker_name = v_caretaker_name,
        caretaker_phone = v_caretaker_phone,
        updated_at = now()
    WHERE id = v_dose_log_id;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'status', v_log_status,
    'dose_log_id', v_dose_log_id,
    'caretaker_notified', v_caretaker_notified,
    'caretaker_name', v_caretaker_name,
    'caretaker_phone', v_caretaker_phone,
    'alert_message', v_alert_msg
  );
END;
$$;

-- ============================================================================
-- 5. PRIVILEGES
-- ============================================================================
REVOKE EXECUTE ON FUNCTION public.careflow_supersede_pending_reminder_logs(UUID, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_supersede_pending_reminder_logs(UUID, TIMESTAMPTZ) TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_get_due_missed_dose_logs(INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_get_due_missed_dose_logs(INT) TO service_role;

REVOKE EXECUTE ON FUNCTION public.careflow_log_dose_and_alert_caretaker(UUID, UUID, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_log_dose_and_alert_caretaker(UUID, UUID, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
