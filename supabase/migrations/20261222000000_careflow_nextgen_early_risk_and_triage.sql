-- ============================================================================
-- CAREFLOW MIGRATION: Next-Gen Early Risk Alerts, Symptom Triage, Waitlist & Voice Prescriptions
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261222000000
-- ============================================================================

-- 1. EARLY RISK ALERTS TABLE (Biomarker Trend Comparison)
CREATE TABLE IF NOT EXISTS public.early_risk_alerts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  dependent_id UUID NULL,
  report_id UUID REFERENCES public.careflow_reports(id) ON DELETE SET NULL,
  risk_category TEXT NOT NULL DEFAULT 'General',
  risk_level TEXT NOT NULL DEFAULT 'moderate' CHECK (risk_level IN ('low', 'moderate', 'high')),
  marker_comparison JSONB NOT NULL DEFAULT '[]'::jsonb,
  plain_summary TEXT NOT NULL DEFAULT '',
  numbered_actions JSONB NOT NULL DEFAULT '[]'::jsonb,
  recommended_specialty TEXT DEFAULT 'General Physician',
  doctor_reviewed BOOLEAN NOT NULL DEFAULT false,
  reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_early_risk_alerts_patient_created
  ON public.early_risk_alerts (patient_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_early_risk_alerts_level
  ON public.early_risk_alerts (risk_level, doctor_reviewed);

ALTER TABLE public.early_risk_alerts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients and family can view early_risk_alerts" ON public.early_risk_alerts;
CREATE POLICY "Patients and family can view early_risk_alerts"
  ON public.early_risk_alerts
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = early_risk_alerts.patient_id
        AND fa.family_user_id = auth.uid()
        AND fa.active = true
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = early_risk_alerts.patient_id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Patients can insert own early_risk_alerts" ON public.early_risk_alerts;
CREATE POLICY "Patients can insert own early_risk_alerts"
  ON public.early_risk_alerts
  FOR INSERT
  TO authenticated
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Doctors can review early_risk_alerts" ON public.early_risk_alerts;
CREATE POLICY "Doctors can review early_risk_alerts"
  ON public.early_risk_alerts
  FOR UPDATE
  TO authenticated
  USING (
    public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 2. SYMPTOM TRIAGE LOGS TABLE (Pre-Visit Triage & Red Flag Detection)
CREATE TABLE IF NOT EXISTS public.symptom_triage_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  dependent_id UUID NULL,
  symptoms_input TEXT NOT NULL,
  body_area TEXT NOT NULL DEFAULT 'General',
  is_red_flag BOOLEAN NOT NULL DEFAULT false,
  recommended_specialty TEXT NOT NULL DEFAULT 'General Physician',
  triage_steps JSONB NOT NULL DEFAULT '[]'::jsonb,
  matched_clinic_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_symptom_triage_logs_patient_created
  ON public.symptom_triage_logs (patient_id, created_at DESC);

ALTER TABLE public.symptom_triage_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authorized users can view symptom_triage_logs" ON public.symptom_triage_logs;
CREATE POLICY "Authorized users can view symptom_triage_logs"
  ON public.symptom_triage_logs
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = symptom_triage_logs.patient_id
        AND fa.family_user_id = auth.uid()
        AND fa.active = true
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = symptom_triage_logs.patient_id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Patients can insert own symptom_triage_logs" ON public.symptom_triage_logs;
CREATE POLICY "Patients can insert own symptom_triage_logs"
  ON public.symptom_triage_logs
  FOR INSERT
  TO authenticated
  WITH CHECK (patient_id = auth.uid());

-- 3. APPOINTMENT WAITLIST TABLE & SMART ONE-TAP RESCHEDULE / REFILL RPC
CREATE TABLE IF NOT EXISTS public.appointment_waitlist (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  clinic_id UUID NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  doctor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  preferred_date DATE NOT NULL,
  preferred_time TIME NULL,
  reason TEXT NULL,
  status TEXT NOT NULL DEFAULT 'waiting' CHECK (status IN ('waiting', 'offered', 'booked', 'expired')),
  assigned_appointment_id UUID REFERENCES public.careflow_appointments(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_appointment_waitlist_lookup
  ON public.appointment_waitlist (clinic_id, doctor_id, preferred_date, status, created_at ASC);

ALTER TABLE public.appointment_waitlist ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authorized users can view appointment_waitlist" ON public.appointment_waitlist;
CREATE POLICY "Authorized users can view appointment_waitlist"
  ON public.appointment_waitlist
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Patients can join appointment_waitlist" ON public.appointment_waitlist;
CREATE POLICY "Patients can join appointment_waitlist"
  ON public.appointment_waitlist
  FOR INSERT
  TO authenticated
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Authorized users can update appointment_waitlist" ON public.appointment_waitlist;
CREATE POLICY "Authorized users can update appointment_waitlist"
  ON public.appointment_waitlist
  FOR UPDATE
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

CREATE OR REPLACE FUNCTION public.careflow_reschedule_and_fill_waitlist(
  p_appointment_id UUID,
  p_new_date DATE DEFAULT NULL,
  p_new_time TIME DEFAULT NULL,
  p_action TEXT DEFAULT 'reschedule'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_appt RECORD;
  v_waitlist RECORD;
  v_refilled_appt RECORD;
  v_fee NUMERIC := 0;
BEGIN
  SELECT * INTO v_appt
  FROM public.careflow_appointments
  WHERE id = p_appointment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Appointment not found.';
  END IF;

  IF auth.role() = 'authenticated' THEN
    IF auth.uid() NOT IN (v_appt.patient_id, v_appt.doctor_id, v_appt.clinic_id)
       AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Not authorized to reschedule this appointment.';
    END IF;
  END IF;

  -- Check if freeing/rescheduling opens up the original slot
  IF lower(COALESCE(p_action, 'reschedule')) = 'free_slot' OR p_new_date IS NULL THEN
    UPDATE public.careflow_appointments
    SET status = 'cancelled'
    WHERE id = p_appointment_id;
  ELSE
    UPDATE public.careflow_appointments
    SET appointment_date = p_new_date,
        appointment_time = COALESCE(p_new_time, v_appt.appointment_time),
        status = 'confirmed'
    WHERE id = p_appointment_id;
  END IF;

  -- Look for the earliest waiting patient matching doctor & date (or clinic & date)
  SELECT * INTO v_waitlist
  FROM public.appointment_waitlist
  WHERE clinic_id = v_appt.clinic_id
    AND doctor_id = v_appt.doctor_id
    AND preferred_date = v_appt.appointment_date
    AND status = 'waiting'
    AND patient_id != v_appt.patient_id
  ORDER BY created_at ASC
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF FOUND THEN
    v_fee := COALESCE(NULLIF(v_appt.approved_fee, 0), NULLIF(v_appt.consultation_fee, 0), NULLIF(v_appt.fee, 0), 0);

    INSERT INTO public.careflow_appointments (
      patient_id,
      doctor_id,
      clinic_id,
      appointment_date,
      appointment_time,
      reason,
      reason_for_visit,
      fee,
      consultation_fee,
      approved_fee,
      qr_token,
      status
    ) VALUES (
      v_waitlist.patient_id,
      v_waitlist.doctor_id,
      v_waitlist.clinic_id,
      v_appt.appointment_date,
      v_appt.appointment_time,
      COALESCE(v_waitlist.reason, 'Waitlist auto-assigned visit'),
      COALESCE(v_waitlist.reason, 'Waitlist auto-assigned visit'),
      v_fee,
      v_fee,
      v_fee,
      gen_random_uuid(),
      'confirmed'
    )
    RETURNING * INTO v_refilled_appt;

    UPDATE public.appointment_waitlist
    SET status = 'booked',
        assigned_appointment_id = v_refilled_appt.id
    WHERE id = v_waitlist.id;

    INSERT INTO public.careflow_notifications (
      user_id, title, body, type, is_read, reference_id, created_at
    ) VALUES (
      v_waitlist.patient_id,
      'Waitlist Slot Assigned',
      'An earlier clinic visit slot opened up on ' || to_char(v_appt.appointment_date, 'Mon DD, YYYY') || ' at ' || to_char(v_appt.appointment_time, 'HH12:MI AM') || ' and has been booked for you.',
      'appointment',
      false,
      v_refilled_appt.id,
      now()
    );

    RETURN jsonb_build_object(
      'success', true,
      'action', p_action,
      'waitlist_filled', true,
      'waitlist_id', v_waitlist.id,
      'assigned_appointment_id', v_refilled_appt.id
    );
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'action', p_action,
    'waitlist_filled', false
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_reschedule_and_fill_waitlist(UUID, DATE, TIME, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_reschedule_and_fill_waitlist(UUID, DATE, TIME, TEXT) TO authenticated, service_role;

-- 4. VOICE-DICTATED PRESCRIPTION COLUMNS ON careflow_prescriptions (AND prescriptions IF PRESENT)
ALTER TABLE IF EXISTS public.careflow_prescriptions
  ADD COLUMN IF NOT EXISTS dictated_notes TEXT,
  ADD COLUMN IF NOT EXISTS patient_numbered_care_steps JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS created_via_voice BOOLEAN NOT NULL DEFAULT false;

DO $$
BEGIN
  IF to_regclass('public.prescriptions') IS NOT NULL THEN
    ALTER TABLE public.prescriptions
      ADD COLUMN IF NOT EXISTS dictated_notes TEXT,
      ADD COLUMN IF NOT EXISTS patient_numbered_care_steps JSONB DEFAULT '[]'::jsonb,
      ADD COLUMN IF NOT EXISTS created_via_voice BOOLEAN NOT NULL DEFAULT false;
  END IF;
END $$;

DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.early_risk_alerts;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.appointment_waitlist;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;

NOTIFY pgrst, 'reload schema';
