-- ============================================================================
-- CAREFLOW MIGRATION: Platform Control Panel Governance & Strict Approval Gate
-- Version: 20261209000000
-- Strictly additive & idempotent (zero destructive data loss).
-- ============================================================================

-- 1. ADD APPROVAL GOVERNANCE COLUMNS TO public.doctors
ALTER TABLE IF EXISTS public.doctors
  ADD COLUMN IF NOT EXISTS approval_status TEXT DEFAULT 'pending_admin',
  ADD COLUMN IF NOT EXISTS rejection_reason TEXT,
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL;

-- Safely enforce check constraint on doctors.approval_status
DO $$
DECLARE
  v_con_name text;
BEGIN
  FOR v_con_name IN (
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.doctors'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%approval_status%'
  ) LOOP
    EXECUTE 'ALTER TABLE public.doctors DROP CONSTRAINT ' || quote_ident(v_con_name);
  END LOOP;
END $$;

ALTER TABLE public.doctors
  ADD CONSTRAINT chk_doctors_approval_status
  CHECK (approval_status IN ('pending', 'pending_admin', 'approved', 'active', 'rejected', 'suspended'));

-- Preserve existing already-active doctors while defaulting all new doctors to pending_admin
UPDATE public.doctors d
SET approval_status = 'approved',
    approved_at = COALESCE(d.approved_at, now())
WHERE d.approval_status IS NULL
   OR (
     d.approval_status IN ('pending', 'pending_admin')
     AND EXISTS (
       SELECT 1 FROM public.clinic_doctors cd
       WHERE cd.doctor_id = d.id
         AND cd.active = true
         AND cd.status IN ('active', 'approved')
     )
   );

ALTER TABLE public.doctors
  ALTER COLUMN approval_status SET DEFAULT 'pending_admin';

-- 2. EXTEND clinic_doctors.status CONSTRAINT FOR PLATFORM ADMIN APPROVALS
DO $$
DECLARE
  v_con_name text;
BEGIN
  FOR v_con_name IN (
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.clinic_doctors'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%status%'
  ) LOOP
    EXECUTE 'ALTER TABLE public.clinic_doctors DROP CONSTRAINT ' || quote_ident(v_con_name);
  END LOOP;
END $$;

ALTER TABLE public.clinic_doctors
  ADD CONSTRAINT chk_clinic_doctors_status
  CHECK (status IN (
    'invited',
    'pending',
    'pending_admin',
    'pending_activation',
    'active',
    'approved',
    'inactive',
    'rejected',
    'suspended',
    'removed'
  ));

ALTER TABLE public.clinic_doctors
  ALTER COLUMN status SET DEFAULT 'pending_admin',
  ALTER COLUMN active SET DEFAULT false;

-- 3. LOCK DOWN SELF-APPROVAL & STATUS MODIFICATION VIA TRIGGERS
CREATE OR REPLACE FUNCTION public.careflow_is_platform_admin(
  p_user_id UUID DEFAULT auth.uid()
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = COALESCE(p_user_id, auth.uid())
      AND lower(COALESCE(p.role, '')) = 'platform_admin'
  );
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_is_platform_admin(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_is_platform_admin(UUID) TO authenticated, service_role;

-- Update profiles security trigger: remove doctor self-activation; only platform_admin or service_role changes role/status
CREATE OR REPLACE FUNCTION public.careflow_secure_profile_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role' OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Unauthorized: Only Platform Admin can modify account roles.';
    END IF;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Unauthorized: Only Platform Admin can modify account approval/suspension status.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_profile_update ON public.profiles;
CREATE TRIGGER tr_secure_profile_update
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_profile_update();

-- Lock down clinics.status on UPDATE (ensure platform_admin ONLY, never role='admin' self-escalation)
CREATE OR REPLACE FUNCTION public.careflow_secure_clinic_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role' OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status
     OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
     OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Unauthorized: Only Platform Admin can change clinic approval or suspension status.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_clinic_update ON public.clinics;
CREATE TRIGGER tr_secure_clinic_update
  BEFORE UPDATE ON public.clinics
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_clinic_update();

-- Lock down doctors approval_status on INSERT/UPDATE
CREATE OR REPLACE FUNCTION public.careflow_secure_doctor_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role' OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      NEW.approval_status := 'pending_admin';
      NEW.approved_at := NULL;
      NEW.approved_by := NULL;
      NEW.is_available := false;
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
     OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
     OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
     OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason
     OR NEW.doctor_id IS DISTINCT FROM OLD.doctor_id THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Unauthorized: Only Platform Admin can approve, reject, or modify doctor approval status.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_doctor_mutation ON public.doctors;
CREATE TRIGGER tr_secure_doctor_mutation
  BEFORE INSERT OR UPDATE ON public.doctors
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_doctor_mutation();

-- Lock down clinic_doctors status/active/assignment on INSERT/UPDATE
CREATE OR REPLACE FUNCTION public.careflow_secure_clinic_doctor_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role' OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      NEW.active := false;
      NEW.status := 'pending_admin';
      NEW.activated_at := NULL;
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status
     OR NEW.active IS DISTINCT FROM OLD.active
     OR NEW.clinic_id IS DISTINCT FROM OLD.clinic_id
     OR NEW.doctor_id IS DISTINCT FROM OLD.doctor_id THEN
    IF NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Unauthorized: Only Platform Admin can approve, suspend, or reassign clinic-doctor links.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_clinic_doctor_mutation ON public.clinic_doctors;
CREATE TRIGGER tr_secure_clinic_doctor_mutation
  BEFORE INSERT OR UPDATE ON public.clinic_doctors
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_clinic_doctor_mutation();

-- 4. LOCK DOWN DOCTOR/CLINIC LIFECYCLE RPCs TO PLATFORM ADMIN ONLY
CREATE OR REPLACE FUNCTION public.careflow_activate_doctor_account(
  p_doctor_id UUID DEFAULT auth.uid()
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() != 'service_role' AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only Platform Admin can approve and activate doctor accounts.';
  END IF;

  UPDATE public.profiles
  SET status = 'active'
  WHERE id = p_doctor_id AND role = 'doctor';

  UPDATE public.doctors
  SET approval_status = 'approved',
      approved_at = now(),
      approved_by = auth.uid(),
      rejection_reason = NULL,
      is_available = true
  WHERE id = p_doctor_id;

  UPDATE public.clinic_doctors
  SET status = 'active',
      active = true,
      activated_at = COALESCE(activated_at, now()),
      deactivated_at = NULL
  WHERE doctor_id = p_doctor_id
    AND status IN ('invited', 'pending', 'pending_admin', 'pending_activation', 'inactive', 'suspended');

  RETURN jsonb_build_object('success', true, 'status', 'approved');
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_activate_doctor_account(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_activate_doctor_account(UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.careflow_deactivate_clinic_doctor(
  p_doctor_id UUID,
  p_clinic_id UUID,
  p_cancel_upcoming BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() != 'service_role' AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only Platform Admin can suspend or deactivate clinic doctors.';
  END IF;

  UPDATE public.clinic_doctors
  SET active = false,
      status = 'suspended',
      is_available = false,
      deactivated_at = now()
  WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id;

  IF p_cancel_upcoming THEN
    UPDATE public.careflow_appointments
    SET status = 'cancelled'
    WHERE clinic_id = p_clinic_id
      AND doctor_id = p_doctor_id
      AND appointment_date >= CURRENT_DATE
      AND status IN ('confirmed', 'waiting');
  END IF;

  RETURN jsonb_build_object('success', true, 'status', 'suspended');
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_reactivate_clinic_doctor(
  p_doctor_id UUID,
  p_clinic_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() != 'service_role' AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only Platform Admin can reactivate doctors.';
  END IF;

  UPDATE public.profiles
  SET status = 'active'
  WHERE id = p_doctor_id AND role = 'doctor';

  UPDATE public.doctors
  SET approval_status = 'approved',
      approved_at = COALESCE(approved_at, now()),
      approved_by = COALESCE(approved_by, auth.uid()),
      rejection_reason = NULL
  WHERE id = p_doctor_id;

  UPDATE public.clinic_doctors
  SET active = true,
      status = 'active',
      deactivated_at = NULL,
      activated_at = COALESCE(activated_at, now())
  WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id;

  RETURN jsonb_build_object('success', true, 'status', 'active');
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_remove_clinic_doctor(
  p_doctor_id UUID,
  p_clinic_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() != 'service_role' AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only Platform Admin can remove clinic-doctor links.';
  END IF;

  UPDATE public.clinic_doctors
  SET active = false,
      status = 'removed',
      is_available = false,
      deactivated_at = now()
  WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id;

  RETURN jsonb_build_object('success', true, 'status', 'removed');
END;
$$;

-- 5. PLATFORM ADMIN RLS POLICIES ACROSS CORE TABLES
DROP POLICY IF EXISTS "Platform admins manage profiles" ON public.profiles;
CREATE POLICY "Platform admins manage profiles"
  ON public.profiles FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Platform admins manage clinics" ON public.clinics;
CREATE POLICY "Platform admins manage clinics"
  ON public.clinics FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Platform admins manage doctors" ON public.doctors;
CREATE POLICY "Platform admins manage doctors"
  ON public.doctors FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Platform admins manage clinic doctors" ON public.clinic_doctors;
CREATE POLICY "Platform admins manage clinic doctors"
  ON public.clinic_doctors FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Platform admins manage patients" ON public.patients;
CREATE POLICY "Platform admins manage patients"
  ON public.patients FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

-- 6. ENSURE SERVICE ROLE / AUTH ADMIN CASCADING USER DELETION PASSES RETENTION TRIGGERS
CREATE OR REPLACE FUNCTION public.careflow_prevent_clinical_record_deletion()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role'
     OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin')
     OR current_setting('careflow.admin_delete_bypass', true) = 'true' THEN
    RETURN OLD;
  END IF;

  IF public.careflow_is_platform_admin(auth.uid()) THEN
    INSERT INTO public.careflow_audit_logs (actor_id, action, resource_type, resource_id, metadata)
    VALUES (auth.uid(), 'ADMIN_DELETE', TG_TABLE_NAME, OLD.id::TEXT, jsonb_build_object('reason', 'Platform admin deletion'));
    RETURN OLD;
  END IF;

  RAISE EXCEPTION 'Operation blocked: Clinical health records cannot be deleted directly.';
END;
$$;
