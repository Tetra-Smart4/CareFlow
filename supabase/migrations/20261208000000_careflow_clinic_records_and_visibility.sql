-- ============================================================================
-- CAREFLOW MIGRATION: Clinic Patient Search, Permanent Records/Media RLS,
-- and Dose Generation Support for Clinics
-- Version: 20261208000000
-- Strictly additive & idempotent (zero destructive changes, zero data loss).
-- ============================================================================

-- 1. ADDITIVE COLUMN GUARDS FOR CLINIC-ENTERED VISITS, PRESCRIPTIONS & VITALS
ALTER TABLE IF EXISTS public.careflow_consultations
  ADD COLUMN IF NOT EXISTS clinic_id UUID REFERENCES public.clinics(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS consultation_date DATE DEFAULT CURRENT_DATE,
  ADD COLUMN IF NOT EXISTS chief_complaint TEXT,
  ADD COLUMN IF NOT EXISTS symptoms TEXT,
  ADD COLUMN IF NOT EXISTS examination_findings TEXT,
  ADD COLUMN IF NOT EXISTS diagnosis TEXT,
  ADD COLUMN IF NOT EXISTS icd_code TEXT,
  ADD COLUMN IF NOT EXISTS notes TEXT,
  ADD COLUMN IF NOT EXISTS follow_up_date DATE;

CREATE INDEX IF NOT EXISTS idx_careflow_consultations_clinic_created
  ON public.careflow_consultations (clinic_id, created_at DESC);

ALTER TABLE IF EXISTS public.careflow_prescriptions
  ADD COLUMN IF NOT EXISTS clinic_id UUID REFERENCES public.clinics(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS consultation_id UUID REFERENCES public.careflow_consultations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS appointment_id UUID REFERENCES public.careflow_appointments(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS medicine_name TEXT,
  ADD COLUMN IF NOT EXISTS dosage TEXT,
  ADD COLUMN IF NOT EXISTS frequency TEXT,
  ADD COLUMN IF NOT EXISTS duration TEXT,
  ADD COLUMN IF NOT EXISTS instructions TEXT,
  ADD COLUMN IF NOT EXISTS start_date DATE DEFAULT CURRENT_DATE,
  ADD COLUMN IF NOT EXISTS administration_times JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'active';

CREATE INDEX IF NOT EXISTS idx_careflow_prescriptions_clinic_created
  ON public.careflow_prescriptions (clinic_id, created_at DESC);

ALTER TABLE IF EXISTS public.careflow_consultation_vitals
  ADD COLUMN IF NOT EXISTS clinic_id UUID REFERENCES public.clinics(id) ON DELETE SET NULL;

-- 2. HELPER: VERIFY CALLER IS AN APPROVED CLINIC ACCOUNT
CREATE OR REPLACE FUNCTION public.careflow_is_approved_clinic(
  p_clinic_id UUID DEFAULT auth.uid()
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.clinics c
    JOIN public.profiles p ON p.id = c.id
    WHERE c.id = COALESCE(p_clinic_id, auth.uid())
      AND lower(COALESCE(c.status, '')) = 'approved'
      AND lower(COALESCE(p.role, '')) IN ('clinic', 'admin')
  );
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_is_approved_clinic(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_is_approved_clinic(UUID) TO authenticated, service_role;

-- 3. RLS ON CAREFLOW_REPORTS & CAREFLOW_REPORT_EXTRACTIONS FOR CLINICS
ALTER TABLE IF EXISTS public.careflow_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Clinics can manage reports for their clinic" ON public.careflow_reports;
CREATE POLICY "Clinics can manage reports for their clinic"
  ON public.careflow_reports
  FOR ALL
  TO authenticated
  USING (
    clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_reports.patient_id
        AND a.clinic_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_consultations c
      WHERE c.patient_id = careflow_reports.patient_id
        AND c.clinic_id = auth.uid()
    )
  )
  WITH CHECK (
    clinic_id = auth.uid()
    AND public.careflow_is_approved_clinic(auth.uid())
  );

ALTER TABLE IF EXISTS public.careflow_report_extractions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Clinics can read patient report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Clinics can read patient report extractions"
  ON public.careflow_report_extractions
  FOR SELECT
  TO authenticated
  USING (
    public.careflow_is_approved_clinic(auth.uid())
    AND (
      EXISTS (
        SELECT 1 FROM public.careflow_reports r
        WHERE (r.id = careflow_report_extractions.report_id
               OR r.storage_path = careflow_report_extractions.storage_path)
          AND r.clinic_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_appointments a
        WHERE a.patient_id = careflow_report_extractions.patient_id
          AND a.clinic_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_consultations c
        WHERE c.patient_id = careflow_report_extractions.patient_id
          AND c.clinic_id = auth.uid()
      )
    )
  );

DROP POLICY IF EXISTS "Clinics can insert patient report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Clinics can insert patient report extractions"
  ON public.careflow_report_extractions
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_is_approved_clinic(auth.uid())
  );

-- 4. STORAGE POLICIES FOR BUCKET 'careflow-reports' (PATIENT + APPROVED CLINIC + AUTHORIZED DOCTOR)
DROP POLICY IF EXISTS "Authorized doctors can read reports in storage" ON storage.objects;
DROP POLICY IF EXISTS "Authorized clinicians can read reports in storage" ON storage.objects;
CREATE POLICY "Authorized clinicians can read reports in storage"
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'careflow-reports'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND (
      public.careflow_has_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
      OR EXISTS (
        SELECT 1 FROM public.careflow_appointments a
        WHERE a.patient_id = ((storage.foldername(name))[1])::uuid
          AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_reports r
        WHERE r.patient_id = ((storage.foldername(name))[1])::uuid
          AND r.clinic_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_consultations c
        WHERE c.patient_id = ((storage.foldername(name))[1])::uuid
          AND c.clinic_id = auth.uid()
      )
    )
  );

DROP POLICY IF EXISTS "Authorized users can upload reports" ON storage.objects;
CREATE POLICY "Authorized users can upload reports"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'careflow-reports'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR (
        (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        AND (
          public.careflow_is_approved_clinic(auth.uid())
          OR public.careflow_has_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
          OR EXISTS (
            SELECT 1 FROM public.careflow_appointments a
            WHERE a.patient_id = ((storage.foldername(name))[1])::uuid
              AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
          )
        )
      )
    )
  );

-- 5. CONSULTATIONS, PRESCRIPTIONS, VITALS & SCHEDULED DOSES RLS FOR CLINICS
ALTER TABLE IF EXISTS public.careflow_consultations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Consultations readable by doctor, patient, clinic" ON public.careflow_consultations;
CREATE POLICY "Consultations readable by doctor, patient, clinic"
  ON public.careflow_consultations
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.id = careflow_consultations.appointment_id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
  );

DROP POLICY IF EXISTS "Clinics can insert consultations for clinic visits" ON public.careflow_consultations;
CREATE POLICY "Clinics can insert consultations for clinic visits"
  ON public.careflow_consultations
  FOR INSERT
  TO authenticated
  WITH CHECK (
    clinic_id = auth.uid()
    AND public.careflow_is_approved_clinic(auth.uid())
    AND (
      doctor_id IS NULL
      OR EXISTS (
        SELECT 1 FROM public.clinic_doctors cd
        WHERE cd.clinic_id = auth.uid()
          AND cd.doctor_id = careflow_consultations.doctor_id
          AND cd.active = true
      )
    )
  );

ALTER TABLE IF EXISTS public.careflow_prescriptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Prescriptions readable by doctor, patient" ON public.careflow_prescriptions;
DROP POLICY IF EXISTS "Prescriptions readable by doctor, patient, clinic" ON public.careflow_prescriptions;
CREATE POLICY "Prescriptions readable by doctor, patient, clinic"
  ON public.careflow_prescriptions
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.id = careflow_prescriptions.appointment_id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
  );

DROP POLICY IF EXISTS "Clinics can insert prescriptions for patients" ON public.careflow_prescriptions;
CREATE POLICY "Clinics can insert prescriptions for patients"
  ON public.careflow_prescriptions
  FOR INSERT
  TO authenticated
  WITH CHECK (
    clinic_id = auth.uid()
    AND public.careflow_is_approved_clinic(auth.uid())
    AND (
      doctor_id IS NULL
      OR EXISTS (
        SELECT 1 FROM public.clinic_doctors cd
        WHERE cd.clinic_id = auth.uid()
          AND cd.doctor_id = careflow_prescriptions.doctor_id
          AND cd.active = true
      )
    )
  );

ALTER TABLE IF EXISTS public.careflow_consultation_vitals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Clinics can manage consultation vitals" ON public.careflow_consultation_vitals;
CREATE POLICY "Clinics can manage consultation vitals"
  ON public.careflow_consultation_vitals
  FOR ALL
  TO authenticated
  USING (
    clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_consultations c
      WHERE c.id = careflow_consultation_vitals.consultation_id
        AND c.clinic_id = auth.uid()
    )
  )
  WITH CHECK (
    clinic_id = auth.uid()
    AND public.careflow_is_approved_clinic(auth.uid())
  );

ALTER TABLE IF EXISTS public.careflow_scheduled_doses ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Clinics can read patient scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Clinics can read patient scheduled doses"
  ON public.careflow_scheduled_doses
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.careflow_prescriptions pr
      WHERE pr.id = careflow_scheduled_doses.prescription_id
        AND pr.clinic_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "Clinics can insert patient scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Clinics can insert patient scheduled doses"
  ON public.careflow_scheduled_doses
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_is_approved_clinic(auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.careflow_prescriptions pr
      WHERE pr.id = careflow_scheduled_doses.prescription_id
        AND pr.clinic_id = auth.uid()
    )
  );

-- 6. ALLOW CLINICS & PATIENTS TO GENERATE SCHEDULED DOSES + MIRROR TO careflow_scheduled_doses
CREATE OR REPLACE FUNCTION public.careflow_generate_doses_for_prescription(p_prescription_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_presc RECORD;
  v_start DATE;
  v_end DATE;
  v_day DATE;
  v_time_text TEXT;
  v_time_elem JSONB;
  v_sched_dt TIMESTAMPTZ;
  v_count INT := 0;
  v_duration_days INT := 7;
BEGIN
  SELECT * INTO v_presc
  FROM public.careflow_prescriptions
  WHERE id = p_prescription_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Prescription not found');
  END IF;

  -- Caller check: Prescribing doctor, patient, owning clinic, or service role
  IF auth.uid() IS NOT NULL
     AND auth.uid() IS DISTINCT FROM v_presc.doctor_id
     AND auth.uid() IS DISTINCT FROM v_presc.patient_id
     AND auth.uid() IS DISTINCT FROM v_presc.clinic_id THEN
    RAISE EXCEPTION 'Unauthorized: Only prescribing doctor, clinic, or patient can generate dose schedules.';
  END IF;

  v_start := COALESCE(v_presc.start_date, CURRENT_DATE);

  IF v_presc.end_date IS NOT NULL THEN
    v_end := v_presc.end_date;
  ELSE
    BEGIN
      IF v_presc.duration IS NOT NULL AND v_presc.duration ~ '^[0-9]+' THEN
        v_duration_days := SUBSTRING(v_presc.duration FROM '^[0-9]+')::INT;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_duration_days := 7;
    END;
    IF v_duration_days < 1 THEN v_duration_days := 1; END IF;
    v_end := v_start + (v_duration_days - 1);
  END IF;

  IF v_end < v_start THEN
    v_end := v_start;
  END IF;

  IF (v_end - v_start) > 90 THEN
    v_end := v_start + 89;
  END IF;

  IF v_presc.administration_times IS NULL OR jsonb_array_length(v_presc.administration_times) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Exact administration times are required.');
  END IF;

  v_day := v_start;
  WHILE v_day <= v_end LOOP
    FOR v_time_elem IN SELECT * FROM jsonb_array_elements_text(v_presc.administration_times) LOOP
      v_time_text := trim(v_time_elem::TEXT);
      BEGIN
        v_sched_dt := (v_day || ' ' || v_time_text)::TIMESTAMPTZ;

        INSERT INTO public.careflow_medication_adherence (
          patient_id,
          prescription_id,
          medicine_name,
          dosage,
          instructions,
          status,
          scheduled_time,
          escalation_status,
          created_at
        ) VALUES (
          v_presc.patient_id,
          v_presc.id,
          COALESCE(v_presc.medicine_name, 'Prescribed Medicine'),
          v_presc.dosage,
          v_presc.instructions,
          'scheduled',
          v_sched_dt,
          'pending',
          now()
        )
        ON CONFLICT (prescription_id, scheduled_time) DO NOTHING;

        IF FOUND THEN
          v_count := v_count + 1;
        END IF;

        IF NOT EXISTS (
          SELECT 1 FROM public.careflow_scheduled_doses sd
          WHERE sd.prescription_id = v_presc.id
            AND sd.scheduled_time = v_sched_dt
        ) THEN
          INSERT INTO public.careflow_scheduled_doses (
            patient_id,
            prescription_id,
            medicine_name,
            dosage,
            instructions,
            scheduled_time,
            status,
            created_at
          ) VALUES (
            v_presc.patient_id,
            v_presc.id,
            COALESCE(v_presc.medicine_name, 'Prescribed Medicine'),
            v_presc.dosage,
            v_presc.instructions,
            v_sched_dt,
            'pending',
            now()
          );
        END IF;
      EXCEPTION WHEN OTHERS THEN
        NULL;
      END;
    END LOOP;
    v_day := v_day + 1;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'prescription_id', p_prescription_id,
    'doses_created', v_count,
    'start_date', v_start,
    'end_date', v_end
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_generate_doses_for_prescription(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_generate_doses_for_prescription(UUID) TO authenticated, service_role;

-- 7. SECURE RPC: CLINIC & DOCTOR SEARCH OF REGISTERED PATIENT ACCOUNTS
CREATE OR REPLACE FUNCTION public.careflow_search_registered_patients(
  p_query TEXT DEFAULT ''
)
RETURNS TABLE (
  id UUID,
  full_name TEXT,
  phone TEXT,
  email TEXT,
  gender TEXT,
  date_of_birth DATE,
  city TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clean TEXT := trim(COALESCE(p_query, ''));
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles caller
    WHERE caller.id = auth.uid()
      AND lower(COALESCE(caller.role, '')) IN ('clinic', 'admin', 'doctor', 'platform_admin')
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Only clinic staff, doctors, or admins can search patient accounts.';
  END IF;

  RETURN QUERY
  SELECT
    p.id,
    p.full_name,
    p.phone,
    p.email,
    p.gender,
    p.date_of_birth,
    p.city
  FROM public.profiles p
  WHERE lower(COALESCE(p.role, '')) = 'patient'
    AND (
      v_clean = ''
      OR COALESCE(p.full_name, '') ILIKE ('%' || v_clean || '%')
      OR COALESCE(p.phone, '') ILIKE ('%' || v_clean || '%')
      OR COALESCE(p.email, '') ILIKE ('%' || v_clean || '%')
      OR p.id::TEXT = v_clean
    )
  ORDER BY p.full_name ASC NULLS LAST
  LIMIT 30;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_search_registered_patients(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_search_registered_patients(TEXT) TO authenticated, service_role;
