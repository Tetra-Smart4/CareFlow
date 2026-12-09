-- ============================================================================
-- CAREFLOW MIGRATION: Fix Auth Signup Trigger & Clinic Registration Schema
-- Version: 20261210000001
-- Fixes "Database error saving new user" during Clinic & Patient auth.signUp():
--   1. Adds a safe DEFAULT and BEFORE INSERT fallback for public.clinics.clinic_id
--      (NOT NULL + UNIQUE constraint previously lacked a default/value in signup trigger).
--   2. Removes conflicting legacy trigger on_auth_user_created on auth.users so
--      tr_careflow_on_auth_user_created is the single authoritative signup trigger.
--   3. Preserves tetrasmart4@gmail.com (platform_admin) and create-doctor Edge Function flow.
--   4. Guards secondary notification inserts so notification errors cannot abort signup.
-- ============================================================================

-- 1. Ensure public.clinics.clinic_id always has a safe unique default
ALTER TABLE IF EXISTS public.clinics
  ALTER COLUMN clinic_id SET DEFAULT ('CLN-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)));

-- 2. Drop legacy duplicate auth.users trigger (it clashed with tr_careflow_on_auth_user_created
--    and coerced created doctors to 'patient' before create-doctor inserted their profile)
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;

-- 3. Update BEFORE INSERT trigger on public.clinics to populate clinic_id + ownership safely
CREATE OR REPLACE FUNCTION public.careflow_secure_clinic_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.id := COALESCE(NEW.id, auth.uid(), gen_random_uuid());
  NEW.owner_id := COALESCE(NEW.owner_id, NEW.id, auth.uid());
  NEW.user_id := COALESCE(NEW.user_id, NEW.id, auth.uid());
  NEW.clinic_id := COALESCE(
    NULLIF(trim(NEW.clinic_id), ''),
    'CLN-' || upper(substr(replace(NEW.id::text, '-', ''), 1, 8))
  );

  IF auth.role() = 'service_role'
     OR current_user IN ('postgres', 'supabase_auth_admin', 'supabase_admin')
     OR public.careflow_is_platform_admin(auth.uid()) THEN
    NEW.status := COALESCE(NULLIF(trim(NEW.status), ''), 'pending');
    NEW.is_approved := COALESCE(NEW.is_approved, lower(NEW.status) = 'approved');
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

-- 4. Replace auth.users signup trigger function cleanly with exact schema-matched columns
--    and safe fallback isolation so auth.signUp() never fails with unexpected_failure.
CREATE OR REPLACE FUNCTION public.careflow_handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_meta JSONB := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
  v_raw_role TEXT := lower(trim(COALESCE(v_meta->>'role', '')));
  v_role TEXT := CASE
    WHEN v_raw_role IN ('clinic', 'admin') THEN 'clinic'
    WHEN v_raw_role = 'doctor' THEN 'doctor'
    ELSE 'patient'
  END;
  v_email TEXT := NULLIF(lower(trim(COALESCE(NEW.email, ''))), '');
  v_full_name TEXT := NULLIF(trim(COALESCE(v_meta->>'full_name', v_meta->>'name', '')), '');
  v_clinic_name TEXT := NULLIF(trim(COALESCE(v_meta->>'clinic_name', '')), '');
  v_phone TEXT := NULLIF(trim(COALESCE(v_meta->>'phone', '')), '');
  v_city TEXT := NULLIF(trim(COALESCE(v_meta->>'city', '')), '');
  v_address TEXT := COALESCE(NULLIF(trim(COALESCE(v_meta->>'address', '')), ''), v_city);
  v_license TEXT := NULLIF(trim(COALESCE(v_meta->>'registration_number', v_meta->>'license_number', '')), '');
  v_specialties TEXT := NULLIF(trim(COALESCE(v_meta->>'specialties', '')), '');
  v_clinic_type TEXT := NULLIF(trim(COALESCE(v_meta->>'clinic_type', '')), '');
  v_description TEXT := NULLIF(trim(COALESCE(v_meta->>'description', '')), '');
  v_contact_person TEXT := COALESCE(
    NULLIF(trim(COALESCE(v_meta->>'contact_person', '')), ''),
    v_full_name,
    'Clinic Administrator'
  );
  v_clinic_code TEXT := 'CLN-' || upper(substr(replace(NEW.id::text, '-', ''), 1, 8));
  v_lat DOUBLE PRECISION := NULL;
  v_lng DOUBLE PRECISION := NULL;
BEGIN
  -- Doctors are created explicitly by the clinic-side create-doctor Edge Function.
  IF v_role = 'doctor' THEN
    RETURN NEW;
  END IF;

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

  IF v_role = 'clinic' THEN
    INSERT INTO public.profiles (
      id, full_name, email, role, clinic_name, phone, city, address, registration_number, status
    )
    VALUES (
      NEW.id,
      COALESCE(v_full_name, v_contact_person),
      v_email,
      'clinic',
      COALESCE(v_clinic_name, v_full_name, 'CareFlow Clinic'),
      v_phone,
      v_city,
      v_address,
      v_license,
      'pending'
    )
    ON CONFLICT (id) DO UPDATE SET
      full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
      email = COALESCE(EXCLUDED.email, public.profiles.email),
      clinic_name = COALESCE(EXCLUDED.clinic_name, public.profiles.clinic_name),
      phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
      city = COALESCE(EXCLUDED.city, public.profiles.city),
      address = COALESCE(EXCLUDED.address, public.profiles.address),
      registration_number = COALESCE(EXCLUDED.registration_number, public.profiles.registration_number);

    BEGIN
      INSERT INTO public.clinics (
        id, clinic_id, owner_id, user_id, name, contact_person, email, phone,
        registration_number, specialties, clinic_type, description,
        city, address, latitude, longitude, status, is_approved
      )
      VALUES (
        NEW.id,
        v_clinic_code,
        NEW.id,
        NEW.id,
        COALESCE(v_clinic_name, v_full_name, 'CareFlow Clinic'),
        v_contact_person,
        v_email,
        v_phone,
        v_license,
        v_specialties,
        v_clinic_type,
        v_description,
        v_city,
        v_address,
        v_lat,
        v_lng,
        'pending',
        false
      )
      ON CONFLICT (id) DO UPDATE SET
        clinic_id = COALESCE(NULLIF(trim(public.clinics.clinic_id), ''), EXCLUDED.clinic_id),
        owner_id = COALESCE(public.clinics.owner_id, EXCLUDED.owner_id),
        user_id = COALESCE(public.clinics.user_id, EXCLUDED.user_id),
        name = COALESCE(NULLIF(EXCLUDED.name, ''), public.clinics.name),
        contact_person = COALESCE(EXCLUDED.contact_person, public.clinics.contact_person),
        email = COALESCE(EXCLUDED.email, public.clinics.email),
        phone = COALESCE(EXCLUDED.phone, public.clinics.phone),
        registration_number = COALESCE(EXCLUDED.registration_number, public.clinics.registration_number),
        specialties = COALESCE(EXCLUDED.specialties, public.clinics.specialties),
        clinic_type = COALESCE(EXCLUDED.clinic_type, public.clinics.clinic_type),
        description = COALESCE(EXCLUDED.description, public.clinics.description),
        city = COALESCE(EXCLUDED.city, public.clinics.city),
        address = COALESCE(EXCLUDED.address, public.clinics.address),
        latitude = COALESCE(EXCLUDED.latitude, public.clinics.latitude),
        longitude = COALESCE(EXCLUDED.longitude, public.clinics.longitude);
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'careflow_handle_new_auth_user clinic full insert fallback for %: %', NEW.id, SQLERRM;
      BEGIN
        INSERT INTO public.clinics (
          id, clinic_id, owner_id, user_id, name, email, status, is_approved
        )
        VALUES (
          NEW.id,
          v_clinic_code,
          NEW.id,
          NEW.id,
          COALESCE(v_clinic_name, v_full_name, 'CareFlow Clinic'),
          v_email,
          'pending',
          false
        )
        ON CONFLICT (id) DO NOTHING;
      EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'careflow_handle_new_auth_user clinic minimal fallback failed for %: %', NEW.id, SQLERRM;
      END;
    END;
  ELSE
    INSERT INTO public.profiles (id, full_name, email, role, phone, city, status)
    VALUES (
      NEW.id,
      COALESCE(v_full_name, 'Patient'),
      v_email,
      'patient',
      v_phone,
      v_city,
      'active'
    )
    ON CONFLICT (id) DO UPDATE SET
      full_name = COALESCE(EXCLUDED.full_name, public.profiles.full_name),
      email = COALESCE(EXCLUDED.email, public.profiles.email),
      phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
      city = COALESCE(EXCLUDED.city, public.profiles.city);

    BEGIN
      INSERT INTO public.patients (id)
      VALUES (NEW.id)
      ON CONFLICT (id) DO NOTHING;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'careflow_handle_new_auth_user patient insert failed for %: %', NEW.id, SQLERRM;
    END;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_careflow_on_auth_user_created ON auth.users;
CREATE TRIGGER tr_careflow_on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.careflow_handle_new_auth_user();

-- 5. Guard admin notification trigger so notification errors never roll back clinic signup
CREATE OR REPLACE FUNCTION public.careflow_notify_admin_new_clinic()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_admin RECORD;
  v_title TEXT := 'New Clinic Registration Request';
  v_body TEXT;
BEGIN
  IF lower(COALESCE(NEW.status, 'pending')) = 'pending'
     AND COALESCE(NEW.is_approved, false) = false THEN
    v_body := COALESCE(NULLIF(trim(NEW.name), ''), 'A clinic')
      || CASE WHEN NULLIF(trim(NEW.city), '') IS NOT NULL THEN ' (' || trim(NEW.city) || ')' ELSE '' END
      || ' registered and awaits your approval.';

    BEGIN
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
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'careflow_notify_admin_new_clinic failed for clinic %: %', NEW.id, SQLERRM;
    END;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_careflow_notify_admin_new_clinic ON public.clinics;
CREATE TRIGGER tr_careflow_notify_admin_new_clinic
  AFTER INSERT ON public.clinics
  FOR EACH ROW EXECUTE FUNCTION public.careflow_notify_admin_new_clinic();
