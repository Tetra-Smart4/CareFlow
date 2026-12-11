-- ============================================================================
-- CAREFLOW MIGRATION: FIX approved_fee & END-TO-END BOOKING -> QUEUE -> CONSULTATION -> BILLING FLOW
-- Target: Supabase / PostgreSQL (cwzymgamqijeoeqnnkvc)
-- Version: 20261216000000
-- ============================================================================

-- 1. ENSURE approved_fee AND FEE COLUMNS EXIST + BACKFILL ACROSS ALL RELEVANT TABLES
-- 1a. careflow_doctor_clinic_fees (keep DEFAULT NULL so doctor proposal triggers stay intact)
ALTER TABLE IF EXISTS public.careflow_doctor_clinic_fees
  ADD COLUMN IF NOT EXISTS approved_fee NUMERIC(10,2) DEFAULT NULL,
  ADD COLUMN IF NOT EXISTS consultation_fee NUMERIC(10,2),
  ADD COLUMN IF NOT EXISTS proposed_fee NUMERIC(10,2),
  ADD COLUMN IF NOT EXISTS proposal_status TEXT DEFAULT 'none';

DO $$
BEGIN
  IF to_regclass('public.careflow_doctor_clinic_fees') IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'careflow_doctor_clinic_fees' AND column_name = 'fee'
    ) THEN
      EXECUTE $sql$
        UPDATE public.careflow_doctor_clinic_fees
        SET approved_fee = COALESCE(NULLIF(consultation_fee, 0), NULLIF(fee, 0), NULLIF(proposed_fee, 0))
        WHERE approved_fee IS NULL
          AND COALESCE(NULLIF(consultation_fee, 0), NULLIF(fee, 0)) IS NOT NULL
      $sql$;
    ELSE
      EXECUTE $sql$
        UPDATE public.careflow_doctor_clinic_fees
        SET approved_fee = consultation_fee
        WHERE approved_fee IS NULL
          AND consultation_fee IS NOT NULL
          AND consultation_fee > 0
      $sql$;
    END IF;
  END IF;
END $$;

-- 1b. clinic_doctors
ALTER TABLE IF EXISTS public.clinic_doctors
  ADD COLUMN IF NOT EXISTS consultation_fee NUMERIC(10,2),
  ADD COLUMN IF NOT EXISTS approved_fee NUMERIC(10,2) DEFAULT 0;

DO $$
BEGIN
  IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'clinic_doctors' AND column_name = 'fee'
    ) THEN
      EXECUTE $sql$
        UPDATE public.clinic_doctors
        SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), NULLIF(fee, 0), 0),
            consultation_fee = COALESCE(NULLIF(consultation_fee, 0), NULLIF(approved_fee, 0), NULLIF(fee, 0))
      $sql$;
    ELSE
      UPDATE public.clinic_doctors
      SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), 0)
      WHERE approved_fee IS NULL OR approved_fee = 0;
    END IF;
  END IF;
END $$;

-- 1c. doctors
ALTER TABLE IF EXISTS public.doctors
  ADD COLUMN IF NOT EXISTS consultation_fee NUMERIC(10,2),
  ADD COLUMN IF NOT EXISTS approved_fee NUMERIC(10,2) DEFAULT 0;

DO $$
BEGIN
  IF to_regclass('public.doctors') IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'doctors' AND column_name = 'fee'
    ) THEN
      EXECUTE $sql$
        UPDATE public.doctors
        SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), NULLIF(fee, 0), 0),
            consultation_fee = COALESCE(NULLIF(consultation_fee, 0), NULLIF(approved_fee, 0), NULLIF(fee, 0))
      $sql$;
    ELSE
      UPDATE public.doctors
      SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), 0)
      WHERE approved_fee IS NULL OR approved_fee = 0;
    END IF;
  END IF;
END $$;

-- 1d. careflow_appointments
ALTER TABLE IF EXISTS public.careflow_appointments
  ADD COLUMN IF NOT EXISTS approved_fee NUMERIC(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS consultation_fee NUMERIC(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS fee NUMERIC(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS reason TEXT,
  ADD COLUMN IF NOT EXISTS reason_for_visit TEXT,
  ADD COLUMN IF NOT EXISTS token_number INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS qr_token UUID DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS checked_in_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS consultation_started_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS consultation_completed_at TIMESTAMPTZ;

UPDATE public.careflow_appointments a
SET
  approved_fee = COALESCE(NULLIF(a.approved_fee, 0), NULLIF(a.consultation_fee, 0), NULLIF(a.fee, 0), 0),
  consultation_fee = COALESCE(NULLIF(a.consultation_fee, 0), NULLIF(a.approved_fee, 0), NULLIF(a.fee, 0), 0),
  fee = COALESCE(NULLIF(a.fee, 0), NULLIF(a.approved_fee, 0), NULLIF(a.consultation_fee, 0), 0),
  reason = COALESCE(NULLIF(btrim(a.reason), ''), a.reason_for_visit),
  reason_for_visit = COALESCE(NULLIF(btrim(a.reason_for_visit), ''), a.reason),
  qr_token = COALESCE(a.qr_token, gen_random_uuid())
WHERE a.approved_fee IS NULL
   OR a.consultation_fee IS NULL
   OR a.fee IS NULL
   OR a.qr_token IS NULL
   OR (a.reason IS NULL AND a.reason_for_visit IS NOT NULL)
   OR (a.reason_for_visit IS NULL AND a.reason IS NOT NULL);

-- 1e. Optional alias tables if present in live database (careflow_doctor_clinic_links, careflow_doctors)
DO $$
BEGIN
  IF to_regclass('public.careflow_doctor_clinic_links') IS NOT NULL THEN
    ALTER TABLE public.careflow_doctor_clinic_links
      ADD COLUMN IF NOT EXISTS approved_fee NUMERIC(10,2) DEFAULT 0;

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'careflow_doctor_clinic_links' AND column_name = 'consultation_fee'
    ) THEN
      EXECUTE 'UPDATE public.careflow_doctor_clinic_links SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), 0) WHERE approved_fee IS NULL OR approved_fee = 0';
    END IF;
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'careflow_doctor_clinic_links' AND column_name = 'fee'
    ) THEN
      EXECUTE 'UPDATE public.careflow_doctor_clinic_links SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(fee, 0), 0) WHERE approved_fee IS NULL OR approved_fee = 0';
    END IF;
  END IF;

  IF to_regclass('public.careflow_doctors') IS NOT NULL THEN
    ALTER TABLE public.careflow_doctors
      ADD COLUMN IF NOT EXISTS approved_fee NUMERIC(10,2) DEFAULT 0;

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'careflow_doctors' AND column_name = 'consultation_fee'
    ) THEN
      EXECUTE 'UPDATE public.careflow_doctors SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), 0) WHERE approved_fee IS NULL OR approved_fee = 0';
    END IF;
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'careflow_doctors' AND column_name = 'fee'
    ) THEN
      EXECUTE 'UPDATE public.careflow_doctors SET approved_fee = COALESCE(NULLIF(approved_fee, 0), NULLIF(fee, 0), 0) WHERE approved_fee IS NULL OR approved_fee = 0';
    END IF;
  END IF;
END $$;

-- 2. ENSURE careflow_queue TABLE & POLICIES FOR LIVE CLINIC + PATIENT QUEUE TRACKING
CREATE TABLE IF NOT EXISTS public.careflow_queue (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id UUID REFERENCES public.careflow_appointments(id) ON DELETE CASCADE,
  clinic_id UUID NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  doctor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  patient_name TEXT,
  token_no INTEGER NOT NULL DEFAULT 1,
  status TEXT NOT NULL DEFAULT 'WAITING',
  called_at TIMESTAMPTZ,
  consultation_start TIMESTAMPTZ,
  consultation_end TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE IF EXISTS public.careflow_queue
  ADD COLUMN IF NOT EXISTS appointment_id UUID REFERENCES public.careflow_appointments(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS patient_name TEXT,
  ADD COLUMN IF NOT EXISTS token_no INTEGER DEFAULT 1,
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'WAITING',
  ADD COLUMN IF NOT EXISTS called_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS consultation_start TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS consultation_end TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_careflow_queue_clinic_created
  ON public.careflow_queue (clinic_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_careflow_queue_doctor_status
  ON public.careflow_queue (doctor_id, status);
CREATE INDEX IF NOT EXISTS idx_careflow_queue_appointment
  ON public.careflow_queue (appointment_id);

ALTER TABLE public.careflow_queue ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authorized users can view careflow_queue" ON public.careflow_queue;
CREATE POLICY "Authorized users can view careflow_queue"
  ON public.careflow_queue
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.clinic_id = careflow_queue.clinic_id
        AND a.patient_id = auth.uid()
        AND lower(COALESCE(a.status, '')) NOT IN ('cancelled', 'rejected')
    )
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Authorized users can insert careflow_queue" ON public.careflow_queue;
CREATE POLICY "Authorized users can insert careflow_queue"
  ON public.careflow_queue
  FOR INSERT
  TO authenticated
  WITH CHECK (
    patient_id = auth.uid()
    OR doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Clinics and doctors can update careflow_queue" ON public.careflow_queue;
CREATE POLICY "Clinics and doctors can update careflow_queue"
  ON public.careflow_queue
  FOR UPDATE
  TO authenticated
  USING (
    doctor_id = auth.uid()
    OR clinic_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 3. ENSURE billing TABLE & POLICIES FOR CLINIC INVOICING + PATIENT BILLS
CREATE TABLE IF NOT EXISTS public.billing (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id UUID REFERENCES public.clinics(id) ON DELETE SET NULL,
  patient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  doctor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  appointment_id UUID REFERENCES public.careflow_appointments(id) ON DELETE SET NULL,
  consultation_id UUID REFERENCES public.careflow_consultations(id) ON DELETE SET NULL,
  patient_name TEXT,
  doctor_name TEXT,
  clinic_name TEXT,
  description TEXT DEFAULT 'In-Clinic Consultation',
  amount NUMERIC(10,2) NOT NULL DEFAULT 0,
  payment_method TEXT DEFAULT 'Cash',
  status TEXT NOT NULL DEFAULT 'pending',
  paid_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE IF EXISTS public.billing
  ADD COLUMN IF NOT EXISTS clinic_id UUID REFERENCES public.clinics(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS patient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS doctor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS appointment_id UUID REFERENCES public.careflow_appointments(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS consultation_id UUID REFERENCES public.careflow_consultations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS patient_name TEXT,
  ADD COLUMN IF NOT EXISTS doctor_name TEXT,
  ADD COLUMN IF NOT EXISTS clinic_name TEXT,
  ADD COLUMN IF NOT EXISTS description TEXT DEFAULT 'In-Clinic Consultation',
  ADD COLUMN IF NOT EXISTS amount NUMERIC(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'Cash',
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_billing_clinic_created
  ON public.billing (clinic_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_billing_patient_created
  ON public.billing (patient_id, created_at DESC);

ALTER TABLE public.billing ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authorized users can view billing" ON public.billing;
CREATE POLICY "Authorized users can view billing"
  ON public.billing
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR clinic_id = auth.uid()
    OR doctor_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Clinics and doctors can insert billing" ON public.billing;
CREATE POLICY "Clinics and doctors can insert billing"
  ON public.billing
  FOR INSERT
  TO authenticated
  WITH CHECK (
    clinic_id = auth.uid()
    OR doctor_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Authorized users can update billing" ON public.billing;
CREATE POLICY "Authorized users can update billing"
  ON public.billing
  FOR UPDATE
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR clinic_id = auth.uid()
    OR doctor_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.careflow_queue;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.billing;
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;

-- 4. FIX careflow_book_appointment TO SAFE-RESOLVE & PERSIST REAL FEE + GRANT + QR TOKEN
DROP FUNCTION IF EXISTS public.careflow_book_appointment(UUID, UUID, UUID, DATE, TIME, TEXT);
DROP FUNCTION IF EXISTS public.careflow_book_appointment(UUID, UUID, UUID, DATE, TIME, TEXT, NUMERIC);

CREATE OR REPLACE FUNCTION public.careflow_book_appointment(
  p_patient_id UUID,
  p_doctor_id UUID,
  p_clinic_id UUID,
  p_date DATE,
  p_time TIME,
  p_reason TEXT DEFAULT NULL,
  p_fee NUMERIC DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing_count INT;
  v_new_appt RECORD;
  v_patient_name TEXT;
  v_doctor_name TEXT;
  v_clinic_name TEXT;
  v_dow INT;
  v_avail RECORD;
  v_exc RECORD;
  v_recorded_fee NUMERIC := 0;
  v_fee_from_fees NUMERIC := NULL;
  v_fee_from_cd NUMERIC := NULL;
  v_fee_from_doc NUMERIC := NULL;
  v_has_custom_schedule BOOLEAN := false;
BEGIN
  -- 1. Verify doctor is actively associated with an approved clinic
  IF NOT EXISTS (
    SELECT 1
    FROM public.clinic_doctors cd
    JOIN public.clinics c ON c.id = cd.clinic_id
    WHERE cd.doctor_id = p_doctor_id
      AND cd.clinic_id = p_clinic_id
      AND lower(COALESCE(cd.status, 'active')) NOT IN ('rejected', 'suspended', 'removed', 'inactive')
      AND (
        COALESCE(cd.active, false) = true
        OR lower(COALESCE(c.status, '')) = 'approved'
        OR COALESCE(c.is_approved, false) = true
      )
  ) AND NOT EXISTS (
    SELECT 1
    FROM public.doctors d
    JOIN public.clinics c ON c.id = p_clinic_id
    WHERE d.id = p_doctor_id
      AND d.clinic_id = p_clinic_id
      AND lower(COALESCE(d.approval_status, 'approved')) NOT IN ('rejected', 'suspended')
      AND (
        lower(COALESCE(c.status, '')) = 'approved'
        OR COALESCE(c.is_approved, false) = true
      )
  ) THEN
    RAISE EXCEPTION 'Doctor is not actively associated with an approved clinic.';
  END IF;

  -- 2. Check Exceptions (Leave)
  SELECT * INTO v_exc
  FROM public.careflow_doctor_exceptions
  WHERE doctor_id = p_doctor_id AND exception_date = p_date;
  IF FOUND AND COALESCE(v_exc.is_leave, false) THEN
    RAISE EXCEPTION 'Doctor is on leave on this date.';
  END IF;

  -- 3. Check Availability Bounds (honor custom schedule when configured, else standard Mon-Sat 09:00-17:00)
  v_dow := EXTRACT(ISODOW FROM p_date);
  SELECT EXISTS (
    SELECT 1 FROM public.careflow_doctor_availability
    WHERE doctor_id = p_doctor_id AND clinic_id = p_clinic_id
  ) INTO v_has_custom_schedule;

  SELECT * INTO v_avail
  FROM public.careflow_doctor_availability
  WHERE doctor_id = p_doctor_id AND clinic_id = p_clinic_id AND day_of_week = v_dow;

  IF NOT FOUND THEN
    IF v_exc.start_time IS NOT NULL AND v_exc.end_time IS NOT NULL THEN
      IF p_time < v_exc.start_time OR p_time >= v_exc.end_time THEN
        RAISE EXCEPTION 'Selected time is outside doctor working hours.';
      END IF;
    ELSIF COALESCE(v_has_custom_schedule, false) THEN
      RAISE EXCEPTION 'Doctor is not available on this day.';
    ELSIF v_dow = 7 THEN
      RAISE EXCEPTION 'Doctor is not available on this day.';
    ELSIF p_time < TIME '09:00:00' OR p_time >= TIME '17:00:00' THEN
      RAISE EXCEPTION 'Selected time is outside doctor working hours.';
    END IF;
  ELSE
    IF p_time < v_avail.start_time OR p_time >= v_avail.end_time THEN
      IF v_exc.start_time IS NULL OR (p_time < v_exc.start_time OR p_time >= v_exc.end_time) THEN
        RAISE EXCEPTION 'Selected time is outside doctor working hours.';
      END IF;
    END IF;

    IF v_avail.break_start IS NOT NULL AND v_avail.break_end IS NOT NULL
       AND p_time >= v_avail.break_start AND p_time < v_avail.break_end THEN
      RAISE EXCEPTION 'Selected time is during doctor break.';
    END IF;
  END IF;

  -- Validate caller (patient, doctor, clinic, or admin)
  IF auth.uid() NOT IN (p_patient_id, p_doctor_id, p_clinic_id)
     AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Not authorized to book this appointment.';
  END IF;

  -- 4. Double booking check
  SELECT COUNT(*) INTO v_existing_count
  FROM public.careflow_appointments
  WHERE doctor_id = p_doctor_id
    AND appointment_date = p_date
    AND appointment_time = p_time
    AND lower(COALESCE(status, '')) NOT IN ('cancelled', 'rejected');

  IF v_existing_count > 0 THEN
    RAISE EXCEPTION 'This time slot is already booked. Please choose another time slot.';
  END IF;

  -- 5. Resolve consultation fee safely (positive configured fee takes precedence over zero default)
  BEGIN
    SELECT COALESCE(NULLIF(approved_fee, 0), NULLIF(consultation_fee, 0), approved_fee, consultation_fee)
    INTO v_fee_from_fees
    FROM public.careflow_doctor_clinic_fees
    WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id
    LIMIT 1;
  EXCEPTION WHEN undefined_column OR undefined_table THEN
    v_fee_from_fees := NULL;
  END;

  BEGIN
    SELECT COALESCE(NULLIF(consultation_fee, 0), NULLIF(approved_fee, 0), consultation_fee, approved_fee)
    INTO v_fee_from_cd
    FROM public.clinic_doctors
    WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id
    LIMIT 1;
  EXCEPTION WHEN undefined_column OR undefined_table THEN
    v_fee_from_cd := NULL;
  END;

  BEGIN
    SELECT COALESCE(NULLIF(consultation_fee, 0), NULLIF(approved_fee, 0), consultation_fee, approved_fee)
    INTO v_fee_from_doc
    FROM public.doctors
    WHERE id = p_doctor_id
    LIMIT 1;
  EXCEPTION WHEN undefined_column OR undefined_table THEN
    v_fee_from_doc := NULL;
  END;

  v_recorded_fee := COALESCE(
    NULLIF(v_fee_from_fees, 0),
    NULLIF(v_fee_from_cd, 0),
    NULLIF(v_fee_from_doc, 0),
    NULLIF(p_fee, 0),
    0
  );

  -- 6. Insert appointment with resolved fee & QR token
  INSERT INTO public.careflow_appointments (
    patient_id,
    doctor_id,
    clinic_id,
    appointment_date,
    appointment_time,
    reason,
    reason_for_visit,
    fee,
    consultation_fee,
    approved_fee,
    qr_token,
    status
  ) VALUES (
    p_patient_id,
    p_doctor_id,
    p_clinic_id,
    p_date,
    p_time,
    p_reason,
    p_reason,
    v_recorded_fee,
    v_recorded_fee,
    v_recorded_fee,
    gen_random_uuid(),
    'confirmed'
  )
  RETURNING * INTO v_new_appt;

  -- Grant active consultation access immediately upon booking
  PERFORM public.careflow_upsert_grant_for_appointment(
    v_new_appt.id,
    p_patient_id,
    p_doctor_id,
    p_clinic_id,
    GREATEST((p_date::timestamptz + interval '48 hours'), now() + interval '48 hours'),
    'Explicit user consent via booking'
  );

  SELECT full_name INTO v_patient_name FROM public.profiles WHERE id = p_patient_id;
  IF v_patient_name IS NULL OR btrim(v_patient_name) = '' THEN
    v_patient_name := 'A patient';
  END IF;

  SELECT full_name INTO v_doctor_name FROM public.profiles WHERE id = p_doctor_id;
  SELECT name INTO v_clinic_name FROM public.clinics WHERE id = p_clinic_id;

  INSERT INTO public.careflow_notifications (
    user_id,
    title,
    body,
    type,
    is_read,
    reference_id,
    created_at
  ) VALUES (
    p_doctor_id,
    'New Appointment Booked',
    v_patient_name || ' booked an appointment on ' || to_char(p_date, 'Mon DD, YYYY') || ' at ' || to_char(p_time, 'HH12:MI AM') || '.',
    'appointment',
    false,
    v_new_appt.id,
    now()
  );

  RETURN to_jsonb(v_new_appt) || jsonb_build_object(
    'fee', v_recorded_fee,
    'approved_fee', v_recorded_fee,
    'consultation_fee', v_recorded_fee,
    'doctor_name', COALESCE(v_doctor_name, ''),
    'clinic_name', COALESCE(v_clinic_name, '')
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_book_appointment(UUID, UUID, UUID, DATE, TIME, TEXT, NUMERIC) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_book_appointment(UUID, UUID, UUID, DATE, TIME, TEXT, NUMERIC) TO authenticated, service_role;

-- 5. UPDATE careflow_get_clinic_doctors SO REAL NON-ZERO FEES NEVER GET MASKED BY 0
CREATE OR REPLACE FUNCTION public.careflow_get_clinic_doctors(p_clinic_id UUID)
RETURNS TABLE (
  doctor_id UUID,
  full_name TEXT,
  email TEXT,
  phone TEXT,
  specialization TEXT,
  qualification TEXT,
  experience INT,
  registration_number TEXT,
  bio TEXT,
  is_available BOOLEAN,
  active BOOLEAN,
  status TEXT,
  approved_fee NUMERIC,
  proposed_fee NUMERIC,
  proposal_status TEXT,
  proposed_at TIMESTAMPTZ,
  invited_at TIMESTAMPTZ,
  activated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.role() = 'authenticated' THEN
    IF auth.uid() != p_clinic_id
       AND NOT EXISTS (SELECT 1 FROM public.clinic_doctors cd WHERE cd.clinic_id = p_clinic_id AND cd.doctor_id = auth.uid())
       AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND (role = 'platform_admin' OR role = 'admin')) THEN
      RAISE EXCEPTION 'Unauthorized: Caller cannot view doctor associations for this clinic.';
    END IF;
  END IF;

  RETURN QUERY
  SELECT
    cd.doctor_id,
    COALESCE(p.full_name, 'Doctor')::TEXT,
    p.email::TEXT,
    p.phone::TEXT,
    COALESCE(d.specialization, 'General Physician')::TEXT,
    COALESCE(d.qualification, p.qualification, '')::TEXT,
    d.experience,
    COALESCE(d.registration_number, p.registration_number, '')::TEXT,
    COALESCE(d.bio, p.bio, '')::TEXT,
    COALESCE(cd.is_available, true),
    COALESCE(cd.active, true),
    COALESCE(cd.status, 'active')::TEXT,
    COALESCE(
      NULLIF(f.approved_fee, 0),
      NULLIF(cd.consultation_fee, 0),
      NULLIF(cd.approved_fee, 0),
      NULLIF(d.consultation_fee, 0),
      NULLIF(d.approved_fee, 0),
      0
    ),
    f.proposed_fee,
    COALESCE(f.proposal_status, 'none')::TEXT,
    f.proposed_at,
    cd.invited_at,
    cd.activated_at
  FROM public.clinic_doctors cd
  JOIN public.profiles p ON p.id = cd.doctor_id
  LEFT JOIN public.doctors d ON d.id = cd.doctor_id
  LEFT JOIN public.careflow_doctor_clinic_fees f ON f.clinic_id = cd.clinic_id AND f.doctor_id = cd.doctor_id
  WHERE cd.clinic_id = p_clinic_id
    AND cd.status != 'removed'
  ORDER BY cd.created_at DESC;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_get_clinic_doctors(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_get_clinic_doctors(UUID) TO authenticated, service_role;

-- 6. HARDEN CHECK-IN RPCs SO QR SCAN & PATIENT SELF CHECK-IN SYNC careflow_queue + TOKENS
CREATE OR REPLACE FUNCTION public.careflow_clinic_scan_qr(p_qr_token UUID, p_clinic_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_appointment RECORD;
  v_token INT;
  v_patient_name TEXT;
  v_is_authorized BOOLEAN := false;
BEGIN
  SELECT * INTO v_appointment
  FROM public.careflow_appointments
  WHERE qr_token = p_qr_token
  FOR UPDATE SKIP LOCKED;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'message', 'Invalid QR code or appointment not found.');
  END IF;

  IF auth.role() = 'authenticated' THEN
    IF auth.uid() = p_clinic_id THEN
      v_is_authorized := true;
    ELSIF auth.uid() = v_appointment.patient_id THEN
      v_is_authorized := true;
    ELSIF EXISTS (SELECT 1 FROM public.clinic_doctors WHERE doctor_id = auth.uid() AND clinic_id = p_clinic_id) THEN
      v_is_authorized := true;
    ELSIF public.careflow_is_platform_admin(auth.uid()) THEN
      v_is_authorized := true;
    END IF;
    IF NOT v_is_authorized THEN
      RAISE EXCEPTION 'Unauthorized: Caller is not authorized for this clinic.';
    END IF;
  ELSIF auth.role() = 'service_role' THEN
    v_is_authorized := true;
  ELSE
    RAISE EXCEPTION 'Unauthorized: Invalid execution context.';
  END IF;

  IF v_appointment.clinic_id != p_clinic_id THEN
    RETURN jsonb_build_object('success', false, 'message', 'Access denied. Appointment does not belong to this clinic.');
  END IF;

  IF v_appointment.status IN ('cancelled', 'rejected') THEN
    RETURN jsonb_build_object('success', false, 'message', 'Check-in rejected. Appointment is cancelled.');
  END IF;

  IF v_appointment.status IN ('checked_in', 'waiting', 'in_consultation', 'completed') THEN
    RETURN jsonb_build_object(
      'success', true,
      'already_checked_in', true,
      'appointment_id', v_appointment.id,
      'token_number', COALESCE(NULLIF(v_appointment.token_number, 0), 1),
      'patient_id', v_appointment.patient_id,
      'doctor_id', v_appointment.doctor_id,
      'clinic_id', v_appointment.clinic_id,
      'queue_status', v_appointment.status
    );
  END IF;

  UPDATE public.careflow_queue_counters
  SET current_token = COALESCE(current_token, 0) + 1, updated_at = now()
  WHERE clinic_id = p_clinic_id
  RETURNING current_token INTO v_token;

  IF v_token IS NULL THEN
    BEGIN
      INSERT INTO public.careflow_queue_counters (clinic_id, current_token, now_serving, updated_at)
      VALUES (p_clinic_id, 1, 0, now())
      RETURNING current_token INTO v_token;
    EXCEPTION WHEN unique_violation THEN
      UPDATE public.careflow_queue_counters
      SET current_token = COALESCE(current_token, 0) + 1, updated_at = now()
      WHERE clinic_id = p_clinic_id
      RETURNING current_token INTO v_token;
    END;
  END IF;

  UPDATE public.careflow_appointments
  SET status = 'checked_in',
      checked_in_at = COALESCE(checked_in_at, now()),
      token_number = v_token
  WHERE id = v_appointment.id;

  SELECT full_name INTO v_patient_name FROM public.profiles WHERE id = v_appointment.patient_id;

  IF to_regclass('public.careflow_queue') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.careflow_queue WHERE appointment_id = v_appointment.id) THEN
      INSERT INTO public.careflow_queue (
        appointment_id, clinic_id, doctor_id, patient_id, patient_name, token_no, status
      ) VALUES (
        v_appointment.id, v_appointment.clinic_id, v_appointment.doctor_id,
        v_appointment.patient_id, COALESCE(NULLIF(btrim(v_patient_name), ''), 'Patient'),
        v_token, 'WAITING'
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'appointment_id', v_appointment.id,
    'token_number', v_token,
    'patient_id', v_appointment.patient_id,
    'patient_name', COALESCE(NULLIF(btrim(v_patient_name), ''), 'Patient'),
    'doctor_id', v_appointment.doctor_id,
    'clinic_id', v_appointment.clinic_id,
    'queue_status', 'checked_in',
    'appointment_time', v_appointment.appointment_time
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_clinic_scan_qr(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_clinic_scan_qr(UUID, UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.careflow_patient_check_in(p_appointment_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_appointment RECORD;
  v_next_token INT;
  v_clinic_id UUID;
  v_patient_name TEXT;
BEGIN
  SELECT * INTO v_appointment
  FROM public.careflow_appointments
  WHERE id = p_appointment_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Appointment not found.';
  END IF;

  IF auth.role() = 'authenticated' THEN
    IF auth.uid() NOT IN (v_appointment.patient_id, v_appointment.clinic_id, v_appointment.doctor_id)
       AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Unauthorized to check in this appointment.';
    END IF;
  END IF;

  IF v_appointment.status IN ('cancelled', 'rejected') THEN
    RAISE EXCEPTION 'Cannot check in a cancelled appointment.';
  END IF;

  IF v_appointment.status IN ('checked_in', 'waiting', 'in_consultation', 'completed') THEN
    RETURN jsonb_build_object(
      'success', true,
      'already_checked_in', true,
      'appointment_id', p_appointment_id,
      'token_number', COALESCE(NULLIF(v_appointment.token_number, 0), 1),
      'status', v_appointment.status,
      'clinic_id', v_appointment.clinic_id,
      'doctor_id', v_appointment.doctor_id,
      'patient_id', v_appointment.patient_id
    );
  END IF;

  v_clinic_id := v_appointment.clinic_id;

  INSERT INTO public.careflow_queue_counters(clinic_id, current_token, now_serving)
  VALUES (v_clinic_id, 0, 0)
  ON CONFLICT (clinic_id) DO NOTHING;

  UPDATE public.careflow_queue_counters
  SET current_token = COALESCE(current_token, 0) + 1,
      updated_at = now()
  WHERE clinic_id = v_clinic_id
  RETURNING current_token INTO v_next_token;

  UPDATE public.careflow_appointments
  SET status = 'checked_in',
      checked_in_at = COALESCE(checked_in_at, now()),
      token_number = v_next_token
  WHERE id = p_appointment_id;

  SELECT full_name INTO v_patient_name FROM public.profiles WHERE id = v_appointment.patient_id;

  IF to_regclass('public.careflow_queue') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.careflow_queue WHERE appointment_id = p_appointment_id) THEN
      INSERT INTO public.careflow_queue (
        appointment_id, clinic_id, doctor_id, patient_id, patient_name, token_no, status
      ) VALUES (
        p_appointment_id, v_clinic_id, v_appointment.doctor_id,
        v_appointment.patient_id, COALESCE(NULLIF(btrim(v_patient_name), ''), 'Patient'),
        v_next_token, 'WAITING'
      );
    END IF;
  END IF;

  INSERT INTO public.careflow_notifications(user_id, title, body, type, is_read, reference_id, created_at)
  VALUES (
    v_appointment.patient_id,
    'Checked In Successfully',
    'Your queue token number is #' || v_next_token || '.',
    'queue',
    false,
    p_appointment_id,
    now()
  );

  RETURN jsonb_build_object(
    'success', true,
    'appointment_id', p_appointment_id,
    'token_number', v_next_token,
    'status', 'checked_in',
    'patient_name', COALESCE(NULLIF(btrim(v_patient_name), ''), 'Patient'),
    'clinic_id', v_clinic_id,
    'doctor_id', v_appointment.doctor_id,
    'patient_id', v_appointment.patient_id
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_patient_check_in(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_patient_check_in(UUID) TO authenticated, service_role;

-- Refresh PostgREST schema cache so new columns & RPC signatures are visible immediately
NOTIFY pgrst, 'reload schema';
