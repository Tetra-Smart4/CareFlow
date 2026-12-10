-- ============================================================================
-- CAREFLOW AI UPGRADE: Permanent Health Profile Memory, Message Edit/Delete,
-- Thread Delete, and Structured Report/Image Analysis Columns
-- Version: 20261213000000
-- Strictly additive & idempotent.
-- ============================================================================

-- 1. PERMANENT HEALTH PROFILE MEMORY TABLE (careflow_patient_health_memory)
CREATE TABLE IF NOT EXISTS public.careflow_patient_health_memory (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category TEXT NOT NULL DEFAULT 'condition'
    CHECK (category IN ('condition', 'symptom', 'allergy', 'medication', 'report_finding', 'personal', 'lifestyle')),
  condition_key TEXT NOT NULL,
  condition_label TEXT NOT NULL,
  severity TEXT,
  source TEXT NOT NULL DEFAULT 'chat',
  notes TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  first_reported_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_careflow_patient_health_memory UNIQUE (patient_id, condition_key)
);

CREATE INDEX IF NOT EXISTS idx_careflow_patient_health_memory_patient
  ON public.careflow_patient_health_memory (patient_id, is_active, last_updated_at DESC);

ALTER TABLE public.careflow_patient_health_memory ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can read own health memory" ON public.careflow_patient_health_memory;
CREATE POLICY "Patients can read own health memory"
  ON public.careflow_patient_health_memory
  FOR SELECT
  TO authenticated
  USING (auth.uid() = patient_id);

DROP POLICY IF EXISTS "Patients can insert own health memory" ON public.careflow_patient_health_memory;
CREATE POLICY "Patients can insert own health memory"
  ON public.careflow_patient_health_memory
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = patient_id);

DROP POLICY IF EXISTS "Patients can update own health memory" ON public.careflow_patient_health_memory;
CREATE POLICY "Patients can update own health memory"
  ON public.careflow_patient_health_memory
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = patient_id)
  WITH CHECK (auth.uid() = patient_id);

DO $$
BEGIN
  IF to_regclass('public.careflow_doctor_access_grants') IS NOT NULL THEN
    DROP POLICY IF EXISTS "Granted doctors can read patient health memory" ON public.careflow_patient_health_memory;
    CREATE POLICY "Granted doctors can read patient health memory"
      ON public.careflow_patient_health_memory
      FOR SELECT
      TO authenticated
      USING (
        EXISTS (
          SELECT 1
          FROM public.careflow_doctor_access_grants g
          WHERE g.patient_id = careflow_patient_health_memory.patient_id
            AND g.doctor_id = auth.uid()
            AND COALESCE(g.is_revoked, false) = false
            AND (g.expires_at IS NULL OR g.expires_at > now())
        )
      );
  END IF;
END $$;

-- 2. ENHANCE careflow_ai_daily_logs FOR EDITABLE / DELETABLE CHAT MESSAGES & THREADS
ALTER TABLE IF EXISTS public.careflow_ai_daily_logs
  ADD COLUMN IF NOT EXISTS conversation_id UUID DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS edited_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS is_edited BOOLEAN NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS idx_ai_daily_logs_conversation
  ON public.careflow_ai_daily_logs (patient_id, conversation_id, created_at ASC);

ALTER TABLE IF EXISTS public.careflow_ai_daily_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients manage own AI daily logs" ON public.careflow_ai_daily_logs;
CREATE POLICY "Patients manage own AI daily logs"
  ON public.careflow_ai_daily_logs
  FOR ALL
  TO authenticated
  USING (patient_id = auth.uid())
  WITH CHECK (patient_id = auth.uid());

-- Ensure UPDATE / DELETE privileges are intact for authenticated patients on chat logs (covered by RLS)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.careflow_ai_daily_logs TO authenticated;

-- 3. STRUCTURED IMAGE/REPORT ANALYSIS COLUMNS ON careflow_reports & careflow_report_extractions
ALTER TABLE IF EXISTS public.careflow_reports
  ADD COLUMN IF NOT EXISTS diagnosis TEXT,
  ADD COLUMN IF NOT EXISTS medicines JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS structured_data JSONB NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE IF EXISTS public.careflow_report_extractions
  ADD COLUMN IF NOT EXISTS diagnosis TEXT,
  ADD COLUMN IF NOT EXISTS medicines JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS structured_data JSONB NOT NULL DEFAULT '{}'::jsonb;

-- 4. RPC: EDIT INDIVIDUAL USER CHAT MESSAGE
CREATE OR REPLACE FUNCTION public.careflow_edit_ai_chat_message(
  p_log_id UUID,
  p_new_message TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_trimmed TEXT := btrim(COALESCE(p_new_message, ''));
  v_updated public.careflow_ai_daily_logs%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF v_trimmed = '' THEN
    RAISE EXCEPTION 'Message cannot be empty';
  END IF;

  UPDATE public.careflow_ai_daily_logs
  SET raw_message = v_trimmed,
      edited_at = now(),
      is_edited = true
  WHERE id = p_log_id
    AND patient_id = v_uid
  RETURNING * INTO v_updated;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Message not found or not owned by user');
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'log', to_jsonb(v_updated)
  );
END;
$$;

-- 5. RPC: DELETE INDIVIDUAL MESSAGE (USER ONLY, AI ONLY, OR FULL TURN ROW)
CREATE OR REPLACE FUNCTION public.careflow_delete_ai_chat_message(
  p_log_id UUID,
  p_target TEXT DEFAULT 'both'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.careflow_ai_daily_logs%ROWTYPE;
  v_target TEXT := lower(COALESCE(p_target, 'both'));
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT * INTO v_row
  FROM public.careflow_ai_daily_logs
  WHERE id = p_log_id
    AND patient_id = v_uid;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Message not found');
  END IF;

  IF v_target = 'user' THEN
    IF btrim(COALESCE(v_row.ai_reply, '')) = '' THEN
      DELETE FROM public.careflow_ai_daily_logs WHERE id = p_log_id AND patient_id = v_uid;
      RETURN jsonb_build_object('success', true, 'action', 'deleted_row', 'id', p_log_id);
    ELSE
      UPDATE public.careflow_ai_daily_logs
      SET raw_message = ''
      WHERE id = p_log_id AND patient_id = v_uid;
      RETURN jsonb_build_object('success', true, 'action', 'cleared_user', 'id', p_log_id);
    END IF;
  ELSIF v_target = 'ai' THEN
    IF btrim(COALESCE(v_row.raw_message, '')) = '' THEN
      DELETE FROM public.careflow_ai_daily_logs WHERE id = p_log_id AND patient_id = v_uid;
      RETURN jsonb_build_object('success', true, 'action', 'deleted_row', 'id', p_log_id);
    ELSE
      UPDATE public.careflow_ai_daily_logs
      SET ai_reply = NULL
      WHERE id = p_log_id AND patient_id = v_uid;
      RETURN jsonb_build_object('success', true, 'action', 'cleared_ai', 'id', p_log_id);
    END IF;
  ELSE
    DELETE FROM public.careflow_ai_daily_logs WHERE id = p_log_id AND patient_id = v_uid;
    RETURN jsonb_build_object('success', true, 'action', 'deleted_row', 'id', p_log_id);
  END IF;
END;
$$;

-- 6. RPC: DELETE CONVERSATION THREAD OR ENTIRE CHAT HISTORY
CREATE OR REPLACE FUNCTION public.careflow_delete_ai_chat_thread(
  p_log_date DATE DEFAULT NULL,
  p_conversation_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_deleted_count INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF p_conversation_id IS NOT NULL THEN
    DELETE FROM public.careflow_ai_daily_logs
    WHERE patient_id = v_uid
      AND conversation_id = p_conversation_id;
  ELSIF p_log_date IS NOT NULL THEN
    DELETE FROM public.careflow_ai_daily_logs
    WHERE patient_id = v_uid
      AND log_date = p_log_date;
  ELSE
    DELETE FROM public.careflow_ai_daily_logs
    WHERE patient_id = v_uid;
  END IF;

  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;

  RETURN jsonb_build_object(
    'success', true,
    'deleted_count', v_deleted_count
  );
END;
$$;

-- 7. RPC: ATOMIC HEALTH CONDITION / MEMORY SAVE (SYNCS PERMANENT MEMORY + CONDITIONS)
CREATE OR REPLACE FUNCTION public.careflow_upsert_patient_health_memory(
  p_category TEXT,
  p_condition_key TEXT,
  p_condition_label TEXT,
  p_severity TEXT DEFAULT NULL,
  p_source TEXT DEFAULT 'chat',
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_cat TEXT := lower(COALESCE(NULLIF(btrim(p_category), ''), 'condition'));
  v_key TEXT := lower(regexp_replace(btrim(COALESCE(p_condition_key, '')), '[^a-zA-Z0-9]+', '_', 'g'));
  v_label TEXT := btrim(COALESCE(p_condition_label, ''));
  v_mem_cat TEXT;
  v_saved public.careflow_patient_health_memory%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF v_key = '' OR v_label = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'condition_key and condition_label required');
  END IF;

  IF v_cat NOT IN ('condition', 'symptom', 'allergy', 'medication', 'report_finding', 'personal', 'lifestyle') THEN
    v_cat := 'condition';
  END IF;

  INSERT INTO public.careflow_patient_health_memory (
    patient_id, category, condition_key, condition_label, severity, source, notes, is_active, last_updated_at
  ) VALUES (
    v_uid, v_cat, v_key, v_label, NULLIF(btrim(COALESCE(p_severity, '')), ''), COALESCE(NULLIF(btrim(p_source), ''), 'chat'), NULLIF(btrim(COALESCE(p_notes, '')), ''), true, now()
  )
  ON CONFLICT (patient_id, condition_key) DO UPDATE SET
    category = EXCLUDED.category,
    condition_label = EXCLUDED.condition_label,
    severity = COALESCE(EXCLUDED.severity, public.careflow_patient_health_memory.severity),
    source = EXCLUDED.source,
    notes = COALESCE(EXCLUDED.notes, public.careflow_patient_health_memory.notes),
    is_active = true,
    last_updated_at = now()
  RETURNING * INTO v_saved;

  -- Mirror into Layer 1 careflow_ai_memory
  v_mem_cat := CASE
    WHEN v_cat IN ('personal', 'allergy', 'condition', 'medication', 'lifestyle') THEN v_cat
    ELSE 'condition'
  END;
  INSERT INTO public.careflow_ai_memory (
    patient_id, category, fact_key, fact_value, updated_at
  ) VALUES (
    v_uid, v_mem_cat, v_key, v_label, now()
  )
  ON CONFLICT (patient_id, fact_key) DO UPDATE SET
    category = EXCLUDED.category,
    fact_value = EXCLUDED.fact_value,
    updated_at = now();

  -- Mirror chronic/clinical condition rows into careflow_patient_conditions when category = 'condition'
  IF v_cat = 'condition' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.careflow_patient_conditions
      WHERE patient_id = v_uid
        AND lower(condition_name) = lower(v_label)
    ) THEN
      INSERT INTO public.careflow_patient_conditions (
        patient_id, condition_name, severity, diagnosed_date, notes, is_active
      ) VALUES (
        v_uid, v_label, NULLIF(btrim(COALESCE(p_severity, '')), ''), CURRENT_DATE, COALESCE(p_notes, 'Saved from CareFlow AI profile memory'), true
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'memory', to_jsonb(v_saved)
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.careflow_edit_ai_chat_message(UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_delete_ai_chat_message(UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_delete_ai_chat_thread(DATE, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.careflow_upsert_patient_health_memory(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated;
