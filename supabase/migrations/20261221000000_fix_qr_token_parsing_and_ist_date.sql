-- Harden careflow_clinic_scan_qr to accept TEXT/UUID/JSON QR payloads and match IST/UTC dates
DROP FUNCTION IF EXISTS public.careflow_clinic_scan_qr(UUID, UUID);
DROP FUNCTION IF EXISTS public.careflow_clinic_scan_qr(TEXT, UUID);

CREATE OR REPLACE FUNCTION public.careflow_clinic_scan_qr(p_qr_token TEXT, p_clinic_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clean_token TEXT;
  v_appointment RECORD;
  v_token INT;
  v_patient_name TEXT;
  v_is_authorized BOOLEAN := false;
  v_ist_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  v_clean_token := COALESCE(
    substring(trim(COALESCE(p_qr_token, '')) FROM '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'),
    trim(COALESCE(p_qr_token, ''))
  );

  IF v_clean_token = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Empty QR code scanned.');
  END IF;

  SELECT * INTO v_appointment
  FROM public.careflow_appointments
  WHERE qr_token::text = v_clean_token
     OR id::text = v_clean_token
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
  END IF;

  IF v_appointment.clinic_id != p_clinic_id THEN
    RETURN jsonb_build_object('success', false, 'message', 'Access denied. Appointment does not belong to this clinic.');
  END IF;

  IF v_appointment.appointment_date IS NOT NULL
     AND v_appointment.appointment_date NOT IN (CURRENT_DATE, v_ist_today) THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', format('Appointment is scheduled for %s (today is %s).', v_appointment.appointment_date, v_ist_today)
    );
  END IF;

  IF lower(COALESCE(v_appointment.status, '')) IN ('cancelled', 'rejected') THEN
    RETURN jsonb_build_object('success', false, 'message', 'Check-in rejected. Appointment is cancelled.');
  END IF;

  IF lower(COALESCE(v_appointment.status, '')) IN ('checked_in', 'waiting', 'called', 'in_consultation', 'completed') THEN
    RETURN jsonb_build_object(
      'success', true,
      'already_checked_in', true,
      'appointment_id', v_appointment.id,
      'token_number', COALESCE(v_appointment.token_number, 1),
      'patient_id', v_appointment.patient_id,
      'doctor_id', v_appointment.doctor_id,
      'clinic_id', v_appointment.clinic_id,
      'message', 'Appointment already checked in.'
    );
  END IF;

  UPDATE public.careflow_queue_counters
  SET current_token = current_token + 1, updated_at = now()
  WHERE clinic_id = p_clinic_id
  RETURNING current_token INTO v_token;

  IF v_token IS NULL THEN
    BEGIN
      INSERT INTO public.careflow_queue_counters (clinic_id, current_token, now_serving, updated_at)
      VALUES (p_clinic_id, 1, 0, now())
      RETURNING current_token INTO v_token;
    EXCEPTION WHEN unique_violation THEN
      UPDATE public.careflow_queue_counters
      SET current_token = current_token + 1, updated_at = now()
      WHERE clinic_id = p_clinic_id
      RETURNING current_token INTO v_token;
    END;
  END IF;

  UPDATE public.careflow_appointments
  SET status = 'checked_in',
      token_number = v_token,
      checked_in_at = now()
  WHERE id = v_appointment.id;

  SELECT full_name INTO v_patient_name
  FROM public.profiles
  WHERE id = v_appointment.patient_id;

  RETURN jsonb_build_object(
    'success', true,
    'appointment_id', v_appointment.id,
    'token_number', v_token,
    'patient_id', v_appointment.patient_id,
    'patient_name', COALESCE(v_patient_name, 'Patient'),
    'doctor_id', v_appointment.doctor_id,
    'clinic_id', v_appointment.clinic_id,
    'queue_status', 'checked_in'
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.careflow_clinic_scan_qr(TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.careflow_clinic_scan_qr(TEXT, UUID) TO authenticated, service_role;

notify pgrst, 'reload schema';
