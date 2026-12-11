-- ============================================================================
-- CAREFLOW MIGRATION: Doctor History, Report Ownership RLS, Medications Sync & Contact Fields
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261223000000
-- ============================================================================

-- 1. REPORT OWNERSHIP & STRUCTURED STORAGE ON public.careflow_reports
ALTER TABLE IF EXISTS public.careflow_reports
  ADD COLUMN IF NOT EXISTS uploaded_by_role TEXT NOT NULL DEFAULT 'patient',
  ADD COLUMN IF NOT EXISTS uploaded_by_doctor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS doctor_name TEXT,
  ADD COLUMN IF NOT EXISTS condition_tag TEXT,
  ADD COLUMN IF NOT EXISTS structured_data JSONB NOT NULL DEFAULT '{}'::jsonb;

-- Normalize existing doctor-uploaded reports
UPDATE public.careflow_reports
SET uploaded_by_role = 'doctor',
    uploaded_by_doctor_id = COALESCE(uploaded_by_doctor_id, doctor_id)
WHERE doctor_id IS NOT NULL
  AND (uploaded_by_role IS NULL OR uploaded_by_role = 'patient');

CREATE INDEX IF NOT EXISTS idx_careflow_reports_patient_role_date
  ON public.careflow_reports (patient_id, uploaded_by_role, report_date DESC);

-- 2. STRICT REPORT RLS POLICIES (Patients cannot delete doctor uploads; Doctors can upload anytime & delete own uploads)
DO $$
BEGIN
  IF to_regclass('public.careflow_reports') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.careflow_reports TO authenticated, service_role;
    ALTER TABLE public.careflow_reports ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Patients can view their own reports" ON public.careflow_reports;
    DROP POLICY IF EXISTS "Patients can view own and family reports" ON public.careflow_reports;
    CREATE POLICY "Patients can view own and family reports"
      ON public.careflow_reports FOR SELECT
      TO authenticated
      USING (
        patient_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.careflow_family_access fa
          WHERE fa.patient_id = careflow_reports.patient_id
            AND fa.family_user_id = auth.uid()
            AND COALESCE(fa.active, true) = true
        )
      );

    DROP POLICY IF EXISTS "Patients can insert own reports" ON public.careflow_reports;
    CREATE POLICY "Patients can insert own reports"
      ON public.careflow_reports FOR INSERT
      TO authenticated
      WITH CHECK (
        patient_id = auth.uid()
        AND COALESCE(uploaded_by_role, 'patient') = 'patient'
        AND uploaded_by_doctor_id IS NULL
      );

    DROP POLICY IF EXISTS "Patients can update own patient-uploaded reports" ON public.careflow_reports;
    CREATE POLICY "Patients can update own patient-uploaded reports"
      ON public.careflow_reports FOR UPDATE
      TO authenticated
      USING (
        patient_id = auth.uid()
        AND COALESCE(uploaded_by_role, 'patient') = 'patient'
        AND uploaded_by_doctor_id IS NULL
      )
      WITH CHECK (
        patient_id = auth.uid()
        AND COALESCE(uploaded_by_role, 'patient') = 'patient'
        AND uploaded_by_doctor_id IS NULL
      );

    DROP POLICY IF EXISTS "Patients can delete own patient-uploaded reports" ON public.careflow_reports;
    CREATE POLICY "Patients can delete own patient-uploaded reports"
      ON public.careflow_reports FOR DELETE
      TO authenticated
      USING (
        patient_id = auth.uid()
        AND COALESCE(uploaded_by_role, 'patient') = 'patient'
        AND uploaded_by_doctor_id IS NULL
      );

    DROP POLICY IF EXISTS "Doctors can view reports for authorized patients" ON public.careflow_reports;
    CREATE POLICY "Doctors can view reports for authorized patients"
      ON public.careflow_reports FOR SELECT
      TO authenticated
      USING (
        doctor_id = auth.uid()
        OR uploaded_by_doctor_id = auth.uid()
        OR public.careflow_has_active_access(patient_id, auth.uid())
        OR EXISTS (
          SELECT 1 FROM public.careflow_appointments a
          WHERE a.patient_id = careflow_reports.patient_id
            AND a.doctor_id = auth.uid()
        )
        OR EXISTS (
          SELECT 1 FROM public.careflow_consultations c
          WHERE c.patient_id = careflow_reports.patient_id
            AND c.doctor_id = auth.uid()
        )
      );

    DROP POLICY IF EXISTS "Doctors can insert reports for their patients" ON public.careflow_reports;
    CREATE POLICY "Doctors can insert reports for their patients"
      ON public.careflow_reports FOR INSERT
      TO authenticated
      WITH CHECK (
        uploaded_by_role = 'doctor'
        AND uploaded_by_doctor_id = auth.uid()
        AND (
          doctor_id = auth.uid()
          OR public.careflow_has_active_access(patient_id, auth.uid())
          OR EXISTS (
            SELECT 1 FROM public.careflow_appointments a
            WHERE a.patient_id = careflow_reports.patient_id
              AND a.doctor_id = auth.uid()
          )
          OR EXISTS (
            SELECT 1 FROM public.careflow_consultations c
            WHERE c.patient_id = careflow_reports.patient_id
              AND c.doctor_id = auth.uid()
          )
        )
      );

    DROP POLICY IF EXISTS "Doctors can update own uploaded reports" ON public.careflow_reports;
    CREATE POLICY "Doctors can update own uploaded reports"
      ON public.careflow_reports FOR UPDATE
      TO authenticated
      USING (
        uploaded_by_role = 'doctor'
        AND uploaded_by_doctor_id = auth.uid()
      )
      WITH CHECK (
        uploaded_by_role = 'doctor'
        AND uploaded_by_doctor_id = auth.uid()
      );

    DROP POLICY IF EXISTS "Doctors can delete own uploaded reports" ON public.careflow_reports;
    CREATE POLICY "Doctors can delete own uploaded reports"
      ON public.careflow_reports FOR DELETE
      TO authenticated
      USING (
        uploaded_by_role = 'doctor'
        AND uploaded_by_doctor_id = auth.uid()
      );
  END IF;
END $$;

-- 3. PRESCRIPTIONS & MEDICATIONS SYNC (careflow_prescriptions + careflow_scheduled_doses)
ALTER TABLE IF EXISTS public.careflow_prescriptions
  ADD COLUMN IF NOT EXISTS doctor_name TEXT,
  ADD COLUMN IF NOT EXISTS condition_tag TEXT,
  ADD COLUMN IF NOT EXISTS diagnosis TEXT,
  ADD COLUMN IF NOT EXISTS medicines JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS notes TEXT;

DO $$
BEGIN
  IF to_regclass('public.careflow_prescriptions') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE ON TABLE public.careflow_prescriptions TO authenticated, service_role;
    ALTER TABLE public.careflow_prescriptions ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Prescriptions readable by doctor, patient" ON public.careflow_prescriptions;
    DROP POLICY IF EXISTS "Prescriptions readable by patient, family, doctor" ON public.careflow_prescriptions;
    CREATE POLICY "Prescriptions readable by patient, family, doctor"
      ON public.careflow_prescriptions FOR SELECT
      TO authenticated
      USING (
        patient_id = auth.uid()
        OR doctor_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.careflow_family_access fa
          WHERE fa.patient_id = careflow_prescriptions.patient_id
            AND fa.family_user_id = auth.uid()
            AND COALESCE(fa.active, true) = true
        )
        OR EXISTS (
          SELECT 1 FROM public.careflow_appointments a
          WHERE a.patient_id = careflow_prescriptions.patient_id
            AND a.clinic_id = auth.uid()
        )
      );

    DROP POLICY IF EXISTS "Doctor can insert prescription" ON public.careflow_prescriptions;
    CREATE POLICY "Doctor can insert prescription"
      ON public.careflow_prescriptions FOR INSERT
      TO authenticated
      WITH CHECK (
        doctor_id = auth.uid()
        OR (
          patient_id = auth.uid()
          AND doctor_id IS NULL
        )
      );

    DROP POLICY IF EXISTS "Doctor can update own prescription" ON public.careflow_prescriptions;
    CREATE POLICY "Doctor can update own prescription"
      ON public.careflow_prescriptions FOR UPDATE
      TO authenticated
      USING (doctor_id = auth.uid())
      WITH CHECK (doctor_id = auth.uid());
  END IF;

  IF to_regclass('public.careflow_scheduled_doses') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE ON TABLE public.careflow_scheduled_doses TO authenticated, service_role;
    ALTER TABLE public.careflow_scheduled_doses ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Doctors can insert patient scheduled doses" ON public.careflow_scheduled_doses;
    CREATE POLICY "Doctors can insert patient scheduled doses"
      ON public.careflow_scheduled_doses FOR INSERT
      TO authenticated
      WITH CHECK (
        patient_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.careflow_prescriptions pr
          WHERE pr.id = careflow_scheduled_doses.prescription_id
            AND pr.doctor_id = auth.uid()
        )
        OR public.careflow_has_active_access(patient_id, auth.uid())
        OR EXISTS (
          SELECT 1 FROM public.careflow_appointments a
          WHERE a.patient_id = careflow_scheduled_doses.patient_id
            AND a.doctor_id = auth.uid()
        )
      );
  END IF;
END $$;

-- 4. CLINIC & DOCTOR CONTACT NUMBERS
ALTER TABLE IF EXISTS public.clinics
  ADD COLUMN IF NOT EXISTS contact_number TEXT;

UPDATE public.clinics
SET contact_number = phone
WHERE contact_number IS NULL AND phone IS NOT NULL;

ALTER TABLE IF EXISTS public.doctors
  ADD COLUMN IF NOT EXISTS phone TEXT,
  ADD COLUMN IF NOT EXISTS contact_number TEXT;

DO $$
BEGIN
  IF to_regclass('public.clinics') IS NOT NULL THEN
    GRANT SELECT ON TABLE public.clinics TO authenticated, service_role;
  END IF;
  IF to_regclass('public.doctors') IS NOT NULL THEN
    GRANT SELECT ON TABLE public.doctors TO authenticated, service_role;
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
