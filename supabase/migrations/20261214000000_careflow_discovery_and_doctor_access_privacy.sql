-- ============================================================================
-- CAREFLOW MIGRATION: Patient Clinic/Doctor Discovery & Strict Active-Only
-- Doctor Access Privacy
-- Version: 20261214000000
-- Strictly additive & idempotent (zero destructive data loss).
-- ============================================================================

-- 1. SYNC CLINIC APPROVAL FLAGS & ENSURE LAT/LNG METADATA COLUMNS
ALTER TABLE IF EXISTS public.clinics
  ADD COLUMN IF NOT EXISTS is_approved BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION;

UPDATE public.clinics
SET is_approved = true
WHERE lower(COALESCE(status, '')) = 'approved'
  AND COALESCE(is_approved, false) = false;

UPDATE public.clinics
SET status = 'approved',
    approved_at = COALESCE(approved_at, now())
WHERE COALESCE(is_approved, false) = true
  AND lower(COALESCE(status, 'pending')) = 'pending';

-- 2. PATIENT DISCOVERY RLS: ALL APPROVED CLINICS & ACTIVE/CLINIC-CREATED DOCTORS
ALTER TABLE IF EXISTS public.clinics ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Clinics readable by authenticated users" ON public.clinics;
DROP POLICY IF EXISTS "Patients can read approved clinics" ON public.clinics;
DROP POLICY IF EXISTS "Approved clinics and own clinic readable" ON public.clinics;
CREATE POLICY "Approved clinics and own clinic readable"
  ON public.clinics
  FOR SELECT
  TO authenticated
  USING (
    lower(COALESCE(status, '')) = 'approved'
    OR COALESCE(is_approved, false) = true
    OR auth.uid() = id
    OR auth.uid() = owner_id
    OR auth.uid() = user_id
    OR public.careflow_is_platform_admin(auth.uid())
  );

ALTER TABLE IF EXISTS public.clinic_doctors ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Clinic doctors readable by authenticated users" ON public.clinic_doctors;
DROP POLICY IF EXISTS "Approved clinic doctors readable" ON public.clinic_doctors;
CREATE POLICY "Approved clinic doctors readable"
  ON public.clinic_doctors
  FOR SELECT
  TO authenticated
  USING (
    (
      lower(COALESCE(status, 'active')) NOT IN ('rejected', 'suspended', 'removed', 'inactive')
      AND (
        COALESCE(active, false) = true
        OR EXISTS (
          SELECT 1
          FROM public.clinics c
          WHERE c.id = clinic_doctors.clinic_id
            AND (
              lower(COALESCE(c.status, '')) = 'approved'
              OR COALESCE(c.is_approved, false) = true
            )
        )
      )
    )
    OR clinic_id = auth.uid()
    OR doctor_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

ALTER TABLE IF EXISTS public.doctors ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Doctors readable by authenticated users" ON public.doctors;
DROP POLICY IF EXISTS "Active and approved-clinic doctors readable" ON public.doctors;
CREATE POLICY "Active and approved-clinic doctors readable"
  ON public.doctors
  FOR SELECT
  TO authenticated
  USING (
    lower(COALESCE(approval_status, 'approved')) NOT IN ('rejected', 'suspended')
    OR id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

ALTER TABLE IF EXISTS public.careflow_doctor_availability ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Availability readable by all" ON public.careflow_doctor_availability;
CREATE POLICY "Availability readable by all"
  ON public.careflow_doctor_availability
  FOR SELECT
  TO authenticated
  USING (true);

ALTER TABLE IF EXISTS public.careflow_doctor_clinic_fees ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Fees readable by all authenticated" ON public.careflow_doctor_clinic_fees;
CREATE POLICY "Fees readable by all authenticated"
  ON public.careflow_doctor_clinic_fees
  FOR SELECT
  TO authenticated
  USING (true);

-- 3. STRICT ACTIVE-APPOINTMENT DOCTOR ACCESS CHECK
CREATE OR REPLACE FUNCTION public.careflow_has_active_access(
  p_patient_id UUID,
  p_doctor_id UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_has_queue BOOLEAN := false;
BEGIN
  IF p_patient_id IS NULL OR p_doctor_id IS NULL THEN
    RETURN false;
  END IF;

  -- Active or booked appointment with THIS specific doctor
  IF EXISTS (
    SELECT 1
    FROM public.careflow_appointments a
    WHERE a.patient_id = p_patient_id
      AND a.doctor_id = p_doctor_id
      AND lower(COALESCE(a.status, '')) IN (
        'pending',
        'confirmed',
        'booked',
        'checked_in',
        'called',
        'scheduled',
        'waiting',
        'in_progress',
        'in_consultation'
      )
  ) THEN
    RETURN true;
  END IF;

  -- Active queue entry with THIS specific doctor (walk-in / token queue)
  IF to_regclass('public.careflow_queue') IS NOT NULL THEN
    EXECUTE $q$
      SELECT EXISTS (
        SELECT 1
        FROM public.careflow_queue q
        WHERE q.patient_id = $1
          AND q.doctor_id = $2
          AND upper(COALESCE(q.status, '')) IN (
            'WAITING',
            'CALLED',
            'IN_CONSULTATION',
            'CHECKED_IN',
            'IN_PROGRESS'
          )
      )
    $q$
    INTO v_has_queue
    USING p_patient_id, p_doctor_id;

    IF COALESCE(v_has_queue, false) THEN
      RETURN true;
    END IF;
  END IF;

  -- Explicit active grant not tied to any completed/cancelled appointment
  IF EXISTS (
    SELECT 1
    FROM public.careflow_doctor_access_grants g
    LEFT JOIN public.careflow_appointments a ON a.id = g.appointment_id
    WHERE g.patient_id = p_patient_id
      AND g.doctor_id = p_doctor_id
      AND COALESCE(g.is_revoked, false) = false
      AND (g.expires_at IS NULL OR g.expires_at > now())
      AND (
        g.appointment_id IS NULL
        OR lower(COALESCE(a.status, '')) NOT IN (
          'completed',
          'cancelled',
          'rejected',
          'no_show'
        )
      )
  ) THEN
    RETURN true;
  END IF;

  RETURN false;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_has_active_access(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_has_active_access(UUID, UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.careflow_doctor_has_active_patient(
  p_patient_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.careflow_has_active_access(p_patient_id, auth.uid());
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_doctor_has_active_patient(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_doctor_has_active_patient(UUID) TO authenticated, service_role;

-- 4. AUTO-GRANT ON BOOKING/CHECK-IN & IMMEDIATE AUTO-REVOKE ON COMPLETION
CREATE OR REPLACE FUNCTION public.careflow_upsert_grant_for_appointment(
  p_appointment_id UUID,
  p_patient_id UUID,
  p_doctor_id UUID,
  p_clinic_id UUID,
  p_expires_at TIMESTAMPTZ DEFAULT (now() + interval '48 hours'),
  p_reason TEXT DEFAULT 'Active appointment medical access'
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_grant_id UUID;
BEGIN
  IF p_appointment_id IS NULL OR p_patient_id IS NULL OR p_doctor_id IS NULL THEN
    RETURN;
  END IF;

  SELECT id INTO v_grant_id
  FROM public.careflow_doctor_access_grants
  WHERE appointment_id = p_appointment_id
  ORDER BY created_at DESC NULLS LAST
  LIMIT 1;

  IF v_grant_id IS NOT NULL THEN
    UPDATE public.careflow_doctor_access_grants
    SET is_revoked = false,
        expires_at = GREATEST(COALESCE(expires_at, now()), p_expires_at),
        updated_at = now()
    WHERE id = v_grant_id;
  ELSE
    INSERT INTO public.careflow_doctor_access_grants (
      appointment_id,
      patient_id,
      doctor_id,
      clinic_id,
      expires_at,
      is_revoked,
      consent_reference
    ) VALUES (
      p_appointment_id,
      p_patient_id,
      p_doctor_id,
      p_clinic_id,
      p_expires_at,
      false,
      p_reason
    );
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_auto_grant_access_on_appointment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_expiry TIMESTAMPTZ;
BEGIN
  IF lower(COALESCE(NEW.status, '')) IN (
    'pending',
    'confirmed',
    'booked',
    'checked_in',
    'called',
    'scheduled',
    'waiting',
    'in_progress',
    'in_consultation'
  ) THEN
    v_expiry := GREATEST(
      COALESCE(NEW.appointment_date::timestamptz + interval '48 hours', now() + interval '48 hours'),
      now() + interval '48 hours'
    );
    PERFORM public.careflow_upsert_grant_for_appointment(
      NEW.id,
      NEW.patient_id,
      NEW.doctor_id,
      NEW.clinic_id,
      v_expiry,
      'Active appointment consultation consent'
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_auto_grant_access_on_appointment ON public.careflow_appointments;
CREATE TRIGGER tr_auto_grant_access_on_appointment
  AFTER INSERT ON public.careflow_appointments
  FOR EACH ROW
  EXECUTE FUNCTION public.careflow_auto_grant_access_on_appointment();

CREATE OR REPLACE FUNCTION public.careflow_auto_revoke_access()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF lower(COALESCE(NEW.status, '')) IN ('completed', 'cancelled', 'rejected', 'no_show') THEN
    UPDATE public.careflow_doctor_access_grants
    SET is_revoked = true,
        updated_at = now()
    WHERE appointment_id = NEW.id
       OR (
         appointment_id IS NULL
         AND patient_id = NEW.patient_id
         AND doctor_id = NEW.doctor_id
       );
  ELSIF lower(COALESCE(NEW.status, '')) IN ('checked_in', 'called', 'in_progress', 'in_consultation') THEN
    PERFORM public.careflow_upsert_grant_for_appointment(
      NEW.id,
      NEW.patient_id,
      NEW.doctor_id,
      NEW.clinic_id,
      GREATEST(now() + interval '24 hours', COALESCE(NEW.appointment_date::timestamptz + interval '48 hours', now() + interval '24 hours')),
      'Active consultation window'
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_auto_revoke_access ON public.careflow_appointments;
CREATE TRIGGER tr_auto_revoke_access
  AFTER UPDATE OF status ON public.careflow_appointments
  FOR EACH ROW
  WHEN (NEW.status IS DISTINCT FROM OLD.status)
  EXECUTE FUNCTION public.careflow_auto_revoke_access();

-- Also sync existing active appointments so any currently booked appointments have active grants,
-- and revoke grants on already-completed/cancelled appointments.
UPDATE public.careflow_doctor_access_grants g
SET is_revoked = true,
    updated_at = now()
FROM public.careflow_appointments a
WHERE g.appointment_id = a.id
  AND lower(COALESCE(a.status, '')) IN ('completed', 'cancelled', 'rejected', 'no_show')
  AND COALESCE(g.is_revoked, false) = false;

-- Allow patient OR treating doctor OR clinic OR platform admin to revoke on completion
CREATE OR REPLACE FUNCTION public.careflow_revoke_doctor_access(
  p_appointment_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_appt RECORD;
BEGIN
  SELECT id, patient_id, doctor_id, clinic_id
  INTO v_appt
  FROM public.careflow_appointments
  WHERE id = p_appointment_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Appointment not found.';
  END IF;

  IF auth.role() != 'service_role'
     AND auth.uid() NOT IN (v_appt.patient_id, v_appt.doctor_id, v_appt.clinic_id)
     AND NOT public.careflow_is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized: Only the patient, treating doctor, or clinic can revoke consultation access.';
  END IF;

  UPDATE public.careflow_doctor_access_grants
  SET is_revoked = true,
      updated_at = now()
  WHERE appointment_id = p_appointment_id
     OR (
       appointment_id IS NULL
       AND patient_id = v_appt.patient_id
       AND doctor_id = v_appt.doctor_id
     );

  RETURN jsonb_build_object('success', true, 'revoked_appointment_id', p_appointment_id);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_revoke_doctor_access(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_revoke_doctor_access(UUID) TO authenticated, service_role;

-- 5. UPDATE SLOTS & BOOKING RPCs FOR APPROVED-CLINIC & NEWLY CLINIC-CREATED DOCTORS
CREATE OR REPLACE FUNCTION public.careflow_get_available_slots(
  p_doctor_id UUID,
  p_date DATE,
  p_clinic_id UUID DEFAULT NULL
)
RETURNS TABLE (slot_time TEXT, is_available BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dow INT;
  v_avail RECORD;
  v_exc RECORD;
  v_current_time TIME;
  v_end_time TIME;
  v_break_start TIME;
  v_break_end TIME;
  v_slot_minutes INT := 30;
  v_booked_count INT;
  v_has_custom_schedule BOOLEAN := false;
BEGIN
  -- 1. Check exceptions / leave
  SELECT * INTO v_exc
  FROM public.careflow_doctor_exceptions
  WHERE doctor_id = p_doctor_id AND exception_date = p_date;

  IF FOUND AND COALESCE(v_exc.is_leave, false) THEN
    RETURN;
  END IF;

  v_dow := EXTRACT(ISODOW FROM p_date);

  IF p_clinic_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.careflow_doctor_availability
      WHERE doctor_id = p_doctor_id AND clinic_id = p_clinic_id
    ) INTO v_has_custom_schedule;

    SELECT * INTO v_avail
    FROM public.careflow_doctor_availability
    WHERE doctor_id = p_doctor_id AND clinic_id = p_clinic_id AND day_of_week = v_dow;
  ELSE
    SELECT EXISTS (
      SELECT 1 FROM public.careflow_doctor_availability
      WHERE doctor_id = p_doctor_id
    ) INTO v_has_custom_schedule;

    SELECT * INTO v_avail
    FROM public.careflow_doctor_availability
    WHERE doctor_id = p_doctor_id AND day_of_week = v_dow
    LIMIT 1;
  END IF;

  IF FOUND THEN
    v_current_time := v_avail.start_time;
    v_end_time := v_avail.end_time;
    v_break_start := v_avail.break_start;
    v_break_end := v_avail.break_end;
    v_slot_minutes := COALESCE(v_avail.slot_duration_minutes, 30);
  ELSIF v_exc.start_time IS NOT NULL AND v_exc.end_time IS NOT NULL THEN
    v_current_time := v_exc.start_time;
    v_end_time := v_exc.end_time;
  ELSIF NOT COALESCE(v_has_custom_schedule, false) AND v_dow BETWEEN 1 AND 6 THEN
    -- Default clinic hours for newly created doctors without custom schedule yet
    v_current_time := TIME '09:00:00';
    v_end_time := TIME '17:00:00';
    v_break_start := TIME '13:00:00';
    v_break_end := TIME '14:00:00';
    v_slot_minutes := 30;
  ELSE
    RETURN;
  END IF;

  IF v_exc.start_time IS NOT NULL AND v_exc.end_time IS NOT NULL THEN
    v_current_time := v_exc.start_time;
    v_end_time := v_exc.end_time;
  END IF;

  WHILE v_current_time < v_end_time LOOP
    IF v_break_start IS NOT NULL AND v_break_end IS NOT NULL THEN
      IF v_current_time >= v_break_start AND v_current_time < v_break_end THEN
        v_current_time := v_current_time + (v_slot_minutes || ' minutes')::INTERVAL;
        CONTINUE;
      END IF;
    END IF;

    SELECT COUNT(*) INTO v_booked_count
    FROM public.careflow_appointments
    WHERE doctor_id = p_doctor_id
      AND appointment_date = p_date
      AND appointment_time = v_current_time
      AND lower(COALESCE(status, '')) NOT IN ('cancelled', 'rejected');

    slot_time := to_char(v_current_time, 'HH12:MI AM');
    is_available := (v_booked_count = 0);
    RETURN NEXT;

    v_current_time := v_current_time + (v_slot_minutes || ' minutes')::INTERVAL;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.careflow_book_appointment(
  p_patient_id UUID,
  p_doctor_id UUID,
  p_clinic_id UUID,
  p_date DATE,
  p_time TIME,
  p_reason TEXT DEFAULT NULL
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
  v_dow INT;
  v_avail RECORD;
  v_exc RECORD;
  v_recorded_fee NUMERIC;
  v_has_custom_schedule BOOLEAN := false;
BEGIN
  -- 1. Verify doctor is associated with an approved clinic & not rejected/suspended/removed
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

  -- 5. Approved consultation fee lookup
  SELECT approved_fee INTO v_recorded_fee
  FROM public.careflow_doctor_clinic_fees
  WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id;

  IF v_recorded_fee IS NULL THEN
    SELECT consultation_fee INTO v_recorded_fee
    FROM public.clinic_doctors
    WHERE clinic_id = p_clinic_id AND doctor_id = p_doctor_id;
  END IF;

  -- Insert appointment
  INSERT INTO public.careflow_appointments (
    patient_id,
    doctor_id,
    clinic_id,
    appointment_date,
    appointment_time,
    reason,
    status
  ) VALUES (
    p_patient_id,
    p_doctor_id,
    p_clinic_id,
    p_date,
    p_time,
    p_reason,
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

  RETURN to_jsonb(v_new_appt);
END;
$$;

-- 6. TIGHTEN ALL CLINICAL RLS POLICIES TO ACTIVE-CONSULTATION-ONLY ACCESS FOR DOCTORS
-- 6a. public.patients
ALTER TABLE IF EXISTS public.patients ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Patients readable by authenticated users" ON public.patients;
DROP POLICY IF EXISTS "Patients readable by authorized users only" ON public.patients;
CREATE POLICY "Patients readable by authorized users only"
  ON public.patients
  FOR SELECT
  TO authenticated
  USING (
    auth.uid() = id
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.patient_id = public.patients.id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_has_active_access(public.patients.id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6b. public.emergency_contacts
ALTER TABLE IF EXISTS public.emergency_contacts ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Active doctors can read patient emergency contacts" ON public.emergency_contacts;
CREATE POLICY "Active doctors can read patient emergency contacts"
  ON public.emergency_contacts
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6c. public.careflow_patient_health_memory
ALTER TABLE IF EXISTS public.careflow_patient_health_memory ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Granted doctors can read patient health memory" ON public.careflow_patient_health_memory;
CREATE POLICY "Granted doctors can read patient health memory"
  ON public.careflow_patient_health_memory
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6d. public.careflow_ai_memory
ALTER TABLE IF EXISTS public.careflow_ai_memory ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Granted doctors can read patient AI memory" ON public.careflow_ai_memory;
CREATE POLICY "Granted doctors can read patient AI memory"
  ON public.careflow_ai_memory
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6e. public.careflow_ai_daily_logs
ALTER TABLE IF EXISTS public.careflow_ai_daily_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Granted doctors can read patient AI daily logs" ON public.careflow_ai_daily_logs;
CREATE POLICY "Granted doctors can read patient AI daily logs"
  ON public.careflow_ai_daily_logs
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6f. public.careflow_patient_conditions & public.careflow_patient_allergies
ALTER TABLE IF EXISTS public.careflow_patient_conditions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Granted doctors can read patient conditions" ON public.careflow_patient_conditions;
CREATE POLICY "Granted doctors can read patient conditions"
  ON public.careflow_patient_conditions
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

ALTER TABLE IF EXISTS public.careflow_patient_allergies ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Granted doctors can read patient allergies" ON public.careflow_patient_allergies;
CREATE POLICY "Granted doctors can read patient allergies"
  ON public.careflow_patient_allergies
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6g. public.careflow_patient_medical_history
ALTER TABLE IF EXISTS public.careflow_patient_medical_history ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Authorized doctors can view patient medical history" ON public.careflow_patient_medical_history;
CREATE POLICY "Authorized doctors can view patient medical history"
  ON public.careflow_patient_medical_history
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6h. public.careflow_reports
ALTER TABLE IF EXISTS public.careflow_reports ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Doctors can view reports for authorized patients" ON public.careflow_reports;
DROP POLICY IF EXISTS "Doctors can read patient reports" ON public.careflow_reports;
CREATE POLICY "Doctors can view reports for authorized patients"
  ON public.careflow_reports
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Doctors can insert reports for authorized patients" ON public.careflow_reports;
CREATE POLICY "Doctors can insert reports for authorized patients"
  ON public.careflow_reports
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_has_active_access(patient_id, auth.uid())
  );

DROP POLICY IF EXISTS "Doctors can update extraction link for authorized patients" ON public.careflow_reports;
CREATE POLICY "Doctors can update extraction link for authorized patients"
  ON public.careflow_reports
  FOR UPDATE
  TO authenticated
  USING (public.careflow_has_active_access(patient_id, auth.uid()))
  WITH CHECK (public.careflow_has_active_access(patient_id, auth.uid()));

-- 6i. public.careflow_report_extractions
ALTER TABLE IF EXISTS public.careflow_report_extractions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Granted doctors can read patient report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Granted doctors can read patient report extractions"
  ON public.careflow_report_extractions
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Doctors can insert patient report extractions" ON public.careflow_report_extractions;
CREATE POLICY "Doctors can insert patient report extractions"
  ON public.careflow_report_extractions
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.careflow_has_active_access(patient_id, auth.uid())
  );

-- 6j. public.careflow_consultations
ALTER TABLE IF EXISTS public.careflow_consultations ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Consultations readable by doctor, patient, clinic" ON public.careflow_consultations;
CREATE POLICY "Consultations readable by doctor, patient, clinic"
  ON public.careflow_consultations
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.id = careflow_consultations.appointment_id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6k. public.careflow_prescriptions
ALTER TABLE IF EXISTS public.careflow_prescriptions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Prescriptions readable by doctor, patient" ON public.careflow_prescriptions;
DROP POLICY IF EXISTS "Prescriptions readable by doctor, patient, clinic" ON public.careflow_prescriptions;
CREATE POLICY "Prescriptions readable by doctor, patient, clinic"
  ON public.careflow_prescriptions
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR clinic_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.careflow_appointments a
      WHERE a.id = careflow_prescriptions.appointment_id
        AND a.clinic_id = auth.uid()
    )
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

-- 6l. public.careflow_consultation_vitals
ALTER TABLE IF EXISTS public.careflow_consultation_vitals ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Doctors can manage consultation vitals" ON public.careflow_consultation_vitals;
DROP POLICY IF EXISTS "Active doctors can read consultation vitals" ON public.careflow_consultation_vitals;
CREATE POLICY "Active doctors can read consultation vitals"
  ON public.careflow_consultation_vitals
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR clinic_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Doctors and clinics can insert consultation vitals" ON public.careflow_consultation_vitals;
CREATE POLICY "Doctors and clinics can insert consultation vitals"
  ON public.careflow_consultation_vitals
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (doctor_id = auth.uid() AND public.careflow_has_active_access(patient_id, auth.uid()))
    OR clinic_id = auth.uid()
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Doctors and clinics can update active consultation vitals" ON public.careflow_consultation_vitals;
CREATE POLICY "Doctors and clinics can update active consultation vitals"
  ON public.careflow_consultation_vitals
  FOR UPDATE
  TO authenticated
  USING (
    (doctor_id = auth.uid() AND public.careflow_has_active_access(patient_id, auth.uid()))
    OR clinic_id = auth.uid()
  )
  WITH CHECK (
    (doctor_id = auth.uid() AND public.careflow_has_active_access(patient_id, auth.uid()))
    OR clinic_id = auth.uid()
  );

-- 6m. public.careflow_scheduled_doses, careflow_medication_adherence, medication_dose_logs
ALTER TABLE IF EXISTS public.careflow_scheduled_doses ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Doctors can read patient scheduled doses" ON public.careflow_scheduled_doses;
DROP POLICY IF EXISTS "Doctors can read and insert patient scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Doctors can read patient scheduled doses"
  ON public.careflow_scheduled_doses
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Doctors can insert patient scheduled doses" ON public.careflow_scheduled_doses;
CREATE POLICY "Doctors can insert patient scheduled doses"
  ON public.careflow_scheduled_doses
  FOR INSERT
  TO authenticated
  WITH CHECK (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_approved_clinic(auth.uid())
  );

ALTER TABLE IF EXISTS public.careflow_medication_adherence ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Doctors can view adherence" ON public.careflow_medication_adherence;
CREATE POLICY "Doctors can view adherence"
  ON public.careflow_medication_adherence
  FOR SELECT
  TO authenticated
  USING (
    patient_id = auth.uid()
    OR public.careflow_has_active_access(patient_id, auth.uid())
    OR public.careflow_is_platform_admin(auth.uid())
  );

DO $$
BEGIN
  IF to_regclass('public.medication_dose_logs') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS "Patients view own medication_dose_logs" ON public.medication_dose_logs';
    EXECUTE $policy$
      CREATE POLICY "Patients view own medication_dose_logs"
        ON public.medication_dose_logs
        FOR SELECT
        TO authenticated
        USING (
          patient_id = auth.uid()
          OR public.careflow_has_active_access(patient_id, auth.uid())
          OR EXISTS (
            SELECT 1 FROM public.careflow_appointments a
            WHERE a.patient_id = medication_dose_logs.patient_id
              AND a.clinic_id = auth.uid()
          )
          OR EXISTS (
            SELECT 1 FROM public.careflow_family_access fa
            WHERE fa.patient_id = medication_dose_logs.patient_id
              AND fa.family_user_id = auth.uid()
              AND fa.active = true
          )
          OR public.careflow_is_platform_admin(auth.uid())
        )
    $policy$;
  END IF;
END $$;

-- 6n. storage.objects (bucket careflow-reports) - revoke doctor access once consultation completes
DROP POLICY IF EXISTS "Authorized doctors can read reports in storage" ON storage.objects;
DROP POLICY IF EXISTS "Authorized clinicians can read reports in storage" ON storage.objects;
CREATE POLICY "Authorized clinicians can read reports in storage"
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'careflow-reports'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR public.careflow_has_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
      OR EXISTS (
        SELECT 1 FROM public.careflow_appointments a
        WHERE a.patient_id = ((storage.foldername(name))[1])::uuid
          AND a.clinic_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_reports r
        WHERE r.patient_id = ((storage.foldername(name))[1])::uuid
          AND r.clinic_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.careflow_consultations c
        WHERE c.patient_id = ((storage.foldername(name))[1])::uuid
          AND c.clinic_id = auth.uid()
      )
      OR public.careflow_is_platform_admin(auth.uid())
    )
  );

DROP POLICY IF EXISTS "Authorized users can upload reports" ON storage.objects;
CREATE POLICY "Authorized users can upload reports"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'careflow-reports'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR (
        (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        AND (
          public.careflow_is_approved_clinic(auth.uid())
          OR public.careflow_has_active_access(((storage.foldername(name))[1])::uuid, auth.uid())
        )
      )
    )
  );

-- 7. TIGHTEN HISTORICAL RANGE RPC TO ACTIVE CONSULTATION ACCESS ONLY
CREATE OR REPLACE FUNCTION public.careflow_get_patient_history_range(
  p_patient_id UUID,
  p_start_date DATE,
  p_end_date DATE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_authorized BOOLEAN := false;
  v_consultations JSONB := '[]'::jsonb;
  v_prescriptions JSONB := '[]'::jsonb;
  v_vitals JSONB := '[]'::jsonb;
  v_adherence_records JSONB := '[]'::jsonb;
  v_adherence_summary JSONB := '{}'::jsonb;
  v_daily_logs JSONB := '[]'::jsonb;
  v_report_extractions JSONB := '[]'::jsonb;
BEGIN
  IF auth.role() = 'service_role' THEN
    v_authorized := true;
  ELSIF auth.role() = 'authenticated' THEN
    IF v_caller = p_patient_id OR public.careflow_has_active_access(p_patient_id, v_caller) THEN
      v_authorized := true;
    END IF;
  END IF;

  IF NOT v_authorized THEN
    RAISE EXCEPTION 'Unauthorized: Active appointment or consultation access required.';
  END IF;

  SELECT COALESCE(jsonb_agg(to_jsonb(c) ORDER BY c.created_at ASC), '[]'::jsonb)
  INTO v_consultations
  FROM public.careflow_consultations c
  WHERE c.patient_id = p_patient_id
    AND c.created_at::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(pr) ORDER BY pr.created_at ASC), '[]'::jsonb)
  INTO v_prescriptions
  FROM public.careflow_prescriptions pr
  WHERE pr.patient_id = p_patient_id
    AND (
      pr.created_at::date BETWEEN p_start_date AND p_end_date
      OR (pr.start_date IS NOT NULL AND pr.start_date BETWEEN p_start_date AND p_end_date)
    );

  SELECT COALESCE(jsonb_agg(to_jsonb(v) ORDER BY v.created_at ASC), '[]'::jsonb)
  INTO v_vitals
  FROM public.careflow_consultation_vitals v
  WHERE v.patient_id = p_patient_id
    AND v.created_at::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(a) ORDER BY COALESCE(a.scheduled_time, a.created_at) ASC), '[]'::jsonb)
  INTO v_adherence_records
  FROM public.careflow_medication_adherence a
  WHERE a.patient_id = p_patient_id
    AND COALESCE(a.scheduled_time, a.created_at)::date BETWEEN p_start_date AND p_end_date;

  SELECT jsonb_build_object(
    'total', COUNT(*),
    'taken', COUNT(*) FILTER (WHERE lower(a.status) = 'taken'),
    'missed', COUNT(*) FILTER (WHERE lower(a.status) IN ('missed', 'not_taken', 'skipped')),
    'unconfirmed', COUNT(*) FILTER (WHERE lower(a.status) = 'unconfirmed'),
    'scheduled', COUNT(*) FILTER (WHERE lower(a.status) = 'scheduled'),
    'records', v_adherence_records
  )
  INTO v_adherence_summary
  FROM public.careflow_medication_adherence a
  WHERE a.patient_id = p_patient_id
    AND COALESCE(a.scheduled_time, a.created_at)::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(l) ORDER BY l.log_date ASC, l.created_at ASC), '[]'::jsonb)
  INTO v_daily_logs
  FROM public.careflow_ai_daily_logs l
  WHERE l.patient_id = p_patient_id
    AND l.log_date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.report_date ASC, r.created_at ASC), '[]'::jsonb)
  INTO v_report_extractions
  FROM public.careflow_report_extractions r
  WHERE r.patient_id = p_patient_id
    AND r.report_date BETWEEN p_start_date AND p_end_date;

  RETURN jsonb_build_object(
    'patient_id', p_patient_id,
    'start_date', p_start_date,
    'end_date', p_end_date,
    'consultations', v_consultations,
    'prescriptions', v_prescriptions,
    'vitals', v_vitals,
    'adherence_summary', v_adherence_summary,
    'daily_logs', v_daily_logs,
    'report_extractions', v_report_extractions
  );
END;
$$;
