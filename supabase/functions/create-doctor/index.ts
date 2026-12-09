import { createClient } from "supabase";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

function jsonResponse(
  body: Record<string, unknown>,
  status = 200,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: corsHeaders,
  });
}

Deno.serve(async (req: Request) => {
  // Handle browser preflight request.
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      status: 200,
      headers: corsHeaders,
    });
  }

  if (req.method !== "POST") {
    return jsonResponse(
      {
        error: "Only POST requests are allowed.",
      },
      405,
    );
  }

  try {
    // ---------------------------------------------------------
    // 1. Read Supabase environment variables
    // ---------------------------------------------------------

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");

    if (!supabaseUrl || !serviceRoleKey || !anonKey) {
      return jsonResponse(
        {
          error: "Supabase server configuration is missing.",
        },
        500,
      );
    }

    // ---------------------------------------------------------
    // 2. Read the logged-in clinic's access token
    // ---------------------------------------------------------

    const authorization = req.headers.get("Authorization");

    if (!authorization) {
      return jsonResponse(
        {
          error: "Authorization header is required.",
        },
        401,
      );
    }

    const accessToken = authorization.replace(/^Bearer\s+/i, "").trim();

    if (!accessToken) {
      return jsonResponse(
        {
          error: "Invalid authorization token.",
        },
        401,
      );
    }

    // ---------------------------------------------------------
    // 3. Create client using the user's token
    // ---------------------------------------------------------

    const userClient = createClient(
      supabaseUrl,
      anonKey,
      {
        global: {
          headers: {
            Authorization: `Bearer ${accessToken}`,
          },
        },
      },
    );

    const {
      data: {
        user,
      },
      error: userError,
    } = await userClient.auth.getUser(accessToken);

    if (userError || !user) {
      return jsonResponse(
        {
          error: "Your login session is invalid or expired.",
        },
        401,
      );
    }

    // ---------------------------------------------------------
    // 4. Create service-role client
    //
    // This client is ONLY inside the Edge Function.
    // It must NEVER be placed inside Flutter.
    // ---------------------------------------------------------

    const adminClient = createClient(
      supabaseUrl,
      serviceRoleKey,
      {
        auth: {
          autoRefreshToken: false,
          persistSession: false,
        },
      },
    );

    // ---------------------------------------------------------
    // 5. Verify that the caller is a clinic
    // ---------------------------------------------------------

    const {
      data: clinicProfile,
      error: clinicProfileError,
    } = await adminClient
      .from("profiles")
      .select("id, full_name, role, clinic_name")
      .eq("id", user.id)
      .maybeSingle();

    if (clinicProfileError) {
      return jsonResponse(
        {
          error: "Unable to verify clinic profile.",
          details: clinicProfileError.message,
        },
        500,
      );
    }

    if (!clinicProfile) {
      return jsonResponse(
        {
          error: "Clinic profile not found.",
        },
        403,
      );
    }

    if (!["clinic", "admin"].includes(String(clinicProfile.role ?? "").toLowerCase())) {
      return jsonResponse(
        {
          error: "Only clinic accounts can add doctors.",
        },
        403,
      );
    }

    // ---------------------------------------------------------
    // 6. Verify that the clinic exists and is approved
    // ---------------------------------------------------------

    const {
      data: clinic,
      error: clinicError,
    } = await adminClient
      .from("clinics")
      .select("id, status, is_approved, name")
      .or(`id.eq.${user.id},owner_id.eq.${user.id},user_id.eq.${user.id}`)
      .limit(1)
      .maybeSingle();

    if (clinicError) {
      return jsonResponse(
        {
          error: "Unable to verify clinic.",
          details: clinicError.message,
        },
        500,
      );
    }

    if (!clinic) {
      return jsonResponse(
        {
          error: "Clinic record was not found.",
        },
        403,
      );
    }

    const clinicApproved =
      clinic.is_approved === true ||
      String(clinic.status ?? "").toLowerCase() === "approved";

    if (!clinicApproved) {
      return jsonResponse(
        {
          error:
            "Your clinic must be approved by platform administration before creating doctor accounts.",
        },
        403,
      );
    }

    // ---------------------------------------------------------
    // 7. Read doctor information from request
    // ---------------------------------------------------------

    const body = await req.json();

    const fullName = String(body.full_name ?? "").trim();
    const email = String(body.email ?? "").trim().toLowerCase();
    const phone = String(body.phone ?? "").trim();
    const specialization = String(body.specialization ?? "").trim();
    const qualification = String(body.qualification ?? "").trim();
    const registrationNumber = String(body.registration_number ?? "").trim();
    const bio = String(body.bio ?? "").trim();
    const rawPassword = typeof body.password === "string" ? body.password.trim() : "";

    const experience =
      body.experience === null ||
      body.experience === undefined ||
      body.experience === ""
        ? null
        : Number(body.experience);

    const consultationFee =
      body.consultation_fee === null ||
      body.consultation_fee === undefined ||
      body.consultation_fee === ""
        ? null
        : Number(body.consultation_fee);

    // ---------------------------------------------------------
    // 8. Validate required fields
    // ---------------------------------------------------------

    if (!fullName) {
      return jsonResponse(
        {
          error: "Doctor name is required.",
        },
        400,
      );
    }

    if (!email) {
      return jsonResponse(
        {
          error: "Doctor email is required.",
        },
        400,
      );
    }

    if (!specialization) {
      return jsonResponse(
        {
          error: "Doctor specialization is required.",
        },
        400,
      );
    }

    if (rawPassword && rawPassword.length < 6) {
      return jsonResponse(
        {
          error: "Initial password must be at least 6 characters.",
        },
        400,
      );
    }

    if (experience !== null && !Number.isFinite(experience)) {
      return jsonResponse(
        {
          error: "Experience must be a valid number.",
        },
        400,
      );
    }

    if (
      consultationFee !== null &&
      !Number.isFinite(consultationFee)
    ) {
      return jsonResponse(
        {
          error: "Consultation fee must be a valid number.",
        },
        400,
      );
    }

    // ---------------------------------------------------------
    // 9. Create doctor's Supabase Auth account with clinic-set initial password
    // ---------------------------------------------------------

    const initialPassword =
      rawPassword ||
      `CF#${crypto.randomUUID().replaceAll("-", "").slice(0, 8)}!`;

    const {
      data: createdAuth,
      error: authCreateError,
    } = await adminClient.auth.admin.createUser({
      email,
      password: initialPassword,
      email_confirm: true,
      user_metadata: {
        full_name: fullName,
        role: "doctor",
        clinic_id: user.id,
        clinic_name: clinic.name ?? clinicProfile.clinic_name ?? null,
        specialization,
      },
    });

    if (authCreateError || !createdAuth.user) {
      return jsonResponse(
        {
          error: "Unable to create doctor account.",
          details: authCreateError?.message ?? "Unknown error.",
        },
        400,
      );
    }

    const doctorUserId = createdAuth.user.id;

    // ---------------------------------------------------------
    // 10. Create doctor profile (pending Platform Admin approval)
    // ---------------------------------------------------------

    const { error: profileInsertError } = await adminClient
      .from("profiles")
      .insert({
        id: doctorUserId,
        full_name: fullName,
        email: email,
        role: "doctor",
        status: "pending",
        phone: phone || null,
        qualification: qualification || null,
        registration_number: registrationNumber || null,
      });

    if (profileInsertError) {
      await adminClient.auth.admin.deleteUser(doctorUserId);

      return jsonResponse(
        {
          error: "Unable to create doctor profile.",
          details: profileInsertError.message,
        },
        400,
      );
    }

    // ---------------------------------------------------------
    // 11. Generate internal doctor ID
    // ---------------------------------------------------------

    const doctorId =
      `DOC-${crypto.randomUUID().replaceAll("-", "").slice(0, 8).toUpperCase()}`;

    // ---------------------------------------------------------
    // 12. Create doctor record (approval_status = pending_admin)
    // ---------------------------------------------------------

    const { error: doctorInsertError } = await adminClient
      .from("doctors")
      .insert({
        id: doctorUserId,
        doctor_id: doctorId,
        specialization: specialization,
        qualification: qualification || null,
        registration_number: registrationNumber || null,
        bio: bio || null,
        experience: experience,
        consultation_fee: consultationFee,
        is_available: false,
        approval_status: "pending_admin",
      });

    if (doctorInsertError) {
      await adminClient
        .from("profiles")
        .delete()
        .eq("id", doctorUserId);

      await adminClient.auth.admin.deleteUser(doctorUserId);

      return jsonResponse(
        {
          error: "Unable to create doctor record.",
          details: doctorInsertError.message,
        },
        400,
      );
    }

    // ---------------------------------------------------------
    // 13. Assign doctor to the clinic as pending_admin (hidden until Platform Admin approves)
    // ---------------------------------------------------------

    const nowIso = new Date().toISOString();
    const { error: assignmentError } = await adminClient
      .from("clinic_doctors")
      .insert({
        clinic_id: clinic.id,
        doctor_id: doctorUserId,
        active: false,
        status: "pending_admin",
        is_available: false,
        consultation_fee: consultationFee,
        activated_at: null,
      });

    if (assignmentError) {
      await adminClient
        .from("doctors")
        .delete()
        .eq("id", doctorUserId);

      await adminClient
        .from("profiles")
        .delete()
        .eq("id", doctorUserId);

      await adminClient.auth.admin.deleteUser(doctorUserId);

      return jsonResponse(
        {
          error: "Unable to assign doctor to clinic.",
          details: assignmentError.message,
        },
        400,
      );
    }

    if (consultationFee !== null) {
      await adminClient
        .from("careflow_doctor_clinic_fees")
        .upsert({
          clinic_id: clinic.id,
          doctor_id: doctorUserId,
          approved_fee: consultationFee,
          proposed_fee: consultationFee,
          proposal_status: "approved",
          reviewed_at: nowIso,
          reviewed_by: user.id,
        }, { onConflict: "clinic_id,doctor_id" });
    }

    // ---------------------------------------------------------
    // 14. Success (return credentials so Clinic can share once Platform Admin approves)
    // ---------------------------------------------------------

    return jsonResponse({
      success: true,
      message:
        "Doctor account submitted for Platform Admin approval. Once approved in the Platform Control Panel, the doctor can log in immediately using these credentials.",
      doctor: {
        id: doctorUserId,
        doctor_id: doctorId,
        full_name: fullName,
        email: email,
        initial_password: initialPassword,
        phone: phone || null,
        specialization: specialization,
        qualification: qualification || null,
        registration_number: registrationNumber || null,
        experience: experience,
        consultation_fee: consultationFee,
        clinic_id: clinic.id,
        status: "pending_admin",
        approval_status: "pending_admin",
      },
    });
  } catch (error) {
    return jsonResponse(
      {
        error: "Unexpected server error.",
        details:
          error instanceof Error
            ? error.message
            : String(error),
      },
      500,
    );
  }
});