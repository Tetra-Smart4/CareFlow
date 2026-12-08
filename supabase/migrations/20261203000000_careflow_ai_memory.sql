-- ============================================================================
-- CAREFLOW AI: LAYER 1 PERMANENT LIVING HEALTH MEMORY
-- Version: 20261203000000
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.careflow_ai_memory (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category TEXT NOT NULL DEFAULT 'personal'
    CHECK (category IN ('personal', 'allergy', 'condition', 'medication', 'lifestyle')),
  fact_key TEXT NOT NULL,
  fact_value TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_careflow_ai_memory_patient_fact UNIQUE (patient_id, fact_key)
);

CREATE INDEX IF NOT EXISTS idx_careflow_ai_memory_patient_updated
  ON public.careflow_ai_memory (patient_id, updated_at DESC);

ALTER TABLE public.careflow_ai_memory ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated users manage their own AI memory" ON public.careflow_ai_memory;
CREATE POLICY "Authenticated users manage their own AI memory"
  ON public.careflow_ai_memory
  FOR ALL
  TO authenticated
  USING (auth.uid() = patient_id)
  WITH CHECK (auth.uid() = patient_id);

-- Allow doctors with an active, non-revoked consent grant to read patient memory
-- for generating the 30-Second Clinical Brief.
DO $$
BEGIN
  IF to_regclass('public.careflow_doctor_access_grants') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS "Granted doctors can read patient AI memory" ON public.careflow_ai_memory';
    EXECUTE $policy$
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
              AND g.is_revoked = false
              AND (g.expires_at IS NULL OR g.expires_at > now())
          )
        )
    $policy$;
  END IF;
END $$;
