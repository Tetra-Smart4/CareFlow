-- ============================================================================
-- CAREFLOW MIGRATION: Clinic-to-Patient Notifications & Portal Sync Hardening
-- Version: 20261211000000
-- Strictly additive & idempotent (zero destructive changes, zero data loss).
-- ============================================================================

-- 1. Ensure careflow_prescriptions has optional medicines JSONB array for rich display
ALTER TABLE IF EXISTS public.careflow_prescriptions
  ADD COLUMN IF NOT EXISTS medicines JSONB DEFAULT '[]'::jsonb;

-- 2. Allow approved clinics and doctors to insert patient notifications
ALTER TABLE IF EXISTS public.careflow_notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Clinics and doctors can notify patients" ON public.careflow_notifications;
CREATE POLICY "Clinics and doctors can notify patients"
  ON public.careflow_notifications
  FOR INSERT
  TO authenticated
  WITH CHECK (
    user_id = auth.uid()
    OR public.careflow_is_approved_clinic(auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.profiles caller
      WHERE caller.id = auth.uid()
        AND lower(COALESCE(caller.role, '')) IN ('clinic', 'admin', 'doctor', 'staff', 'platform_admin')
    )
  );

-- 3. Reliable SECURITY DEFINER RPC for clinic/doctor notifications to patient
CREATE OR REPLACE FUNCTION public.careflow_clinic_notify_patient(
  p_patient_id UUID,
  p_title TEXT,
  p_body TEXT,
  p_type TEXT DEFAULT 'report',
  p_reference_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_notif_id UUID;
  v_clean_title TEXT := COALESCE(NULLIF(trim(p_title), ''), 'Clinic Update');
  v_clean_body TEXT := COALESCE(NULLIF(trim(p_body), ''), 'Your clinic has updated your CareFlow health record.');
BEGIN
  IF v_caller IS NULL AND auth.role() != 'service_role' THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  IF auth.role() = 'authenticated' THEN
    IF v_caller != p_patient_id AND NOT EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = v_caller
        AND lower(COALESCE(p.role, '')) IN ('clinic', 'admin', 'doctor', 'staff', 'platform_admin')
    ) THEN
      RAISE EXCEPTION 'Unauthorized: Only clinic staff, doctors, or admins can notify patients.';
    END IF;
  END IF;

  INSERT INTO public.careflow_notifications (
    user_id,
    title,
    body,
    message,
    type,
    reference_id,
    is_read,
    created_at
  ) VALUES (
    p_patient_id,
    v_clean_title,
    v_clean_body,
    v_clean_body,
    COALESCE(NULLIF(trim(p_type), ''), 'general'),
    p_reference_id,
    false,
    now()
  )
  RETURNING id INTO v_notif_id;

  RETURN jsonb_build_object(
    'success', true,
    'notification_id', v_notif_id,
    'patient_id', p_patient_id
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_clinic_notify_patient(UUID, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_clinic_notify_patient(UUID, TEXT, TEXT, TEXT, UUID) TO authenticated, service_role;
