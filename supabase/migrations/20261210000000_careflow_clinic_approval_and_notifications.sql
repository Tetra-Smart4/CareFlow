-- ============================================================================
-- CAREFLOW MIGRATION: Clinic Registration, Approval Columns, RLS & Notifications
-- Version: 20261210000000
-- Strictly additive & idempotent (zero destructive changes, zero data loss).
-- ============================================================================

-- 1. ADD MISSING CLINIC APPROVAL & REGISTRATION COLUMNS ON public.clinics
ALTER TABLE IF EXISTS public.clinics
  ADD COLUMN IF NOT EXISTS owner_id UUID REFERENCES auth.users(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS contact_person TEXT,
  ADD COLUMN IF NOT EXISTS registration_number TEXT,
  ADD COLUMN IF NOT EXISTS specialties TEXT,
  ADD COLUMN IF NOT EXISTS is_approved BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

ALTER TABLE IF EXISTS public.clinics
  ALTER COLUMN status SET DEFAULT 'pending',
  ALTER COLUMN is_approved SET DEFAULT false;

-- Backfill ownership and approval flags cleanly for existing rows
UPDATE public.clinics
SET owner_id = COALESCE(owner_id, id),
    user_id = COALESCE(user_id, id),
    is_approved = CASE
      WHEN lower(COALESCE(status, 'pending')) = 'approved' THEN true
      ELSE false
    END
WHERE owner_id IS NULL OR user_id IS NULL OR is_approved IS NULL;

CREATE INDEX IF NOT EXISTS idx_clinics_pending_approval
  ON public.clinics (status, is_approved);

-- 2. ENSURE RLS POLICIES ALLOW SELF-REGISTRATION INSERT & FULL PLATFORM ADMIN CONTROL
ALTER TABLE IF EXISTS public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.clinics ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.careflow_notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
CREATE POLICY "Users can insert their own profile"
  ON public.profiles FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "Platform admins manage profiles" ON public.profiles;
CREATE POLICY "Platform admins manage profiles"
  ON public.profiles FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Clinic can insert own clinic record" ON public.clinics;
CREATE POLICY "Clinic can insert own clinic record"
  ON public.clinics FOR INSERT
  TO authenticated
  WITH CHECK (
    auth.uid() = id
    OR auth.uid() = owner_id
    OR auth.uid() = user_id
  );

DROP POLICY IF EXISTS "Platform admins manage clinics" ON public.clinics;
CREATE POLICY "Platform admins manage clinics"
  ON public.clinics FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Platform admins manage notifications" ON public.careflow_notifications;
CREATE POLICY "Platform admins manage notifications"
  ON public.careflow_notifications FOR ALL
  TO authenticated
  USING (public.careflow_is_platform_admin(auth.uid()))
  WITH CHECK (public.careflow_is_platform_admin(auth.uid()));

-- 3. HARDEN PROFILE & CLINIC INSERT/UPDATE TRIGGERS (NO SELF-ESCALATION, SYNC is_approved)
CREATE OR REPLACE FUNCTION public.careflow_secure_profile_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role'
     OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin')
     OR public.careflow_is_platform_admin(auth.uid()) THEN
    RETURN NEW;
  END IF;

  -- Never allow self-registration as platform_admin or doctor
  IF lower(COALESCE(NEW.role, 'patient')) IN ('platform_admin', 'doctor') THEN
    NEW.role := 'patient';
  END IF;

  IF lower(COALESCE(NEW.role, 'patient')) IN ('clinic', 'admin') THEN
    NEW.role := 'clinic';
    NEW.status := 'pending';
  ELSE
    NEW.status := 'active';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_profile_insert ON public.profiles;
CREATE TRIGGER tr_secure_profile_insert
  BEFORE INSERT ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_profile_insert();

CREATE OR REPLACE FUNCTION public.careflow_secure_clinic_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  NEW.owner_id := COALESCE(NEW.owner_id, NEW.id, auth.uid());
  NEW.user_id := COALESCE(NEW.user_id, NEW.id, auth.uid());

  IF auth.role() = 'service_role'
     OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin')
     OR public.careflow_is_platform_admin(auth.uid()) THEN
    NEW.is_approved := COALESCE(NEW.is_approved, lower(COALESCE(NEW.status, 'pending')) = 'approved');
    RETURN NEW;
  END IF;

  NEW.status := 'pending';
  NEW.is_approved := false;
  NEW.approved_at := NULL;
  NEW.rejection_reason := NULL;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_clinic_insert ON public.clinics;
CREATE TRIGGER tr_secure_clinic_insert
  BEFORE INSERT ON public.clinics
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_clinic_insert();

CREATE OR REPLACE FUNCTION public.careflow_secure_clinic_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'service_role'
     OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin')
     OR public.careflow_is_platform_admin(auth.uid()) THEN
    IF NEW.status IS DISTINCT FROM OLD.status THEN
      NEW.is_approved := (lower(COALESCE(NEW.status, '')) = 'approved');
    ELSIF NEW.is_approved IS DISTINCT FROM OLD.is_approved THEN
      NEW.status := CASE WHEN NEW.is_approved THEN 'approved' ELSE 'pending' END;
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status
     OR NEW.is_approved IS DISTINCT FROM OLD.is_approved
     OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
     OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason THEN
    RAISE EXCEPTION 'Unauthorized: Only Platform Admin can change clinic approval or suspension status.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_secure_clinic_update ON public.clinics;
CREATE TRIGGER tr_secure_clinic_update
  BEFORE UPDATE ON public.clinics
  FOR EACH ROW EXECUTE FUNCTION public.careflow_secure_clinic_update();

-- 4. SYNC APPROVAL / REJECTION / SUSPENSION RPCs TO UPDATE BOTH clinics & profiles + NOTIFICATIONS
CREATE OR REPLACE FUNCTION public.careflow_admin_approve_clinic(p_clinic_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() != 'service_role' AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only platform administrators can approve clinics.';
  END IF;

  UPDATE public.clinics
  SET status = 'approved',
      is_approved = true,
      approved_at = now(),
      rejection_reason = NULL
  WHERE id = p_clinic_id OR owner_id = p_clinic_id OR user_id = p_clinic_id;

  UPDATE public.profiles
  SET status = 'approved'
  WHERE id = p_clinic_id;

  UPDATE public.careflow_notifications
  SET is_read = true
  WHERE reference_id = p_clinic_id AND type = 'clinic_registration';

  INSERT INTO public.careflow_notifications (user_id, title, body, message, type, reference_id, is_read)
  VALUES (
    p_clinic_id,
    'Clinic Approved',
    'Your clinic registration has been approved by Platform Administration.',
    'Your clinic registration has been approved by Platform Administration.',
    'system',
    p_clinic_id,
    false
  );

  RETURN jsonb_build_object('success', true, 'status', 'approved', 'is_approved', true);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_admin_approve_clinic(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_admin_approve_clinic(UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.careflow_admin_reject_clinic(p_clinic_id UUID, p_reason TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_reason TEXT := COALESCE(NULLIF(trim(p_reason), ''), 'Clinic registration rejected by Platform Administration.');
BEGIN
  IF auth.role() != 'service_role' AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only platform administrators can reject clinics.';
  END IF;

  UPDATE public.clinics
  SET status = 'rejected',
      is_approved = false,
      rejection_reason = v_reason
  WHERE id = p_clinic_id OR owner_id = p_clinic_id OR user_id = p_clinic_id;

  UPDATE public.profiles
  SET status = 'rejected'
  WHERE id = p_clinic_id;

  UPDATE public.careflow_notifications
  SET is_read = true
  WHERE reference_id = p_clinic_id AND type = 'clinic_registration';

  INSERT INTO public.careflow_notifications (user_id, title, body, message, type, reference_id, is_read)
  VALUES (
    p_clinic_id,
    'Clinic Registration Rejected',
    v_reason,
    v_reason,
    'system',
    p_clinic_id,
    false
  );

  RETURN jsonb_build_object('success', true, 'status', 'rejected', 'is_approved', false, 'reason', v_reason);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_admin_reject_clinic(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_admin_reject_clinic(UUID, TEXT) TO authenticated, service_role;

-- 5. AUTO-PROVISION PROFILES & PENDING CLINICS IMMEDIATELY ON auth.users SIGNUP
--    (Works even when Supabase Email Confirmation returns session = null)
CREATE OR REPLACE FUNCTION public.careflow_handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_meta JSONB := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
  v_role TEXT := lower(trim(COALESCE(v_meta->>'role', '')));
  v_full_name TEXT := NULLIF(trim(COALESCE(v_meta->>'full_name', v_meta->>'name', '')), '');
  v_clinic_name TEXT := NULLIF(trim(COALESCE(v_meta->>'clinic_name', '')), '');
  v_phone TEXT := NULLIF(trim(COALESCE(v_meta->>'phone', '')), '');
  v_city TEXT := NULLIF(trim(COALESCE(v_meta->>'city', '')), '');
  v_address TEXT := NULLIF(trim(COALESCE(v_meta->>'address', v_city, '')), '');
  v_license TEXT := NULLIF(trim(COALESCE(v_meta->>'registration_number', v_meta->>'license_number', '')), '');
  v_specialties TEXT := NULLIF(trim(COALESCE(v_meta->>'specialties', '')), '');
  v_contact_person TEXT := COALESCE(NULLIF(trim(COALESCE(v_meta->>'contact_person', '')), ''), v_full_name, 'Clinic Administrator');
  v_lat DOUBLE PRECISION := NULL;
  v_lng DOUBLE PRECISION := NULL;
BEGIN
  IF (v_meta ? 'latitude') AND NULLIF(trim(v_meta->>'latitude'), '') IS NOT NULL THEN
    BEGIN
      v_lat := (v_meta->>'latitude')::DOUBLE PRECISION;
    EXCEPTION WHEN OTHERS THEN
      v_lat := NULL;
    END;
  END IF;

  IF (v_meta ? 'longitude') AND NULLIF(trim(v_meta->>'longitude'), '') IS NOT NULL THEN
    BEGIN
      v_lng := (v_meta->>'longitude')::DOUBLE PRECISION;
    EXCEPTION WHEN OTHERS THEN
      v_lng := NULL;
    END;
  END IF;

  IF v_role IN ('clinic', 'admin') THEN
    INSERT INTO public.profiles (id, full_name, email, role, clinic_name, phone, city, status)
    VALUES (
      NEW.id,
      COALESCE(v_full_name, v_contact_person),
      lower(trim(COALESCE(NEW.email, ''))),
      'clinic',
      COALESCE(v_clinic_name, v_full_name, 'CareFlow Clinic'),
      v_phone,
      v_city,
      'pending'
    )
    ON CONFLICT (id) DO UPDATE SET
      full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
      email = COALESCE(NULLIF(EXCLUDED.email, ''), public.profiles.email),
      clinic_name = COALESCE(EXCLUDED.clinic_name, public.profiles.clinic_name),
      phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
      city = COALESCE(EXCLUDED.city, public.profiles.city);

    INSERT INTO public.clinics (
      id, owner_id, user_id, name, contact_person, email, phone,
      registration_number, specialties, city, address, latitude, longitude,
      status, is_approved
    )
    VALUES (
      NEW.id, NEW.id, NEW.id,
      COALESCE(v_clinic_name, v_full_name, 'CareFlow Clinic'),
      v_contact_person,
      lower(trim(COALESCE(NEW.email, ''))),
      v_phone,
      v_license,
      v_specialties,
      v_city,
      v_address,
      v_lat,
      v_lng,
      'pending',
      false
    )
    ON CONFLICT (id) DO UPDATE SET
      owner_id = COALESCE(public.clinics.owner_id, EXCLUDED.owner_id),
      user_id = COALESCE(public.clinics.user_id, EXCLUDED.user_id),
      name = COALESCE(NULLIF(EXCLUDED.name, ''), public.clinics.name),
      contact_person = COALESCE(EXCLUDED.contact_person, public.clinics.contact_person),
      email = COALESCE(NULLIF(EXCLUDED.email, ''), public.clinics.email),
      phone = COALESCE(EXCLUDED.phone, public.clinics.phone),
      registration_number = COALESCE(EXCLUDED.registration_number, public.clinics.registration_number),
      specialties = COALESCE(EXCLUDED.specialties, public.clinics.specialties),
      city = COALESCE(EXCLUDED.city, public.clinics.city),
      address = COALESCE(EXCLUDED.address, public.clinics.address),
      latitude = COALESCE(EXCLUDED.latitude, public.clinics.latitude),
      longitude = COALESCE(EXCLUDED.longitude, public.clinics.longitude);
  ELSIF v_role = 'patient' THEN
    INSERT INTO public.profiles (id, full_name, email, role, phone, city, status)
    VALUES (
      NEW.id,
      COALESCE(v_full_name, 'Patient'),
      lower(trim(COALESCE(NEW.email, ''))),
      'patient',
      v_phone,
      v_city,
      'active'
    )
    ON CONFLICT (id) DO UPDATE SET
      full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
      email = COALESCE(NULLIF(EXCLUDED.email, ''), public.profiles.email),
      phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
      city = COALESCE(EXCLUDED.city, public.profiles.city);

    INSERT INTO public.patients (id)
    VALUES (NEW.id)
    ON CONFLICT (id) DO NOTHING;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_careflow_on_auth_user_created ON auth.users;
CREATE TRIGGER tr_careflow_on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.careflow_handle_new_auth_user();

-- 6. NOTIFY ALL PLATFORM ADMINS AUTOMATICALLY WHENEVER A PENDING CLINIC IS CREATED
CREATE OR REPLACE FUNCTION public.careflow_notify_admin_new_clinic()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin RECORD;
  v_title TEXT := 'New Clinic Registration Request';
  v_body TEXT;
BEGIN
  IF lower(COALESCE(NEW.status, 'pending')) = 'pending' AND COALESCE(NEW.is_approved, false) = false THEN
    v_body := COALESCE(NULLIF(trim(NEW.name), ''), 'A clinic')
      || CASE WHEN NULLIF(trim(NEW.city), '') IS NOT NULL THEN ' (' || trim(NEW.city) || ')' ELSE '' END
      || ' registered and awaits your approval.';

    FOR v_admin IN (
      SELECT id FROM public.profiles
      WHERE lower(COALESCE(role, '')) = 'platform_admin'
    ) LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.careflow_notifications n
        WHERE n.user_id = v_admin.id
          AND n.reference_id = NEW.id
          AND n.type = 'clinic_registration'
      ) THEN
        INSERT INTO public.careflow_notifications (
          user_id, title, body, message, type, reference_id, is_read
        ) VALUES (
          v_admin.id, v_title, v_body, v_body, 'clinic_registration', NEW.id, false
        );
      END IF;
    END LOOP;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_careflow_notify_admin_new_clinic ON public.clinics;
CREATE TRIGGER tr_careflow_notify_admin_new_clinic
  AFTER INSERT ON public.clinics
  FOR EACH ROW EXECUTE FUNCTION public.careflow_notify_admin_new_clinic();

CREATE OR REPLACE FUNCTION public.careflow_notify_pending_clinic(p_clinic_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clinic RECORD;
  v_admin RECORD;
  v_title TEXT := 'New Clinic Registration Request';
  v_body TEXT;
BEGIN
  IF auth.role() != 'service_role' AND auth.uid() IS DISTINCT FROM p_clinic_id AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Cannot notify on behalf of another clinic.';
  END IF;

  SELECT id, name, city, status, is_approved INTO v_clinic
  FROM public.clinics
  WHERE id = p_clinic_id OR owner_id = p_clinic_id OR user_id = p_clinic_id
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Clinic record not found.');
  END IF;

  IF lower(COALESCE(v_clinic.status, 'pending')) = 'pending' AND COALESCE(v_clinic.is_approved, false) = false THEN
    v_body := COALESCE(NULLIF(trim(v_clinic.name), ''), 'A clinic')
      || CASE WHEN NULLIF(trim(v_clinic.city), '') IS NOT NULL THEN ' (' || trim(v_clinic.city) || ')' ELSE '' END
      || ' registered and awaits your approval.';

    FOR v_admin IN (
      SELECT id FROM public.profiles
      WHERE lower(COALESCE(role, '')) = 'platform_admin'
    ) LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.careflow_notifications n
        WHERE n.user_id = v_admin.id
          AND n.reference_id = v_clinic.id
          AND n.type = 'clinic_registration'
      ) THEN
        INSERT INTO public.careflow_notifications (
          user_id, title, body, message, type, reference_id, is_read
        ) VALUES (
          v_admin.id, v_title, v_body, v_body, 'clinic_registration', v_clinic.id, false
        );
      END IF;
    END LOOP;
  END IF;

  RETURN jsonb_build_object('success', true);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_notify_pending_clinic(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_notify_pending_clinic(UUID) TO authenticated, service_role;

-- 7. REALTIME SUPPORT FOR clinics TABLE
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.clinics;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
