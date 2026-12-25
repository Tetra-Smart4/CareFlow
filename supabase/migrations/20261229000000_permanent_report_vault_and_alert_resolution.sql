-- ============================================================================
-- CAREFLOW MIGRATION: Permanent Multi-Report Vault & Alert Resolution Lifecycle
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261229000000
-- Strictly additive & idempotent. Only -- line comments, UTF-8 without BOM.
-- Note: Casts UUIDs via ::text before MIN/MAX (never calls MIN(uuid)).
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. EARLY RISK ALERTS: Status Lifecycle & Auto-Resolution
-- ============================================================================

ALTER TABLE IF EXISTS public.early_risk_alerts
  ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'active',
  ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS resolution_note TEXT,
  ADD COLUMN IF NOT EXISTS canonical_test_keys TEXT[] NOT NULL DEFAULT '{}'::text[],
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

DO $$
DECLARE
  v_con_name text;
BEGIN
  IF to_regclass('public.early_risk_alerts') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.early_risk_alerts'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) LIKE '%status%'
    ) LOOP
      EXECUTE 'ALTER TABLE public.early_risk_alerts DROP CONSTRAINT ' || quote_ident(v_con_name);
    END LOOP;

    ALTER TABLE public.early_risk_alerts
      ADD CONSTRAINT early_risk_alerts_status_check
      CHECK (status IN ('active', 'booked', 'resolved', 'dismissed'));
  END IF;
END $$;

-- Backfill canonical_test_keys from marker_comparison JSONB array safely
UPDATE public.early_risk_alerts a
SET canonical_test_keys = sub.keys
FROM (
  SELECT
    era.id,
    ARRAY(
      SELECT DISTINCT lower(trim(elem->>'canonical_test_key'))
      FROM jsonb_array_elements(
        CASE
          WHEN jsonb_typeof(era.marker_comparison) = 'array' THEN era.marker_comparison
          ELSE '[]'::jsonb
        END
      ) AS elem
      WHERE COALESCE(trim(elem->>'canonical_test_key'), '') <> ''
    ) AS keys
  FROM public.early_risk_alerts era
  WHERE COALESCE(array_length(era.canonical_test_keys, 1), 0) = 0
) sub
WHERE a.id = sub.id
  AND COALESCE(array_length(sub.keys, 1), 0) > 0;

-- Mark already doctor-reviewed alerts as resolved if they are still marked active
UPDATE public.early_risk_alerts
SET status = 'resolved',
    resolved_at = COALESCE(resolved_at, reviewed_at, now()),
    resolution_note = COALESCE(resolution_note, 'Reviewed by doctor'),
    updated_at = now()
WHERE doctor_reviewed = true
  AND status = 'active';

CREATE INDEX IF NOT EXISTS idx_early_risk_alerts_patient_status
  ON public.early_risk_alerts (patient_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_early_risk_alerts_canonical_keys
  ON public.early_risk_alerts USING GIN (canonical_test_keys);

-- Allow patients (and active family caretakers) to mark their own alerts resolved/dismissed
DO $$
BEGIN
  IF to_regclass('public.early_risk_alerts') IS NOT NULL THEN
    DROP POLICY IF EXISTS "Patients can update own early_risk_alerts status" ON public.early_risk_alerts;
    CREATE POLICY "Patients can update own early_risk_alerts status"
      ON public.early_risk_alerts
      FOR UPDATE
      TO authenticated
      USING (
        patient_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.careflow_family_access fa
          WHERE fa.patient_id = early_risk_alerts.patient_id
            AND fa.family_user_id = auth.uid()
            AND COALESCE(fa.active, true) = true
        )
      )
      WITH CHECK (
        patient_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.careflow_family_access fa
          WHERE fa.patient_id = early_risk_alerts.patient_id
            AND fa.family_user_id = auth.uid()
            AND COALESCE(fa.active, true) = true
        )
      );
  END IF;
END $$;

-- ============================================================================
-- 2. PERMANENT MULTI-REPORT VAULT COLUMNS ON careflow_reports & extractions
-- ============================================================================

CREATE OR REPLACE FUNCTION public.careflow_infer_report_category(
  p_report_type TEXT,
  p_title TEXT,
  p_file_name TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_text TEXT := lower(
    COALESCE(p_report_type, '') || ' ' ||
    COALESCE(p_title, '') || ' ' ||
    COALESCE(p_file_name, '')
  );
BEGIN
  IF v_text ~ '(urine|urinalysis|pus\s*cell|microalbumin|dipstick)' THEN
    RETURN 'urine';
  ELSIF v_text ~ '(thyroid|tsh|t3|t4|ft3|ft4)' THEN
    RETURN 'thyroid';
  ELSIF v_text ~ '(prescription|\brx\b|opd\s*slip|medication\s*sheet)' THEN
    RETURN 'prescription';
  ELSIF v_text ~ '(x-?ray|mri|\bct\b|scan|ultrasound|usg|ecg|echo|imaging|radiolog)' THEN
    RETURN 'imaging';
  ELSIF v_text ~ '(bill|receipt|invoice|payment|pharmacy\s*bill)' THEN
    RETURN 'bill';
  ELSIF v_text ~ '(blood|cbc|hemoglobin|haemoglobin|platelet|hba1c|glucose|sugar|lipid|cholesterol|liver|lft|kidney|kft|creatinine|serum|hematology|haematology|lab)' THEN
    RETURN 'blood';
  END IF;
  RETURN 'other';
END;
$$;

ALTER TABLE IF EXISTS public.careflow_reports
  ADD COLUMN IF NOT EXISTS report_category TEXT NOT NULL DEFAULT 'other',
  ADD COLUMN IF NOT EXISTS patient_age_at_report TEXT,
  ADD COLUMN IF NOT EXISTS report_time TEXT,
  ADD COLUMN IF NOT EXISTS doctor_name TEXT,
  ADD COLUMN IF NOT EXISTS clinic_or_lab_name TEXT,
  ADD COLUMN IF NOT EXISTS diagnosis_summary TEXT,
  ADD COLUMN IF NOT EXISTS doctor_notes_verbatim TEXT,
  ADD COLUMN IF NOT EXISTS medicines_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS raw_extracted_text TEXT;

DO $$
DECLARE
  v_con_name text;
BEGIN
  IF to_regclass('public.careflow_reports') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_reports'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) LIKE '%report_category%'
    ) LOOP
      EXECUTE 'ALTER TABLE public.careflow_reports DROP CONSTRAINT ' || quote_ident(v_con_name);
    END LOOP;

    ALTER TABLE public.careflow_reports
      ADD CONSTRAINT careflow_reports_category_check
      CHECK (report_category IN ('blood', 'thyroid', 'urine', 'prescription', 'imaging', 'bill', 'other'));
  END IF;
END $$;

UPDATE public.careflow_reports
SET report_category = public.careflow_infer_report_category(report_type, title, file_name),
    clinic_or_lab_name = COALESCE(NULLIF(trim(clinic_or_lab_name), ''), lab_name),
    diagnosis_summary = COALESCE(NULLIF(trim(diagnosis_summary), ''), diagnosis, summary),
    medicines_json = CASE
      WHEN jsonb_typeof(medicines_json) = 'array' AND jsonb_array_length(medicines_json) > 0 THEN medicines_json
      WHEN jsonb_typeof(medicines) = 'array' THEN medicines
      ELSE '[]'::jsonb
    END
WHERE report_category = 'other'
   OR clinic_or_lab_name IS NULL
   OR diagnosis_summary IS NULL;

CREATE INDEX IF NOT EXISTS idx_careflow_reports_patient_category_date
  ON public.careflow_reports (patient_id, report_category, report_date DESC);

ALTER TABLE IF EXISTS public.careflow_report_extractions
  ADD COLUMN IF NOT EXISTS report_category TEXT NOT NULL DEFAULT 'other',
  ADD COLUMN IF NOT EXISTS patient_age_at_report TEXT,
  ADD COLUMN IF NOT EXISTS report_time TEXT,
  ADD COLUMN IF NOT EXISTS doctor_name TEXT,
  ADD COLUMN IF NOT EXISTS clinic_or_lab_name TEXT,
  ADD COLUMN IF NOT EXISTS diagnosis_summary TEXT,
  ADD COLUMN IF NOT EXISTS doctor_notes_verbatim TEXT,
  ADD COLUMN IF NOT EXISTS medicines_json JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS raw_extracted_text TEXT;

DO $$
DECLARE
  v_con_name text;
BEGIN
  IF to_regclass('public.careflow_report_extractions') IS NOT NULL THEN
    FOR v_con_name IN (
      SELECT conname
      FROM pg_constraint
      WHERE conrelid = 'public.careflow_report_extractions'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) LIKE '%report_category%'
    ) LOOP
      EXECUTE 'ALTER TABLE public.careflow_report_extractions DROP CONSTRAINT ' || quote_ident(v_con_name);
    END LOOP;

    ALTER TABLE public.careflow_report_extractions
      ADD CONSTRAINT careflow_report_extractions_category_check
      CHECK (report_category IN ('blood', 'thyroid', 'urine', 'prescription', 'imaging', 'bill', 'other'));
  END IF;
END $$;

UPDATE public.careflow_report_extractions
SET report_category = public.careflow_infer_report_category(report_type, file_name, ''),
    clinic_or_lab_name = COALESCE(NULLIF(trim(clinic_or_lab_name), ''), lab_name),
    diagnosis_summary = COALESCE(NULLIF(trim(diagnosis_summary), ''), diagnosis, plain_summary),
    raw_extracted_text = COALESCE(NULLIF(trim(raw_extracted_text), ''), raw_text),
    medicines_json = CASE
      WHEN jsonb_typeof(medicines_json) = 'array' AND jsonb_array_length(medicines_json) > 0 THEN medicines_json
      WHEN jsonb_typeof(medicines) = 'array' THEN medicines
      ELSE '[]'::jsonb
    END
WHERE report_category = 'other'
   OR clinic_or_lab_name IS NULL
   OR diagnosis_summary IS NULL
   OR raw_extracted_text IS NULL;

CREATE INDEX IF NOT EXISTS idx_careflow_report_extractions_patient_cat_date
  ON public.careflow_report_extractions (patient_id, report_category, report_date DESC);

-- ============================================================================
-- 3. NORMALIZED PERMANENT TEST ROWS TABLE: public.careflow_report_test_rows
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.careflow_report_test_rows (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  report_id UUID REFERENCES public.careflow_reports(id) ON DELETE CASCADE,
  extraction_id UUID REFERENCES public.careflow_report_extractions(id) ON DELETE CASCADE,
  report_category TEXT NOT NULL DEFAULT 'other'
    CHECK (report_category IN ('blood', 'thyroid', 'urine', 'prescription', 'imaging', 'bill', 'other')),
  report_date DATE,
  canonical_test_key TEXT NOT NULL DEFAULT '',
  raw_name TEXT NOT NULL,
  raw_value TEXT NOT NULL DEFAULT '',
  raw_unit TEXT NOT NULL DEFAULT '',
  canonical_value DOUBLE PRECISION,
  canonical_unit TEXT NOT NULL DEFAULT '',
  ref_range TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'Normal',
  simple_meaning TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_report_test_rows_patient_key_date
  ON public.careflow_report_test_rows (patient_id, canonical_test_key, report_date DESC);

CREATE INDEX IF NOT EXISTS idx_report_test_rows_patient_cat_date
  ON public.careflow_report_test_rows (patient_id, report_category, report_date DESC);

CREATE INDEX IF NOT EXISTS idx_report_test_rows_extraction
  ON public.careflow_report_test_rows (extraction_id)
  WHERE extraction_id IS NOT NULL;

ALTER TABLE public.careflow_report_test_rows ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.careflow_report_test_rows TO authenticated, service_role;

DROP POLICY IF EXISTS "Authorized users can view careflow_report_test_rows" ON public.careflow_report_test_rows;
CREATE POLICY "Authorized users can view careflow_report_test_rows"
  ON public.careflow_report_test_rows
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_family_access fa
      WHERE fa.patient_id = careflow_report_test_rows.patient_id
        AND fa.family_user_id = auth.uid()
        AND COALESCE(fa.active, true) = true
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = careflow_report_test_rows.patient_id
        AND (a.doctor_id = auth.uid() OR a.clinic_id = auth.uid())
    )
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Patients can insert own careflow_report_test_rows" ON public.careflow_report_test_rows;
CREATE POLICY "Patients can insert own careflow_report_test_rows"
  ON public.careflow_report_test_rows
  FOR INSERT
  TO authenticated
  WITH CHECK (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- Backfill normalized test rows from existing careflow_report_extractions safely
INSERT INTO public.careflow_report_test_rows (
  patient_id,
  report_id,
  extraction_id,
  report_category,
  report_date,
  canonical_test_key,
  raw_name,
  raw_value,
  raw_unit,
  canonical_value,
  canonical_unit,
  ref_range,
  status,
  simple_meaning
)
SELECT
  e.patient_id,
  e.report_id,
  e.id,
  COALESCE(e.report_category, 'other'),
  e.report_date,
  lower(COALESCE(elem->>'canonical_test_key', '')),
  COALESCE(NULLIF(trim(elem->>'raw_name'), ''), NULLIF(trim(elem->>'name'), ''), 'Test'),
  COALESCE(elem->>'raw_value', elem->>'value', ''),
  COALESCE(elem->>'raw_unit', elem->>'unit', ''),
  CASE
    WHEN COALESCE(elem->>'canonical_value', '') ~ '^-?[0-9]+(\.[0-9]+)?$'
      THEN (elem->>'canonical_value')::double precision
    WHEN COALESCE(elem->>'value', '') ~ '^-?[0-9]+(\.[0-9]+)?$'
      THEN (elem->>'value')::double precision
    ELSE NULL
  END,
  COALESCE(elem->>'canonical_unit', elem->>'unit', ''),
  COALESCE(elem->>'normal_range', elem->>'ref_range', ''),
  COALESCE(NULLIF(trim(elem->>'status'), ''), 'Normal'),
  COALESCE(elem->>'simple_meaning', '')
FROM public.careflow_report_extractions e
CROSS JOIN LATERAL jsonb_array_elements(
  CASE
    WHEN jsonb_typeof(e.extracted_metrics) = 'array' THEN e.extracted_metrics
    ELSE '[]'::jsonb
  END
) AS elem
WHERE COALESCE(lower(e.review_status), 'draft') <> 'rejected'
  AND NOT EXISTS (
    SELECT 1 FROM public.careflow_report_test_rows existing
    WHERE existing.extraction_id = e.id
  );

-- ============================================================================
-- 4. SOFT-REMOVE COLUMN ON public.medication_reminders
-- ============================================================================

ALTER TABLE IF EXISTS public.medication_reminders
  ADD COLUMN IF NOT EXISTS removed_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_medication_reminders_patient_removed
  ON public.medication_reminders (patient_id, removed_at)
  WHERE removed_at IS NOT NULL;

-- ============================================================================
-- 5. AUTO-TRANSITION FUNCTIONS & TRIGGERS FOR STALE ALERT PREVENTION
-- ============================================================================

CREATE OR REPLACE FUNCTION public.careflow_resolve_alerts_for_normal_markers(
  p_patient_id UUID,
  p_normal_keys TEXT[],
  p_note TEXT DEFAULT 'Resolved by newer normal lab result'
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INT := 0;
  v_keys TEXT[];
BEGIN
  IF p_patient_id IS NULL OR p_normal_keys IS NULL THEN
    RETURN 0;
  END IF;

  IF auth.role() = 'authenticated' THEN
    IF auth.uid() <> p_patient_id
       AND NOT public.careflow_has_active_access(p_patient_id, auth.uid())
       AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Not authorized to resolve alerts for this patient.';
    END IF;
  END IF;

  SELECT ARRAY(
    SELECT DISTINCT lower(trim(k))
    FROM unnest(p_normal_keys) AS k
    WHERE COALESCE(trim(k), '') <> ''
  ) INTO v_keys;

  IF COALESCE(array_length(v_keys, 1), 0) = 0 THEN
    RETURN 0;
  END IF;

  UPDATE public.early_risk_alerts a
  SET status = 'resolved',
      resolved_at = now(),
      resolution_note = COALESCE(NULLIF(trim(p_note), ''), 'Resolved by newer normal lab result'),
      updated_at = now()
  WHERE a.patient_id = p_patient_id
    AND a.status IN ('active', 'booked')
    AND (
      a.canonical_test_keys && v_keys
      OR EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(a.marker_comparison) = 'array' THEN a.marker_comparison ELSE '[]'::jsonb END
        ) AS elem
        WHERE lower(trim(COALESCE(elem->>'canonical_test_key', ''))) = ANY(v_keys)
      )
    );

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_resolve_alerts_for_normal_markers(UUID, TEXT[], TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_resolve_alerts_for_normal_markers(UUID, TEXT[], TEXT) TO authenticated, service_role;

-- Trigger 1: Booking a clinic appointment transitions active alerts -> 'booked'
CREATE OR REPLACE FUNCTION public.careflow_mark_alerts_booked_on_appointment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF lower(COALESCE(NEW.status, 'confirmed')) IN ('confirmed', 'scheduled', 'pending', 'booked', 'checked_in') THEN
    UPDATE public.early_risk_alerts
    SET status = 'booked',
        resolution_note = COALESCE(NULLIF(resolution_note, ''), 'Clinic appointment booked'),
        updated_at = now()
    WHERE patient_id = NEW.patient_id
      AND status = 'active';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_careflow_appt_books_alerts ON public.careflow_appointments;
CREATE TRIGGER trg_careflow_appt_books_alerts
  AFTER INSERT ON public.careflow_appointments
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_mark_alerts_booked_on_appointment();

-- Trigger 2: Completing a doctor consultation transitions active/booked alerts -> 'resolved'
CREATE OR REPLACE FUNCTION public.careflow_resolve_alerts_on_consultation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF lower(COALESCE(NEW.status, 'completed')) IN ('completed', 'finished', 'closed', 'visited') THEN
    UPDATE public.early_risk_alerts
    SET status = 'resolved',
        resolved_at = COALESCE(resolved_at, now()),
        resolution_note = COALESCE(NULLIF(resolution_note, ''), 'Resolved after doctor consultation'),
        doctor_reviewed = true,
        reviewed_at = COALESCE(reviewed_at, now()),
        updated_at = now()
    WHERE patient_id = NEW.patient_id
      AND status IN ('active', 'booked');
  END IF;
  RETURN NEW;
END;
$$;

DO $$
BEGIN
  IF to_regclass('public.careflow_consultations') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_careflow_consult_resolves_alerts ON public.careflow_consultations;
    CREATE TRIGGER trg_careflow_consult_resolves_alerts
      AFTER INSERT OR UPDATE ON public.careflow_consultations
      FOR EACH ROW
      EXECUTE FUNCTION public.careflow_resolve_alerts_on_consultation();
  END IF;
END $$;

-- Trigger 3: Inserting a newer Normal lab test row auto-resolves matching older alerts
CREATE OR REPLACE FUNCTION public.careflow_resolve_alerts_on_normal_test_row()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF lower(trim(COALESCE(NEW.status, ''))) = 'normal'
     AND COALESCE(trim(NEW.canonical_test_key), '') <> '' THEN
    PERFORM public.careflow_resolve_alerts_for_normal_markers(
      NEW.patient_id,
      ARRAY[lower(trim(NEW.canonical_test_key))],
      'Newer normal ' || COALESCE(NULLIF(trim(NEW.raw_name), ''), NEW.canonical_test_key) || ' result saved'
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_careflow_test_row_resolves_alerts ON public.careflow_report_test_rows;
CREATE TRIGGER trg_careflow_test_row_resolves_alerts
  AFTER INSERT OR UPDATE ON public.careflow_report_test_rows
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_resolve_alerts_on_normal_test_row();

NOTIFY pgrst, 'reload schema';
