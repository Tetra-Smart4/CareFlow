-- ============================================================================
-- CAREFLOW MIGRATION: Security Hardening, Baseline AI/Clinical DDL & V2 RPCs
-- Version: 20261205000000
-- Strictly idempotent (CREATE TABLE IF NOT EXISTS, DROP POLICY IF EXISTS,
-- CREATE OR REPLACE FUNCTION, DROP TRIGGER IF EXISTS).
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. ENABLE RLS & STRICT POLICIES ON public.careflow_audit_logs
-- ============================================================================
ALTER TABLE IF EXISTS public.careflow_audit_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Platform admins can read audit logs" ON public.careflow_audit_logs;
CREATE POLICY "Platform admins can read audit logs"
  ON public.careflow_audit_logs
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role = 'platform_admin'
    )
  );

DROP POLICY IF EXISTS "Authenticated actors can insert own audit logs" ON public.careflow_audit_logs;
CREATE POLICY "Authenticated actors can insert own audit logs"
  ON public.careflow_audit_logs
  FOR INSERT
  TO authenticated
  WITH CHECK (actor_id = auth.uid());

-- Append-only enforcement: forbid UPDATE / DELETE for non-service roles
REVOKE UPDATE, DELETE ON public.careflow_audit_logs FROM PUBLIC, authenticated, anon;

-- ============================================================================
-- 2. MISSING RLS POLICIES ON public.careflow_followups
-- ============================================================================
ALTER TABLE IF EXISTS public.careflow_followups
  ADD COLUMN IF NOT EXISTS clinic_id UUID REFERENCES public.clinics(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS consultation_id UUID,
  ADD COLUMN IF NOT EXISTS follow_up_date DATE,
  ADD COLUMN IF NOT EXISTS followup_date DATE,
  ADD COLUMN IF NOT EXISTS reason TEXT,
  ADD COLUMN IF NOT EXISTS notes TEXT,
  ADD COLUMN IF NOT EXISTS priority TEXT DEFAULT 'Normal',
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'scheduled',
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

ALTER TABLE IF EXISTS public.careflow_followups ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can read own followups" ON public.careflow_followups;
CREATE POLICY "Patients can read own followups"
  ON public.careflow_followups
  FOR SELECT
  TO authenticated
  USING (patient_id = auth.uid());

DROP POLICY IF EXISTS "Doctors and clinics can read patient followups" ON public.careflow_followups;
CREATE POLICY "Doctors and clinics can read patient followups"
  ON public.careflow_followups
  FOR SELECT
  TO authenticated
  USING (
    doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_followups.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role = 'platform_admin'
    )
  );

DROP POLICY IF EXISTS "Doctors and clinics can insert followups" ON public.careflow_followups;
CREATE POLICY "Doctors and clinics can insert followups"
  ON public.careflow_followups
  FOR INSERT
  TO authenticated
  WITH CHECK (
    doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.clinic_doctors cd
      WHERE cd.doctor_id = auth.uid()
        AND cd.active = true
        AND (careflow_followups.clinic_id IS NULL OR cd.clinic_id = careflow_followups.clinic_id)
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_followups.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS "Doctors and clinics can update followups" ON public.careflow_followups;
CREATE POLICY "Doctors and clinics can update followups"
  ON public.careflow_followups
  FOR UPDATE
  TO authenticated
  USING (
    doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_followups.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
  )
  WITH CHECK (
    doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_followups.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
  );

-- ============================================================================
-- 3. FIX careflow_ai_memory RLS POLICY GRANT COLUMNS (is_revoked & expires_at)
-- ============================================================================
DROP POLICY IF EXISTS "Granted doctors can read patient AI memory" ON public.careflow_ai_memory;
CREATE POLICY "Granted doctors can read patient AI memory"
  ON public.careflow_ai_memory
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.careflow_doctor_access_grants g
      WHERE g.patient_id = careflow_ai_memory.patient_id
        AND g.doctor_id = auth.uid()
        AND COALESCE(g.is_revoked, false) = false
        AND (g.expires_at IS NULL OR g.expires_at > now())
    )
  );

-- ============================================================================
-- 4. BEFORE INSERT SECURITY TRIGGERS (clinics & careflow_doctor_clinic_fees)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.careflow_secure_clinic_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_platform_admin BOOLEAN := false;
BEGIN
  IF auth.role() = 'service_role' THEN
    RETURN NEW;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = auth.uid() AND p.role = 'platform_admin'
  ) INTO v_is_platform_admin;

  IF NOT v_is_platform_admin THEN
    NEW.status := 'pending';
    NEW.approved_at := NULL;
    NEW.rejection_reason := NULL;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_clinic_insert ON public.clinics;
CREATE TRIGGER tr_secure_clinic_insert
  BEFORE INSERT ON public.clinics
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_secure_clinic_insert();

CREATE OR REPLACE FUNCTION public.careflow_secure_fee_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_clinic_or_admin BOOLEAN := false;
BEGIN
  IF auth.role() = 'service_role' THEN
    RETURN NEW;
  END IF;

  IF auth.uid() = NEW.clinic_id THEN
    v_is_clinic_or_admin := true;
  ELSIF EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = auth.uid() AND p.role IN ('platform_admin', 'admin')
  ) THEN
    v_is_clinic_or_admin := true;
  END IF;

  IF NOT v_is_clinic_or_admin THEN
    IF NEW.approved_fee IS NOT NULL
       OR NEW.reviewed_by IS NOT NULL
       OR NEW.reviewed_at IS NOT NULL
       OR COALESCE(NEW.proposal_status, 'none') IN ('approved', 'rejected') THEN
      RAISE EXCEPTION 'Unauthorized: Only clinic administrators or platform admins can set approved fees.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_fee_insert ON public.careflow_doctor_clinic_fees;
CREATE TRIGGER tr_secure_fee_insert
  BEFORE INSERT ON public.careflow_doctor_clinic_fees
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_secure_fee_insert();

-- ============================================================================
-- 5. CLINIC SUSPENSION & REACTIVATION RPCs (platform_admin only)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.careflow_admin_suspend_clinic(
  p_clinic_id UUID,
  p_reason TEXT DEFAULT 'Suspended by platform administrator.'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_is_admin BOOLEAN := false;
BEGIN
  IF auth.role() = 'service_role' THEN
    v_is_admin := true;
  ELSIF auth.role() = 'authenticated' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = v_caller AND p.role = 'platform_admin'
    ) INTO v_is_admin;
  END IF;

  IF NOT v_is_admin THEN
    RAISE EXCEPTION 'Unauthorized: Only platform administrators can suspend clinics.';
  END IF;

  UPDATE public.clinics
  SET status = 'suspended',
      rejection_reason = COALESCE(NULLIF(trim(p_reason), ''), 'Suspended by platform administrator.')
  WHERE id = p_clinic_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Clinic not found: %', p_clinic_id;
  END IF;

  INSERT INTO public.careflow_audit_logs (
    actor_id,
    action,
    resource_type,
    resource_id,
    metadata
  ) VALUES (
    v_caller,
    'CLINIC_SUSPENDED',
    'clinics',
    p_clinic_id::TEXT,
    jsonb_build_object('reason', p_reason)
  );

  RETURN jsonb_build_object(
    'success', true,
    'clinic_id', p_clinic_id,
    'status', 'suspended',
    'reason', p_reason
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_admin_suspend_clinic(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_admin_suspend_clinic(UUID, TEXT) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.careflow_admin_reactivate_clinic(
  p_clinic_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_is_admin BOOLEAN := false;
BEGIN
  IF auth.role() = 'service_role' THEN
    v_is_admin := true;
  ELSIF auth.role() = 'authenticated' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = v_caller AND p.role = 'platform_admin'
    ) INTO v_is_admin;
  END IF;

  IF NOT v_is_admin THEN
    RAISE EXCEPTION 'Unauthorized: Only platform administrators can reactivate clinics.';
  END IF;

  UPDATE public.clinics
  SET status = 'approved',
      rejection_reason = NULL,
      approved_at = COALESCE(approved_at, now())
  WHERE id = p_clinic_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Clinic not found: %', p_clinic_id;
  END IF;

  INSERT INTO public.careflow_audit_logs (
    actor_id,
    action,
    resource_type,
    resource_id,
    metadata
  ) VALUES (
    v_caller,
    'CLINIC_REACTIVATED',
    'clinics',
    p_clinic_id::TEXT,
    jsonb_build_object('status', 'approved')
  );

  RETURN jsonb_build_object(
    'success', true,
    'clinic_id', p_clinic_id,
    'status', 'approved'
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_admin_reactivate_clinic(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_admin_reactivate_clinic(UUID) TO authenticated, service_role;

-- ============================================================================
-- 6. EXTEND NON-DELETION TRIGGER TO PRESCRIPTIONS & MEDICATION ADHERENCE
-- ============================================================================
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

-- ============================================================================
-- 7. BASELINE IDEMPOTENT DDL + RLS FOR AI & CLINICAL TABLES
-- ============================================================================
ALTER TABLE IF EXISTS public.emergency_contacts
  ADD COLUMN IF NOT EXISTS notify_on_missed_dose BOOLEAN DEFAULT true;

-- 7a. careflow_consultation_vitals (baseline ensure)
CREATE TABLE IF NOT EXISTS public.careflow_consultation_vitals (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  consultation_id UUID REFERENCES public.careflow_consultations(id) ON DELETE CASCADE,
  patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  doctor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  blood_pressure TEXT,
  heart_rate TEXT,
  temperature TEXT,
  weight TEXT,
  blood_glucose TEXT,
  oxygen_saturation TEXT,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.careflow_consultation_vitals
  ADD COLUMN IF NOT EXISTS consultation_id UUID REFERENCES public.careflow_consultations(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS doctor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS blood_pressure TEXT,
  ADD COLUMN IF NOT EXISTS heart_rate TEXT,
  ADD COLUMN IF NOT EXISTS temperature TEXT,
  ADD COLUMN IF NOT EXISTS weight TEXT,
  ADD COLUMN IF NOT EXISTS blood_glucose TEXT,
  ADD COLUMN IF NOT EXISTS oxygen_saturation TEXT,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

ALTER TABLE public.careflow_consultation_vitals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can read own consultation vitals" ON public.careflow_consultation_vitals;
CREATE POLICY "Patients can read own consultation vitals"
  ON public.careflow_consultation_vitals
  FOR SELECT
  TO authenticated
  USING (patient_id = auth.uid());

DROP POLICY IF EXISTS "Doctors can manage consultation vitals" ON public.careflow_consultation_vitals;
CREATE POLICY "Doctors can manage consultation vitals"
  ON public.careflow_consultation_vitals
  FOR ALL
  TO authenticated
  USING (
    doctor_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
  )
  WITH CHECK (doctor_id = auth.uid());

-- 7b. careflow_ai_daily_logs
CREATE TABLE IF NOT EXISTS public.careflow_ai_daily_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  log_date DATE NOT NULL DEFAULT CURRENT_DATE,
  raw_message TEXT NOT NULL,
  ai_reply TEXT,
  structured_tags JSONB DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.careflow_ai_daily_logs
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS log_date DATE DEFAULT CURRENT_DATE,
  ADD COLUMN IF NOT EXISTS raw_message TEXT,
  ADD COLUMN IF NOT EXISTS ai_reply TEXT,
  ADD COLUMN IF NOT EXISTS structured_tags JSONB DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_ai_daily_logs_patient_date
  ON public.careflow_ai_daily_logs (patient_id, log_date, created_at DESC);

ALTER TABLE public.careflow_ai_daily_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients manage own AI daily logs" ON public.careflow_ai_daily_logs;
CREATE POLICY "Patients manage own AI daily logs"
  ON public.careflow_ai_daily_logs
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Granted doctors can read patient AI daily logs" ON public.careflow_ai_daily_logs;
CREATE POLICY "Granted doctors can read patient AI daily logs"
  ON public.careflow_ai_daily_logs
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_doctor_access_grants g
      WHERE g.patient_id = careflow_ai_daily_logs.patient_id
        AND g.doctor_id = auth.uid()
        AND COALESCE(g.is_revoked, false) = false
        AND (g.expires_at IS NULL OR g.expires_at > now())
    )
  );

-- 7c. careflow_report_extractions
CREATE TABLE IF NOT EXISTS public.careflow_report_extractions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  report_id UUID,
  file_name TEXT NOT NULL,
  storage_path TEXT,
  mime_type TEXT,
  report_date DATE NOT NULL DEFAULT CURRENT_DATE,
  report_type TEXT,
  plain_summary TEXT,
  extracted_metrics JSONB DEFAULT '[]'::jsonb,
  flagged_findings JSONB DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.careflow_report_extractions
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS report_id UUID,
  ADD COLUMN IF NOT EXISTS file_name TEXT,
  ADD COLUMN IF NOT EXISTS storage_path TEXT,
  ADD COLUMN IF NOT EXISTS mime_type TEXT,
  ADD COLUMN IF NOT EXISTS report_date DATE DEFAULT CURRENT_DATE,
  ADD COLUMN IF NOT EXISTS report_type TEXT,
  ADD COLUMN IF NOT EXISTS plain_summary TEXT,
  ADD COLUMN IF NOT EXISTS extracted_metrics JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS flagged_findings JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_report_extractions_patient_date
  ON public.careflow_report_extractions (patient_id, report_date DESC);

ALTER TABLE public.careflow_report_extractions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients manage own report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Patients manage own report extractions"
  ON public.careflow_report_extractions
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Granted doctors can read patient report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Granted doctors can read patient report extractions"
  ON public.careflow_report_extractions
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_doctor_access_grants g
      WHERE g.patient_id = careflow_report_extractions.patient_id
        AND g.doctor_id = auth.uid()
        AND COALESCE(g.is_revoked, false) = false
        AND (g.expires_at IS NULL OR g.expires_at > now())
    )
  );

-- 7d. careflow_scheduled_doses
CREATE TABLE IF NOT EXISTS public.careflow_scheduled_doses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  prescription_id UUID REFERENCES public.careflow_prescriptions(id) ON DELETE CASCADE,
  medicine_name TEXT NOT NULL,
  dosage TEXT,
  instructions TEXT,
  scheduled_time TIMESTAMPTZ NOT NULL DEFAULT now(),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'scheduled', 'taken', 'skipped', 'missed', 'not_taken')),
  taken_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.careflow_scheduled_doses
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS prescription_id UUID REFERENCES public.careflow_prescriptions(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS medicine_name TEXT,
  ADD COLUMN IF NOT EXISTS dosage TEXT,
  ADD COLUMN IF NOT EXISTS instructions TEXT,
  ADD COLUMN IF NOT EXISTS scheduled_time TIMESTAMPTZ DEFAULT now(),
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS taken_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_scheduled_doses_patient_time
  ON public.careflow_scheduled_doses (patient_id, scheduled_time ASC);

ALTER TABLE public.careflow_scheduled_doses ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients manage own scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Patients manage own scheduled doses"
  ON public.careflow_scheduled_doses
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Doctors can read patient scheduled doses" ON public.careflow_scheduled_doses;
DROP POLICY IF EXISTS "Doctors can read and insert patient scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Doctors can read patient scheduled doses"
  ON public.careflow_scheduled_doses
  FOR SELECT
  TO authenticated
  USING (
    public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_prescriptions pr
      WHERE pr.id = careflow_scheduled_doses.prescription_id
        AND pr.doctor_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_scheduled_doses.patient_id
        AND a.doctor_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "Doctors can insert patient scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Doctors can insert patient scheduled doses"
  ON public.careflow_scheduled_doses
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_prescriptions pr
      WHERE pr.id = careflow_scheduled_doses.prescription_id
        AND pr.doctor_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_scheduled_doses.patient_id
        AND a.doctor_id = auth.uid()
    )
  );

-- 7e. careflow_patient_conditions
CREATE TABLE IF NOT EXISTS public.careflow_patient_conditions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  condition_name TEXT NOT NULL,
  severity TEXT,
  diagnosed_date DATE,
  notes TEXT,
  is_active BOOLEAN DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.careflow_patient_conditions
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS condition_name TEXT,
  ADD COLUMN IF NOT EXISTS severity TEXT,
  ADD COLUMN IF NOT EXISTS diagnosed_date DATE,
  ADD COLUMN IF NOT EXISTS notes TEXT,
  ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT true,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

ALTER TABLE public.careflow_patient_conditions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients manage own conditions" ON public.careflow_patient_conditions;
CREATE POLICY "Patients manage own conditions"
  ON public.careflow_patient_conditions
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Granted doctors can read patient conditions" ON public.careflow_patient_conditions;
CREATE POLICY "Granted doctors can read patient conditions"
  ON public.careflow_patient_conditions
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_doctor_access_grants g
      WHERE g.patient_id = careflow_patient_conditions.patient_id
        AND g.doctor_id = auth.uid()
        AND COALESCE(g.is_revoked, false) = false
        AND (g.expires_at IS NULL OR g.expires_at > now())
    )
  );

-- 7f. careflow_patient_allergies
CREATE TABLE IF NOT EXISTS public.careflow_patient_allergies (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  allergen TEXT NOT NULL,
  reaction TEXT,
  severity TEXT,
  notes TEXT,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.careflow_patient_allergies
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS allergen TEXT,
  ADD COLUMN IF NOT EXISTS reaction TEXT,
  ADD COLUMN IF NOT EXISTS severity TEXT,
  ADD COLUMN IF NOT EXISTS notes TEXT,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

ALTER TABLE public.careflow_patient_allergies ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients manage own allergies" ON public.careflow_patient_allergies;
CREATE POLICY "Patients manage own allergies"
  ON public.careflow_patient_allergies
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Granted doctors can read patient allergies" ON public.careflow_patient_allergies;
CREATE POLICY "Granted doctors can read patient allergies"
  ON public.careflow_patient_allergies
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_doctor_access_grants g
      WHERE g.patient_id = careflow_patient_allergies.patient_id
        AND g.doctor_id = auth.uid()
        AND COALESCE(g.is_revoked, false) = false
        AND (g.expires_at IS NULL OR g.expires_at > now())
    )
  );

-- ============================================================================
-- 8. RPC: careflow_get_patient_history_range(patient_id, start_date, end_date)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.careflow_get_patient_history_range(
  p_patient_id UUID,
  p_start_date DATE,
  p_end_date DATE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_authorized BOOLEAN := false;
  v_consultations JSONB := '[]'::jsonb;
  v_prescriptions JSONB := '[]'::jsonb;
  v_vitals JSONB := '[]'::jsonb;
  v_adherence_records JSONB := '[]'::jsonb;
  v_adherence_summary JSONB := '{}'::jsonb;
  v_daily_logs JSONB := '[]'::jsonb;
  v_report_extractions JSONB := '[]'::jsonb;
BEGIN
  IF auth.role() = 'service_role' THEN
    v_authorized := true;
  ELSIF auth.role() = 'authenticated' THEN
    IF v_caller = p_patient_id THEN
      v_authorized := true;
    ELSIF public.careflow_has_active_access(p_patient_id, v_caller) THEN
      v_authorized := true;
    ELSIF EXISTS (
      SELECT 1 FROM public.careflow_doctor_access_grants g
      WHERE g.patient_id = p_patient_id
        AND g.doctor_id = v_caller
        AND COALESCE(g.is_revoked, false) = false
        AND (g.expires_at IS NULL OR g.expires_at > now())
    ) THEN
      v_authorized := true;
    END IF;
  END IF;

  IF NOT v_authorized THEN
    RAISE EXCEPTION 'Unauthorized: Ownership or active patient consent grant required.';
  END IF;

  SELECT COALESCE(jsonb_agg(to_jsonb(c) ORDER BY c.created_at ASC), '[]'::jsonb)
  INTO v_consultations
  FROM public.careflow_consultations c
  WHERE c.patient_id = p_patient_id
    AND c.created_at::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(pr) ORDER BY pr.created_at ASC), '[]'::jsonb)
  INTO v_prescriptions
  FROM public.careflow_prescriptions pr
  WHERE pr.patient_id = p_patient_id
    AND (
      pr.created_at::date BETWEEN p_start_date AND p_end_date
      OR (pr.start_date IS NOT NULL AND pr.start_date BETWEEN p_start_date AND p_end_date)
    );

  SELECT COALESCE(jsonb_agg(to_jsonb(v) ORDER BY v.created_at ASC), '[]'::jsonb)
  INTO v_vitals
  FROM public.careflow_consultation_vitals v
  WHERE v.patient_id = p_patient_id
    AND v.created_at::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(a) ORDER BY COALESCE(a.scheduled_time, a.created_at) ASC), '[]'::jsonb)
  INTO v_adherence_records
  FROM public.careflow_medication_adherence a
  WHERE a.patient_id = p_patient_id
    AND COALESCE(a.scheduled_time, a.created_at)::date BETWEEN p_start_date AND p_end_date;

  SELECT jsonb_build_object(
    'total', COUNT(*),
    'taken', COUNT(*) FILTER (WHERE lower(a.status) = 'taken'),
    'missed', COUNT(*) FILTER (WHERE lower(a.status) IN ('missed', 'not_taken', 'skipped')),
    'unconfirmed', COUNT(*) FILTER (WHERE lower(a.status) = 'unconfirmed'),
    'scheduled', COUNT(*) FILTER (WHERE lower(a.status) = 'scheduled'),
    'records', v_adherence_records
  )
  INTO v_adherence_summary
  FROM public.careflow_medication_adherence a
  WHERE a.patient_id = p_patient_id
    AND COALESCE(a.scheduled_time, a.created_at)::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(l) ORDER BY l.log_date ASC, l.created_at ASC), '[]'::jsonb)
  INTO v_daily_logs
  FROM public.careflow_ai_daily_logs l
  WHERE l.patient_id = p_patient_id
    AND l.log_date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.report_date ASC, r.created_at ASC), '[]'::jsonb)
  INTO v_report_extractions
  FROM public.careflow_report_extractions r
  WHERE r.patient_id = p_patient_id
    AND r.report_date BETWEEN p_start_date AND p_end_date;

  RETURN jsonb_build_object(
    'patient_id', p_patient_id,
    'start_date', p_start_date,
    'end_date', p_end_date,
    'consultations', v_consultations,
    'prescriptions', v_prescriptions,
    'vitals', v_vitals,
    'adherence_summary', v_adherence_summary,
    'daily_logs', v_daily_logs,
    'report_extractions', v_report_extractions
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_get_patient_history_range(UUID, DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_get_patient_history_range(UUID, DATE, DATE) TO authenticated, service_role;
