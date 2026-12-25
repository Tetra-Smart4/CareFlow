-- ============================================================================
-- CAREFLOW MIGRATION: Phone Login Normalization & Caretaker Call Alerts
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261228000000
-- Strictly additive & idempotent. Does NOT edit prior applied migrations.
-- Uses ONLY -- line comments, UTF-8 without BOM.
-- ============================================================================

-- ============================================================================
-- 1. IMMUTABLE PHONE NORMALIZATION HELPER (Indian +91 canonical E.164)
--    Examples:
--      '9876543210'       -> '+919876543210'
--      '09876543210'      -> '+919876543210'
--      '919876543210'     -> '+919876543210'
--      '+91 98765 43210'  -> '+919876543210'
--      '+1 (415) 5552671' -> '+14155552671'
-- ============================================================================
CREATE OR REPLACE FUNCTION public.normalize_phone_in(p_phone TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_raw TEXT;
  v_has_plus BOOLEAN;
  v_digits TEXT;
BEGIN
  IF p_phone IS NULL THEN
    RETURN NULL;
  END IF;

  -- Strip whitespace, dashes, parentheses, dots, and slashes
  v_raw := regexp_replace(trim(p_phone), '[\s\-\(\)\./]+', '', 'g');
  IF v_raw = '' THEN
    RETURN NULL;
  END IF;

  v_has_plus := left(v_raw, 1) = '+';
  v_digits := regexp_replace(v_raw, '\D', '', 'g');

  IF v_digits = '' THEN
    RETURN NULL;
  END IF;

  -- Handle international 00 prefix (e.g., 00919876543210 -> +919876543210)
  IF NOT v_has_plus AND left(v_digits, 2) = '00' AND length(v_digits) >= 12 THEN
    v_digits := substr(v_digits, 3);
    v_has_plus := true;
  END IF;

  -- Indian mobile normalization
  IF v_has_plus THEN
    IF left(v_digits, 2) = '91' AND length(v_digits) = 12 THEN
      RETURN '+91' || substr(v_digits, 3);
    END IF;
    -- Keep other country codes with leading + (E.164 bounds: 7 to 15 digits)
    IF length(v_digits) >= 7 AND length(v_digits) <= 15 THEN
      RETURN '+' || v_digits;
    END IF;
    RETURN NULL;
  END IF;

  -- 10-digit Indian number
  IF length(v_digits) = 10 THEN
    RETURN '+91' || v_digits;
  END IF;

  -- 11-digit number starting with trunk 0 (e.g., 09876543210)
  IF length(v_digits) = 11 AND left(v_digits, 1) = '0' THEN
    RETURN '+91' || substr(v_digits, 2);
  END IF;

  -- 12-digit number starting with 91 (e.g., 919876543210)
  IF length(v_digits) = 12 AND left(v_digits, 2) = '91' THEN
    RETURN '+91' || substr(v_digits, 3);
  END IF;

  -- Other country codes supplied without leading + (11-15 digits)
  IF length(v_digits) >= 11 AND length(v_digits) <= 15 THEN
    RETURN '+' || v_digits;
  END IF;

  RETURN NULL;
END;
$$;

-- ============================================================================
-- 2. public.profiles: phone & phone_normalized + safe backfill + unique index
-- ============================================================================
ALTER TABLE IF EXISTS public.profiles
  ADD COLUMN IF NOT EXISTS phone TEXT,
  ADD COLUMN IF NOT EXISTS phone_normalized TEXT;

UPDATE public.profiles
SET phone_normalized = public.normalize_phone_in(phone)
WHERE phone IS NOT NULL
  AND phone_normalized IS DISTINCT FROM public.normalize_phone_in(phone);

-- Clear stale phone_normalized if phone was removed
UPDATE public.profiles
SET phone_normalized = NULL
WHERE phone IS NULL
  AND phone_normalized IS NOT NULL;

-- Trigger to keep profiles.phone_normalized synced on INSERT/UPDATE
CREATE OR REPLACE FUNCTION public.careflow_sync_profile_phone_normalized()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.phone_normalized := public.normalize_phone_in(NEW.phone);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_profile_phone_normalized ON public.profiles;
CREATE TRIGGER trg_sync_profile_phone_normalized
  BEFORE INSERT OR UPDATE OF phone, phone_normalized ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_sync_profile_phone_normalized();

-- Gracefully inspect duplicates before enforcing unique partial index
DO $$
DECLARE
  v_dup_groups INT := 0;
  v_dup_extra_rows INT := 0;
BEGIN
  SELECT
    COUNT(*),
    COALESCE(SUM(cnt - 1), 0)
  INTO v_dup_groups, v_dup_extra_rows
  FROM (
    SELECT phone_normalized, COUNT(*) AS cnt
    FROM public.profiles
    WHERE phone_normalized IS NOT NULL
    GROUP BY phone_normalized
    HAVING COUNT(*) > 1
  ) dupes;

  IF v_dup_groups > 0 THEN
    RAISE NOTICE 'CareFlow migration notice: Found % duplicate phone_normalized group(s) (% extra row(s)) in public.profiles. Skipping UNIQUE index until duplicates are resolved; creating non-unique lookup index instead.', v_dup_groups, v_dup_extra_rows;
    CREATE INDEX IF NOT EXISTS idx_profiles_phone_normalized
      ON public.profiles (phone_normalized)
      WHERE phone_normalized IS NOT NULL;
  ELSE
    RAISE NOTICE 'CareFlow migration notice: 0 duplicate phone_normalized values in public.profiles. Enforcing unique partial index.';
    CREATE UNIQUE INDEX IF NOT EXISTS idx_uq_profiles_phone_normalized
      ON public.profiles (phone_normalized)
      WHERE phone_normalized IS NOT NULL;
  END IF;
END $$;

-- ============================================================================
-- 3. public.emergency_contacts: normalized phone, relationship & auto-linking
-- ============================================================================
ALTER TABLE IF EXISTS public.emergency_contacts
  ADD COLUMN IF NOT EXISTS phone_normalized TEXT,
  ADD COLUMN IF NOT EXISTS relationship TEXT,
  ADD COLUMN IF NOT EXISTS linked_caretaker_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS caretaker_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS caretaker_email TEXT,
  ADD COLUMN IF NOT EXISTS patient_relation_label TEXT,
  ADD COLUMN IF NOT EXISTS notify_on_missed_dose BOOLEAN DEFAULT true;

CREATE INDEX IF NOT EXISTS idx_emergency_contacts_phone_normalized
  ON public.emergency_contacts (phone_normalized)
  WHERE phone_normalized IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_emergency_contacts_linked_caretaker
  ON public.emergency_contacts (linked_caretaker_user_id)
  WHERE linked_caretaker_user_id IS NOT NULL;

-- Trigger on emergency_contacts: normalize phone and link matching profile
CREATE OR REPLACE FUNCTION public.careflow_sync_emergency_contact_link()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_matched_id UUID := NULL;
  v_email TEXT := NULLIF(lower(trim(COALESCE(NEW.caretaker_email, ''))), '');
  v_match_count INT := 0;
BEGIN
  NEW.phone_normalized := public.normalize_phone_in(NEW.phone);
  NEW.caretaker_email := v_email;
  IF NEW.notify_on_missed_dose IS NULL THEN
    NEW.notify_on_missed_dose := true;
  END IF;

  -- Preserve explicit link if still valid and not self
  IF NEW.linked_caretaker_user_id IS NOT NULL AND NEW.linked_caretaker_user_id <> NEW.patient_id THEN
    NEW.caretaker_user_id := COALESCE(NEW.caretaker_user_id, NEW.linked_caretaker_user_id);
    RETURN NEW;
  END IF;

  IF NEW.caretaker_user_id IS NOT NULL AND NEW.caretaker_user_id <> NEW.patient_id THEN
    NEW.linked_caretaker_user_id := NEW.caretaker_user_id;
    RETURN NEW;
  END IF;

  -- Primary match: exact normalized phone (must be unambiguous)
  IF NEW.phone_normalized IS NOT NULL THEN
    SELECT COUNT(*), MIN(p.id)
    INTO v_match_count, v_matched_id
    FROM public.profiles p
    WHERE p.phone_normalized = NEW.phone_normalized
      AND p.id <> NEW.patient_id;

    IF v_match_count = 1 AND v_matched_id IS NOT NULL THEN
      NEW.linked_caretaker_user_id := v_matched_id;
      NEW.caretaker_user_id := v_matched_id;
      RETURN NEW;
    END IF;
  END IF;

  -- Secondary match: caretaker_email (case-insensitive, unambiguous)
  IF v_email IS NOT NULL THEN
    SELECT COUNT(*), MIN(p.id)
    INTO v_match_count, v_matched_id
    FROM public.profiles p
    WHERE lower(trim(COALESCE(p.email, ''))) = v_email
      AND p.id <> NEW.patient_id;

    IF v_match_count = 1 AND v_matched_id IS NOT NULL THEN
      NEW.linked_caretaker_user_id := v_matched_id;
      NEW.caretaker_user_id := v_matched_id;
      RETURN NEW;
    END IF;
  END IF;

  NEW.linked_caretaker_user_id := NULL;
  NEW.caretaker_user_id := NULL;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_emergency_contact_link ON public.emergency_contacts;
CREATE TRIGGER trg_sync_emergency_contact_link
  BEFORE INSERT OR UPDATE OF phone, caretaker_email, linked_caretaker_user_id, caretaker_user_id
  ON public.emergency_contacts
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_sync_emergency_contact_link();

-- Reverse trigger on profiles: when a caretaker registers or updates their
-- phone/email AFTER their phone was already saved in emergency_contacts,
-- link all waiting emergency_contacts rows automatically.
CREATE OR REPLACE FUNCTION public.careflow_link_waiting_emergency_contacts()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_email TEXT := NULLIF(lower(trim(COALESCE(NEW.email, ''))), '');
  v_phone_unique BOOLEAN := false;
BEGIN
  IF NEW.phone_normalized IS NOT NULL THEN
    SELECT (COUNT(*) = 1) INTO v_phone_unique
    FROM public.profiles p
    WHERE p.phone_normalized = NEW.phone_normalized;

    IF v_phone_unique THEN
      UPDATE public.emergency_contacts ec
      SET linked_caretaker_user_id = NEW.id,
          caretaker_user_id = NEW.id
      WHERE ec.phone_normalized = NEW.phone_normalized
        AND ec.patient_id <> NEW.id
        AND (
          ec.linked_caretaker_user_id IS NULL
          OR ec.caretaker_user_id IS NULL
        );
    END IF;
  END IF;

  IF v_email IS NOT NULL THEN
    UPDATE public.emergency_contacts ec
    SET linked_caretaker_user_id = COALESCE(ec.linked_caretaker_user_id, NEW.id),
        caretaker_user_id = COALESCE(ec.caretaker_user_id, NEW.id)
    WHERE lower(trim(COALESCE(ec.caretaker_email, ''))) = v_email
      AND ec.patient_id <> NEW.id
      AND (
        ec.linked_caretaker_user_id IS NULL
        OR ec.caretaker_user_id IS NULL
      );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_link_waiting_emergency_contacts ON public.profiles;
CREATE TRIGGER trg_link_waiting_emergency_contacts
  AFTER INSERT OR UPDATE OF phone_normalized, email ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_link_waiting_emergency_contacts();

-- Backfill existing emergency_contacts phone_normalized & links safely
UPDATE public.emergency_contacts
SET phone_normalized = public.normalize_phone_in(phone)
WHERE phone IS NOT NULL
  AND phone_normalized IS DISTINCT FROM public.normalize_phone_in(phone);

-- Link unambiguous phone matches for existing rows
UPDATE public.emergency_contacts ec
SET linked_caretaker_user_id = m.profile_id,
    caretaker_user_id = COALESCE(ec.caretaker_user_id, m.profile_id)
FROM (
  SELECT phone_normalized, MIN(id::text)::uuid AS profile_id
  FROM public.profiles
  WHERE phone_normalized IS NOT NULL
  GROUP BY phone_normalized
  HAVING COUNT(*) = 1
) m
WHERE ec.phone_normalized = m.phone_normalized
  AND ec.patient_id <> m.profile_id
  AND (ec.linked_caretaker_user_id IS NULL OR ec.caretaker_user_id IS NULL);

-- Link unambiguous email matches for existing unlinked rows
UPDATE public.emergency_contacts ec
SET linked_caretaker_user_id = m.profile_id,
    caretaker_user_id = COALESCE(ec.caretaker_user_id, m.profile_id)
FROM (
  SELECT lower(trim(email)) AS norm_email, MIN(id::text)::uuid AS profile_id
  FROM public.profiles
  WHERE email IS NOT NULL AND trim(email) <> ''
  GROUP BY lower(trim(email))
  HAVING COUNT(*) = 1
) m
WHERE ec.caretaker_email IS NOT NULL
  AND lower(trim(ec.caretaker_email)) = m.norm_email
  AND ec.patient_id <> m.profile_id
  AND (ec.linked_caretaker_user_id IS NULL OR ec.caretaker_user_id IS NULL);

-- Mirror legacy caretaker_user_id -> linked_caretaker_user_id where present
UPDATE public.emergency_contacts
SET linked_caretaker_user_id = caretaker_user_id
WHERE linked_caretaker_user_id IS NULL
  AND caretaker_user_id IS NOT NULL
  AND caretaker_user_id <> patient_id;

-- ============================================================================
-- 4. STRICT RLS HARDENING (no unauthenticated public SELECT on profiles)
-- ============================================================================
ALTER TABLE IF EXISTS public.profiles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.profiles FROM anon;

DROP POLICY IF EXISTS "Public profiles are viewable by everyone." ON public.profiles;
DROP POLICY IF EXISTS "Public profiles readable" ON public.profiles;
DROP POLICY IF EXISTS "Anon can read profiles" ON public.profiles;

ALTER TABLE IF EXISTS public.emergency_contacts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.emergency_contacts FROM anon;

GRANT EXECUTE ON FUNCTION public.normalize_phone_in(TEXT) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
