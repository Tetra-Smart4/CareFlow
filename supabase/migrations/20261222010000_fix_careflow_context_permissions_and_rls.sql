-- ============================================================================
-- Fix 42501 permission denied & ensure RLS + schema cache reload for
-- CareFlow AI context retrieval and chat log persistence.
-- ============================================================================

-- 1. Table-level GRANTs for authenticated and service_role
DO $$
BEGIN
  IF to_regclass('public.careflow_scheduled_doses') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE ON TABLE public.careflow_scheduled_doses TO authenticated, service_role;
    ALTER TABLE public.careflow_scheduled_doses ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Patients manage own scheduled doses" ON public.careflow_scheduled_doses;
    CREATE POLICY "Patients manage own scheduled doses"
      ON public.careflow_scheduled_doses
      FOR ALL
      TO authenticated
      USING (patient_id = auth.uid())
      WITH CHECK (patient_id = auth.uid());
  END IF;

  IF to_regclass('public.careflow_patient_medical_history') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE ON TABLE public.careflow_patient_medical_history TO authenticated, service_role;
    ALTER TABLE public.careflow_patient_medical_history ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Patients manage own medical history" ON public.careflow_patient_medical_history;
    CREATE POLICY "Patients manage own medical history"
      ON public.careflow_patient_medical_history
      FOR ALL
      TO authenticated
      USING (patient_id = auth.uid())
      WITH CHECK (patient_id = auth.uid());
  END IF;

  IF to_regclass('public.careflow_medication_adherence') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE ON TABLE public.careflow_medication_adherence TO authenticated, service_role;
    ALTER TABLE public.careflow_medication_adherence ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Patients manage own medication adherence" ON public.careflow_medication_adherence;
    CREATE POLICY "Patients manage own medication adherence"
      ON public.careflow_medication_adherence
      FOR ALL
      TO authenticated
      USING (patient_id = auth.uid())
      WITH CHECK (patient_id = auth.uid());
  END IF;

  IF to_regclass('public.careflow_ai_daily_logs') IS NOT NULL THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.careflow_ai_daily_logs TO authenticated, service_role;
    ALTER TABLE public.careflow_ai_daily_logs ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Patients manage own AI daily logs" ON public.careflow_ai_daily_logs;
    CREATE POLICY "Patients manage own AI daily logs"
      ON public.careflow_ai_daily_logs
      FOR ALL
      TO authenticated
      USING (patient_id = auth.uid())
      WITH CHECK (patient_id = auth.uid());
  END IF;
END $$;

-- Reload PostgREST schema cache
NOTIFY pgrst, 'reload schema';
