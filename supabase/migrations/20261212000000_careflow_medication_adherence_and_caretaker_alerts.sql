-- ============================================================================
-- CAREFLOW MIGRATION: Smart Medication Dose Logs, Add-Only Safety &
-- Emergency Contact Missed-Dose Alerts
-- Version: 20261212000000
-- Strictly additive & idempotent.
-- ============================================================================

-- 1. ADDITIVE COLUMNS FOR ADD-ONLY SELF-ADDED MEDICINES & TIMING
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'careflow_prescriptions'
      AND column_name = 'doctor_id'
      AND is_nullable = 'NO'
  ) THEN
    ALTER TABLE public.careflow_prescriptions ALTER COLUMN doctor_id DROP NOT NULL;
  END IF;
END $$;

ALTER TABLE IF EXISTS public.careflow_prescriptions
  ADD COLUMN IF NOT EXISTS added_by_role TEXT DEFAULT 'doctor',
  ADD COLUMN IF NOT EXISTS emergency_contact_name TEXT,
  ADD COLUMN IF NOT EXISTS emergency_contact_phone TEXT,
  ADD COLUMN IF NOT EXISTS timing_label TEXT;

ALTER TABLE IF EXISTS public.emergency_contacts
  ADD COLUMN IF NOT EXISTS caretaker_email TEXT,
  ADD COLUMN IF NOT EXISTS caretaker_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS notify_on_missed_dose BOOLEAN DEFAULT true;

ALTER TABLE IF EXISTS public.careflow_notifications
  ADD COLUMN IF NOT EXISTS message TEXT,
  ADD COLUMN IF NOT EXISTS dose_id UUID,
  ADD COLUMN IF NOT EXISTS action_type TEXT;

-- 2. CREATE PERMANENT MEDICATION DOSE LOGS TABLE
CREATE TABLE IF NOT EXISTS public.medication_dose_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  prescription_id UUID REFERENCES public.careflow_prescriptions(id) ON DELETE CASCADE,
  adherence_id UUID REFERENCES public.careflow_medication_adherence(id) ON DELETE CASCADE,
  medicine_name TEXT NOT NULL,
  dosage TEXT,
  scheduled_time TIMESTAMPTZ,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'scheduled', 'taken', 'missed', 'not_taken')),
  taken_at TIMESTAMPTZ,
  reported_at TIMESTAMPTZ,
  notes TEXT,
  caretaker_notified BOOLEAN NOT NULL DEFAULT false,
  caretaker_name TEXT,
  caretaker_phone TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_medication_dose_logs_patient_time
  ON public.medication_dose_logs (patient_id, scheduled_time DESC, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS idx_uq_medication_dose_logs_adherence_id
  ON public.medication_dose_logs (adherence_id)
  WHERE adherence_id IS NOT NULL;

DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.medication_dose_logs;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;

-- 3. RLS POLICIES: ADD-ONLY SAFETY & NO DELETION
ALTER TABLE public.careflow_prescriptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can add own self-managed medicines" ON public.careflow_prescriptions;
CREATE POLICY "Patients can add own self-managed medicines"
  ON public.careflow_prescriptions
  FOR INSERT
  TO authenticated
  WITH CHECK (patient_id = auth.uid());

ALTER TABLE public.careflow_medication_adherence ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can insert own adherence" ON public.careflow_medication_adherence;
CREATE POLICY "Patients can insert own adherence"
  ON public.careflow_medication_adherence
  FOR INSERT
  TO authenticated
  WITH CHECK (patient_id = auth.uid());

ALTER TABLE public.medication_dose_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients view own medication_dose_logs" ON public.medication_dose_logs;
CREATE POLICY "Patients view own medication_dose_logs"
  ON public.medication_dose_logs
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_prescriptions p
      WHERE p.id = medication_dose_logs.prescription_id
        AND p.doctor_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = medication_dose_logs.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = medication_dose_logs.patient_id
        AND fa.family_user_id = auth.uid()
        AND fa.active = true
    )
    OR EXISTS (
      SELECT 1 FROM public.profiles pr
      WHERE pr.id = auth.uid() AND pr.role = 'platform_admin'
    )
  );

DROP POLICY IF EXISTS "Patients insert own medication_dose_logs" ON public.medication_dose_logs;
CREATE POLICY "Patients insert own medication_dose_logs"
  ON public.medication_dose_logs
  FOR INSERT
  TO authenticated
  WITH CHECK (
    patient_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = medication_dose_logs.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS "Patients update own pending medication_dose_logs" ON public.medication_dose_logs;
CREATE POLICY "Patients update own pending medication_dose_logs"
  ON public.medication_dose_logs
  FOR UPDATE
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

-- Enforce Add-Only / No Delete via privileges + BEFORE DELETE trigger
REVOKE DELETE ON public.careflow_prescriptions FROM anon, authenticated;
REVOKE DELETE ON public.medication_dose_logs FROM anon, authenticated;
REVOKE DELETE ON public.careflow_medication_adherence FROM anon, authenticated;

DROP TRIGGER IF EXISTS trg_prevent_prescription_delete ON public.careflow_prescriptions;
CREATE TRIGGER trg_prevent_prescription_delete
  BEFORE DELETE ON public.careflow_prescriptions
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_prevent_clinical_record_deletion();

DROP TRIGGER IF EXISTS trg_prevent_adherence_delete ON public.careflow_medication_adherence;
CREATE TRIGGER trg_prevent_adherence_delete
  BEFORE DELETE ON public.careflow_medication_adherence
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_prevent_clinical_record_deletion();

DROP TRIGGER IF EXISTS trg_prevent_medication_dose_logs_delete ON public.medication_dose_logs;
CREATE TRIGGER trg_prevent_medication_dose_logs_delete
  BEFORE DELETE ON public.medication_dose_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_prevent_clinical_record_deletion();

-- 4. RPC: LOG DOSE PERMANENTLY & ALERT CARETAKER / EMERGENCY CONTACT ON MISSED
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
  v_time_label TEXT;
  v_alert_msg TEXT;
  v_caretaker_name TEXT;
  v_caretaker_phone TEXT;
  v_caretaker_notified BOOLEAN := false;
  v_em RECORD;
  v_family RECORD;
  v_matched_user_id UUID;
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

  -- Persist permanently in medication_dose_logs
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

    v_time_label := to_char(v_sched_dt, 'HH12:MI AM');
    v_alert_msg := 'Missed Medicine Alert: ' || v_patient_name ||
      ' has not taken ' || v_med_name ||
      CASE WHEN v_dosage IS NOT NULL AND trim(v_dosage) != '' THEN ' (' || trim(v_dosage) || ')' ELSE '' END ||
      ' scheduled for ' || v_time_label || '. Please check in with them.';

    -- 1. Check emergency_contacts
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
      IF v_matched_user_id IS NULL AND (NULLIF(trim(v_em.phone), '') IS NOT NULL OR NULLIF(trim(v_em.caretaker_email), '') IS NOT NULL) THEN
        SELECT pr.id INTO v_matched_user_id
        FROM public.profiles pr
        WHERE (NULLIF(trim(v_em.caretaker_email), '') IS NOT NULL AND lower(pr.email) = lower(trim(v_em.caretaker_email)))
           OR (NULLIF(trim(v_em.phone), '') IS NOT NULL AND pr.phone = trim(v_em.phone))
        LIMIT 1;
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
          'Missed Medicine Alert',
          v_alert_msg,
          v_alert_msg,
          'caregiver_alert',
          p_dose_id,
          'missed_dose_alert',
          false,
          now()
        );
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
            'title', 'Missed Medicine Alert',
            'body', v_alert_msg,
            'contact_name', v_em.name,
            'contact_phone', v_em.phone,
            'patient_id', v_patient_id,
            'patient_name', v_patient_name,
            'medicine_name', v_med_name,
            'dosage', v_dosage,
            'scheduled_time', v_sched_dt
          ),
          'delivered',
          now()
        ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
      END IF;

      v_caretaker_notified := true;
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
        'Missed Medicine Alert',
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
            'title', 'Missed Medicine Alert',
            'body', v_alert_msg,
            'patient_id', v_patient_id,
            'patient_name', v_patient_name,
            'medicine_name', v_med_name,
            'dosage', v_dosage,
            'scheduled_time', v_sched_dt
          ),
          'delivered',
          now()
        ) ON CONFLICT (dose_id, event_type, recipient_type, recipient_id, delivery_channel) DO NOTHING;
      END IF;

      v_caretaker_notified := true;
    END LOOP;

    -- 3. Fallback: check prescription emergency contact metadata
    IF v_caretaker_name IS NULL AND v_prescription_id IS NOT NULL THEN
      SELECT NULLIF(trim(emergency_contact_name), ''), NULLIF(trim(emergency_contact_phone), '')
      INTO v_caretaker_name, v_caretaker_phone
      FROM public.careflow_prescriptions
      WHERE id = v_prescription_id;
      IF v_caretaker_name IS NOT NULL OR v_caretaker_phone IS NOT NULL THEN
        v_caretaker_notified := true;
      END IF;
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

REVOKE EXECUTE ON FUNCTION public.careflow_log_dose_and_alert_caretaker(UUID, UUID, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_log_dose_and_alert_caretaker(UUID, UUID, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT) TO authenticated, service_role;
