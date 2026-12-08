-- ============================================================================
-- CAREFLOW MIGRATION: Unified AI History, Linked Reports & Clinic Geo/Ratings
-- Version: 20261206000000
-- Strictly additive & idempotent (zero destructive changes, zero data loss).
-- ============================================================================

-- 1. ADDITIVE GEO & RATING COLUMNS ON clinics AND doctors
ALTER TABLE IF EXISTS public.clinics
  ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS rating NUMERIC(3,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS review_count INTEGER DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_clinics_status_city
  ON public.clinics (status, city);

ALTER TABLE IF EXISTS public.doctors
  ADD COLUMN IF NOT EXISTS rating NUMERIC(3,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS review_count INTEGER DEFAULT 0;

-- 2. LINKAGE COLUMNS & INDEXES BETWEEN careflow_reports AND careflow_report_extractions
ALTER TABLE IF EXISTS public.careflow_reports
  ADD COLUMN IF NOT EXISTS mime_type TEXT,
  ADD COLUMN IF NOT EXISTS extraction_id UUID REFERENCES public.careflow_report_extractions(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS consultation_id UUID REFERENCES public.careflow_consultations(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_careflow_reports_patient_date
  ON public.careflow_reports (patient_id, report_date DESC, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_careflow_reports_consultation
  ON public.careflow_reports (consultation_id);

ALTER TABLE IF EXISTS public.careflow_report_extractions
  ADD COLUMN IF NOT EXISTS report_id UUID REFERENCES public.careflow_reports(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_report_extractions_report_id
  ON public.careflow_report_extractions (report_id);

CREATE INDEX IF NOT EXISTS idx_report_extractions_patient_date_created
  ON public.careflow_report_extractions (patient_id, report_date DESC, created_at DESC);

-- 3. ENSURE COMPLETE RLS ON public.careflow_reports (INCLUDING PATIENT & DOCTOR INSERTS)
ALTER TABLE IF EXISTS public.careflow_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can insert their own reports" ON public.careflow_reports;
CREATE POLICY "Patients can insert their own reports"
  ON public.careflow_reports
  FOR INSERT
  TO authenticated
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Patients can update their own reports" ON public.careflow_reports;
CREATE POLICY "Patients can update their own reports"
  ON public.careflow_reports
  FOR UPDATE
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

DROP POLICY IF EXISTS "Doctors can insert reports for authorized patients" ON public.careflow_reports;
CREATE POLICY "Doctors can insert reports for authorized patients"
  ON public.careflow_reports
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_has_active_access(patient_id, auth.uid())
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

DROP POLICY IF EXISTS "Doctors can update extraction link for authorized patients" ON public.careflow_reports;
CREATE POLICY "Doctors can update extraction link for authorized patients"
  ON public.careflow_reports
  FOR UPDATE
  TO authenticated
  USING (
    public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_reports.patient_id
        AND a.doctor_id = auth.uid()
    )
  )
  WITH CHECK (
    public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_reports.patient_id
        AND a.doctor_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "Doctors can insert patient report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Doctors can insert patient report extractions"
  ON public.careflow_report_extractions
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_report_extractions.patient_id
        AND a.doctor_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.careflow_consultations c
      WHERE c.patient_id = careflow_report_extractions.patient_id
        AND c.doctor_id = auth.uid()
    )
  );

-- 4. TIGHTEN STORAGE POLICIES ON BUCKET 'careflow-reports' (FOLDER OWNERSHIP)
INSERT INTO storage.buckets (id, name, public)
VALUES ('careflow-reports', 'careflow-reports', false)
ON CONFLICT (id) DO UPDATE SET public = false;

DROP POLICY IF EXISTS "Patients can read own reports in storage" ON storage.objects;
CREATE POLICY "Patients can read own reports in storage"
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'careflow-reports'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

DROP POLICY IF EXISTS "Authorized doctors can read reports in storage" ON storage.objects;
CREATE POLICY "Authorized doctors can read reports in storage"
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
          public.careflow_has_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
          OR EXISTS (
            SELECT 1 FROM public.careflow_appointments a
            WHERE a.patient_id = ((storage.foldername(name))[1])::uuid
              AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
          )
        )
      )
    )
  );

DROP POLICY IF EXISTS "Patients can delete own reports in storage" ON storage.objects;
CREATE POLICY "Patients can delete own reports in storage"
  ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'careflow-reports'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );
