-- CareFlow AI Phase 1: Security, Privacy, FK Cascade, Review Staging & Canonical Metrics
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261227000000
-- Strictly additive & idempotent. Does NOT modify prior applied migrations.

-- 1. Clean up orphaned careflow_report_extractions rows and enforce FK ON DELETE CASCADE
DO $$
DECLARE
  v_deleted_count INT := 0;
  v_fk_name TEXT;
  v_has_cascade_fk BOOLEAN := false;
BEGIN
  IF to_regclass('public.careflow_report_extractions') IS NOT NULL
     AND to_regclass('public.careflow_reports') IS NOT NULL THEN

    DELETE FROM public.careflow_report_extractions e
    WHERE e.report_id IS NOT NULL
      AND NOT EXISTS (
        SELECT 1
        FROM public.careflow_reports r
        WHERE r.id = e.report_id
      );

    GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
    RAISE NOTICE 'Removed % orphaned careflow_report_extractions rows.', v_deleted_count;

    -- Drop any non-CASCADE foreign keys on report_id -> careflow_reports(id)
    FOR v_fk_name IN (
      SELECT c.conname
      FROM pg_constraint c
      JOIN pg_attribute a
        ON a.attrelid = c.conrelid
       AND a.attnum = ANY(c.conkey)
      WHERE c.conrelid = 'public.careflow_report_extractions'::regclass
        AND c.confrelid = 'public.careflow_reports'::regclass
        AND c.contype = 'f'
        AND a.attname = 'report_id'
        AND c.confdeltype <> 'c'
    ) LOOP
      EXECUTE format(
        'ALTER TABLE public.careflow_report_extractions DROP CONSTRAINT IF EXISTS %I',
        v_fk_name
      );
    END LOOP;

    SELECT EXISTS (
      SELECT 1
      FROM pg_constraint c
      JOIN pg_attribute a
        ON a.attrelid = c.conrelid
       AND a.attnum = ANY(c.conkey)
      WHERE c.conrelid = 'public.careflow_report_extractions'::regclass
        AND c.confrelid = 'public.careflow_reports'::regclass
        AND c.contype = 'f'
        AND a.attname = 'report_id'
        AND c.confdeltype = 'c'
    ) INTO v_has_cascade_fk;

    IF NOT v_has_cascade_fk THEN
      ALTER TABLE public.careflow_report_extractions
        ADD CONSTRAINT fk_careflow_report_extractions_report_id
        FOREIGN KEY (report_id)
        REFERENCES public.careflow_reports(id)
        ON DELETE CASCADE;
    END IF;
  END IF;
END $$;

-- 2. Add review staging, confidence, and canonical longitudinal metrics columns
ALTER TABLE IF EXISTS public.careflow_report_extractions
  ADD COLUMN IF NOT EXISTS review_status TEXT NOT NULL DEFAULT 'confirmed',
  ADD COLUMN IF NOT EXISTS extraction_confidence TEXT,
  ADD COLUMN IF NOT EXISTS canonical_metrics JSONB NOT NULL DEFAULT '[]'::jsonb;

DO $$
DECLARE
  v_con_name TEXT;
BEGIN
  IF to_regclass('public.careflow_report_extractions') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_report_extractions'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) ILIKE '%review_status%'
    ) LOOP
      EXECUTE format(
        'ALTER TABLE public.careflow_report_extractions DROP CONSTRAINT IF EXISTS %I',
        v_con_name
      );
    END LOOP;

    ALTER TABLE public.careflow_report_extractions
      ADD CONSTRAINT careflow_report_extractions_review_status_check
      CHECK (review_status IN ('draft', 'confirmed', 'rejected'));

    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_report_extractions'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) ILIKE '%extraction_confidence%'
    ) LOOP
      EXECUTE format(
        'ALTER TABLE public.careflow_report_extractions DROP CONSTRAINT IF EXISTS %I',
        v_con_name
      );
    END LOOP;

    ALTER TABLE public.careflow_report_extractions
      ADD CONSTRAINT careflow_report_extractions_confidence_check
      CHECK (
        extraction_confidence IS NULL
        OR extraction_confidence IN ('high', 'medium', 'low')
      );
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_report_extractions_patient_review_date
  ON public.careflow_report_extractions (patient_id, review_status, report_date DESC);

-- 3. Add patient DELETE policy on public.careflow_patient_health_memory
DO $$
BEGIN
  IF to_regclass('public.careflow_patient_health_memory') IS NOT NULL THEN
    ALTER TABLE public.careflow_patient_health_memory ENABLE ROW LEVEL SECURITY;
    GRANT DELETE ON TABLE public.careflow_patient_health_memory TO authenticated;

    DROP POLICY IF EXISTS "Patients can delete own health memory" ON public.careflow_patient_health_memory;
    CREATE POLICY "Patients can delete own health memory"
      ON public.careflow_patient_health_memory
      FOR DELETE
      TO authenticated
      USING (patient_id = auth.uid());
  END IF;
END $$;

-- 4. Extend careflow_ai_memory category CHECK so transient lab findings stay separate from conditions
DO $$
DECLARE
  v_con_name TEXT;
BEGIN
  IF to_regclass('public.careflow_ai_memory') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_ai_memory'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) ILIKE '%category%'
    ) LOOP
      EXECUTE format(
        'ALTER TABLE public.careflow_ai_memory DROP CONSTRAINT IF EXISTS %I',
        v_con_name
      );
    END LOOP;

    ALTER TABLE public.careflow_ai_memory
      ADD CONSTRAINT careflow_ai_memory_category_check
      CHECK (
        category IN (
          'personal',
          'allergy',
          'condition',
          'medication',
          'lifestyle',
          'report_finding',
          'observation'
        )
      );
  END IF;
END $$;

-- 5. Active or recent-visit (30 days) clinic access helper
-- Prevents lifetime clinic access to entire patient folders after an old visit.
CREATE OR REPLACE FUNCTION public.careflow_clinic_has_recent_or_active_access(
  p_patient_id UUID,
  p_clinic_id UUID DEFAULT auth.uid()
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ist_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::DATE;
BEGIN
  IF p_patient_id IS NULL OR p_clinic_id IS NULL THEN
    RETURN false;
  END IF;

  IF NOT public.careflow_is_approved_clinic(p_clinic_id) THEN
    RETURN false;
  END IF;

  -- Active or recent (last 30 days) non-cancelled appointment at this clinic
  IF EXISTS (
    SELECT 1
    FROM public.careflow_appointments a
    WHERE a.patient_id = p_patient_id
      AND a.clinic_id = p_clinic_id
      AND (
        lower(COALESCE(a.status, '')) IN (
          'pending',
          'confirmed',
          'booked',
          'checked_in',
          'called',
          'scheduled',
          'waiting',
          'in_progress',
          'in_consultation'
        )
        OR (
          a.appointment_date >= (v_ist_today - 30)
          AND lower(COALESCE(a.status, '')) NOT IN (
            'cancelled',
            'rejected',
            'no_show'
          )
        )
      )
  ) THEN
    RETURN true;
  END IF;

  -- Recent consultation at this clinic within the last 30 days
  IF to_regclass('public.careflow_consultations') IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.careflow_consultations c
    WHERE c.patient_id = p_patient_id
      AND c.clinic_id = p_clinic_id
      AND c.created_at >= (now() - interval '30 days')
  ) THEN
    RETURN true;
  END IF;

  -- Active consent grant with a doctor currently active at this clinic
  IF to_regclass('public.clinic_doctors') IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.clinic_doctors cd
    WHERE cd.clinic_id = p_clinic_id
      AND cd.active = true
      AND lower(COALESCE(cd.status, 'active')) IN ('active', 'approved')
      AND public.careflow_has_active_access(p_patient_id, cd.doctor_id)
  ) THEN
    RETURN true;
  END IF;

  RETURN false;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_clinic_has_recent_or_active_access(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_clinic_has_recent_or_active_access(UUID, UUID) TO authenticated, service_role;

-- 6. Tighten storage.objects SELECT policy for bucket 'careflow-reports'
-- Preserves patient own-folder access, active doctor access, clinic access for
-- active/recent visits (30d), and clinic access ONLY to objects that clinic uploaded.
DROP POLICY IF EXISTS "Authorized clinicians can read reports in storage" ON storage.objects;
CREATE POLICY "Authorized clinicians can read reports in storage"
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'careflow-reports'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR public.careflow_has_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
      OR public.careflow_clinic_has_recent_or_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
      OR EXISTS (
        SELECT 1
        FROM public.careflow_reports r
        WHERE r.storage_path = storage.objects.name
          AND r.clinic_id = auth.uid()
      )
      OR public.careflow_is_platform_admin(auth.uid())
    )
  );

-- 7. Tighten clinic SELECT policies on early_risk_alerts and symptom_triage_logs
DO $$
BEGIN
  IF to_regclass('public.early_risk_alerts') IS NOT NULL THEN
    ALTER TABLE public.early_risk_alerts ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Patients and family can view early_risk_alerts" ON public.early_risk_alerts;
    CREATE POLICY "Patients and family can view early_risk_alerts"
      ON public.early_risk_alerts
      FOR SELECT
      TO authenticated
      USING (
        patient_id = auth.uid()
        OR EXISTS (
          SELECT 1
          FROM public.careflow_family_access fa
          WHERE fa.patient_id = early_risk_alerts.patient_id
            AND fa.family_user_id = auth.uid()
            AND fa.active = true
        )
        OR public.careflow_has_active_access(patient_id, auth.uid())
        OR public.careflow_clinic_has_recent_or_active_access(patient_id, auth.uid())
        OR public.careflow_is_platform_admin(auth.uid())
      );
  END IF;

  IF to_regclass('public.symptom_triage_logs') IS NOT NULL THEN
    ALTER TABLE public.symptom_triage_logs ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Authorized users can view symptom_triage_logs" ON public.symptom_triage_logs;
    CREATE POLICY "Authorized users can view symptom_triage_logs"
      ON public.symptom_triage_logs
      FOR SELECT
      TO authenticated
      USING (
        patient_id = auth.uid()
        OR EXISTS (
          SELECT 1
          FROM public.careflow_family_access fa
          WHERE fa.patient_id = symptom_triage_logs.patient_id
            AND fa.family_user_id = auth.uid()
            AND fa.active = true
        )
        OR public.careflow_has_active_access(patient_id, auth.uid())
        OR public.careflow_clinic_has_recent_or_active_access(patient_id, auth.uid())
        OR public.careflow_is_platform_admin(auth.uid())
      );
  END IF;
END $$;

-- 8. Reload PostgREST schema cache
NOTIFY pgrst, 'reload schema';
