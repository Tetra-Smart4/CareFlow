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

async function safeDeleteWhere(
  // deno-lint-ignore no-explicit-any
  adminClient: any,
  table: string,
  column: string,
  value: string,
) {
  try {
    await adminClient.from(table).delete().eq(column, value);
  } catch {
    // Ignore optional tables or zero-row cases
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");

    if (!supabaseUrl || !serviceRoleKey || !anonKey) {
      return jsonResponse({ error: "Supabase server configuration is missing." }, 500);
    }

    const authorization = req.headers.get("Authorization") ?? "";
    const accessToken = authorization.replace(/^Bearer\s+/i, "").trim();
    if (!accessToken) {
      return jsonResponse({ error: "Authorization token is required." }, 401);
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: `Bearer ${accessToken}` } },
    });

    const {
      data: { user: caller },
      error: userError,
    } = await userClient.auth.getUser(accessToken);

    if (userError || !caller) {
      return jsonResponse({ error: "Invalid or expired login session." }, 401);
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    // Strict check: only platform_admin can invoke this function
    const { data: callerProfile, error: callerError } = await adminClient
      .from("profiles")
      .select("id, role, full_name")
      .eq("id", caller.id)
      .maybeSingle();

    if (callerError || !callerProfile) {
      return jsonResponse({ error: "Caller profile not found." }, 403);
    }

    if (String(callerProfile.role ?? "").toLowerCase() !== "platform_admin") {
      return jsonResponse(
        { error: "Forbidden: Platform Admin privileges required." },
        403,
      );
    }

    const body = await req.json();
    const action = String(body.action ?? "").trim();
    const targetId = String(body.user_id ?? body.target_id ?? "").trim();
    const clinicId = body.clinic_id ? String(body.clinic_id).trim() : null;
    const reason = body.reason ? String(body.reason).trim() : null;
    const nowIso = new Date().toISOString();

    if (!action || !targetId) {
      return jsonResponse({ error: "action and target_id/user_id are required." }, 400);
    }

    // ---------------------------------------------------------
    // 1. CLINIC APPROVAL / SUSPENSION ACTIONS
    // ---------------------------------------------------------
    if (action === "approve_clinic" || action === "reactivate_clinic") {
      const { error } = await adminClient
        .from("clinics")
        .update({
          status: "approved",
          is_approved: true,
          approved_at: nowIso,
          rejection_reason: null,
        })
        .eq("id", targetId);

      if (error) {
        return jsonResponse({ error: error.message }, 400);
      }

      const { error: profileErr } = await adminClient
        .from("profiles")
        .update({ status: "approved" })
        .eq("id", targetId);

      if (profileErr) {
        return jsonResponse({ error: profileErr.message }, 400);
      }

      await adminClient
        .from("careflow_notifications")
        .update({ is_read: true })
        .eq("reference_id", targetId)
        .eq("type", "clinic_registration");

      await adminClient.from("careflow_notifications").insert({
        user_id: targetId,
        title: "Clinic Approved",
        body: "Your clinic has been approved by Platform Administration and is now operational.",
        type: "system",
        is_read: false,
      });

      await adminClient.from("careflow_audit_logs").insert({
        actor_id: caller.id,
        action: action.toUpperCase(),
        resource_type: "clinics",
        resource_id: targetId,
        metadata: { status: "approved", is_approved: true },
      });

      return jsonResponse({ success: true, status: "approved", is_approved: true });
    }

    if (action === "reject_clinic" || action === "suspend_clinic") {
      const nextStatus = action === "reject_clinic" ? "rejected" : "suspended";
      const note =
        reason ||
        (nextStatus === "rejected"
          ? "Clinic registration did not meet platform verification requirements."
          : "Clinic account suspended by Platform Administration.");

      const { error } = await adminClient
        .from("clinics")
        .update({
          status: nextStatus,
          is_approved: false,
          rejection_reason: note,
        })
        .eq("id", targetId);

      if (error) {
        return jsonResponse({ error: error.message }, 400);
      }

      const { error: profileErr } = await adminClient
        .from("profiles")
        .update({ status: nextStatus })
        .eq("id", targetId);

      if (profileErr) {
        return jsonResponse({ error: profileErr.message }, 400);
      }

      await adminClient
        .from("careflow_notifications")
        .update({ is_read: true })
        .eq("reference_id", targetId)
        .eq("type", "clinic_registration");

      await adminClient.from("careflow_notifications").insert({
        user_id: targetId,
        title: nextStatus === "rejected" ? "Clinic Registration Declined" : "Clinic Account Suspended",
        body: note,
        type: "system",
        is_read: false,
      });

      await adminClient.from("careflow_audit_logs").insert({
        actor_id: caller.id,
        action: action.toUpperCase(),
        resource_type: "clinics",
        resource_id: targetId,
        metadata: { status: nextStatus, is_approved: false, reason: note },
      });

      return jsonResponse({ success: true, status: nextStatus, is_approved: false });
    }

    // ---------------------------------------------------------
    // 2. DOCTOR APPROVAL / REJECTION / SUSPENSION ACTIONS
    // ---------------------------------------------------------
    if (action === "approve_doctor" || action === "reactivate_doctor") {
      await adminClient
        .from("profiles")
        .update({ status: "active" })
        .eq("id", targetId);

      const { error: docErr } = await adminClient
        .from("doctors")
        .update({
          approval_status: "approved",
          approved_at: nowIso,
          approved_by: caller.id,
          rejection_reason: null,
          is_available: true,
        })
        .eq("id", targetId);

      if (docErr) {
        return jsonResponse({ error: docErr.message }, 400);
      }

      let linkQuery = adminClient
        .from("clinic_doctors")
        .update({
          active: true,
          status: "active",
          is_available: true,
          activated_at: nowIso,
          deactivated_at: null,
        })
        .eq("doctor_id", targetId);

      if (clinicId) {
        linkQuery = linkQuery.eq("clinic_id", clinicId);
      }
      await linkQuery;

      await adminClient.from("careflow_notifications").insert({
        user_id: targetId,
        title: "Doctor Account Approved",
        body: "Platform Administration approved your doctor profile. You can now sign in and accept consultations.",
        type: "system",
        is_read: false,
      });

      await adminClient.from("careflow_audit_logs").insert({
        actor_id: caller.id,
        action: action.toUpperCase(),
        resource_type: "doctors",
        resource_id: targetId,
        metadata: { clinic_id: clinicId, status: "approved" },
      });

      return jsonResponse({ success: true, status: "approved" });
    }

    if (action === "reject_doctor" || action === "suspend_doctor") {
      const nextStatus = action === "reject_doctor" ? "rejected" : "suspended";
      const note =
        reason ||
        (nextStatus === "rejected"
          ? "Doctor request rejected by Platform Administration."
          : "Doctor account suspended by Platform Administration.");

      await adminClient
        .from("profiles")
        .update({ status: nextStatus })
        .eq("id", targetId);

      const { error: docErr } = await adminClient
        .from("doctors")
        .update({
          approval_status: nextStatus,
          rejection_reason: note,
          is_available: false,
        })
        .eq("id", targetId);

      if (docErr) {
        return jsonResponse({ error: docErr.message }, 400);
      }

      let linkQuery = adminClient
        .from("clinic_doctors")
        .update({
          active: false,
          status: nextStatus,
          is_available: false,
          deactivated_at: nowIso,
        })
        .eq("doctor_id", targetId);

      if (clinicId) {
        linkQuery = linkQuery.eq("clinic_id", clinicId);
      }
      await linkQuery;

      await adminClient.from("careflow_notifications").insert({
        user_id: targetId,
        title: nextStatus === "rejected" ? "Doctor Approval Declined" : "Doctor Account Suspended",
        body: note,
        type: "system",
        is_read: false,
      });

      await adminClient.from("careflow_audit_logs").insert({
        actor_id: caller.id,
        action: action.toUpperCase(),
        resource_type: "doctors",
        resource_id: targetId,
        metadata: { clinic_id: clinicId, status: nextStatus, reason: note },
      });

      return jsonResponse({ success: true, status: nextStatus });
    }

    // ---------------------------------------------------------
    // 3. EDIT BASIC DETAILS (CLINIC / DOCTOR / PATIENT)
    // ---------------------------------------------------------
    if (action === "update_user_details") {
      const updates = (body.updates && typeof body.updates === "object")
        ? body.updates as Record<string, unknown>
        : {};

      const profilePatch: Record<string, unknown> = {};
      if (typeof updates.full_name === "string" && updates.full_name.trim()) {
        profilePatch.full_name = updates.full_name.trim();
      }
      if (typeof updates.phone === "string") {
        profilePatch.phone = updates.phone.trim() || null;
      }
      if (typeof updates.city === "string") {
        profilePatch.city = updates.city.trim() || null;
      }
      if (typeof updates.status === "string" && updates.status.trim()) {
        profilePatch.status = updates.status.trim().toLowerCase();
      }

      if (Object.keys(profilePatch).length > 0) {
        const { error } = await adminClient
          .from("profiles")
          .update(profilePatch)
          .eq("id", targetId);
        if (error) return jsonResponse({ error: error.message }, 400);
      }

      const { data: targetProfile } = await adminClient
        .from("profiles")
        .select("role")
        .eq("id", targetId)
        .maybeSingle();

      const role = String(targetProfile?.role ?? "").toLowerCase();

      if (role === "clinic" || role === "admin") {
        const clinicPatch: Record<string, unknown> = {};
        if (typeof updates.clinic_name === "string" && updates.clinic_name.trim()) {
          clinicPatch.name = updates.clinic_name.trim();
        } else if (typeof updates.full_name === "string" && updates.full_name.trim()) {
          clinicPatch.name = updates.full_name.trim();
        }
        if (typeof updates.phone === "string") {
          clinicPatch.phone = updates.phone.trim() || null;
        }
        if (typeof updates.city === "string") {
          clinicPatch.city = updates.city.trim() || null;
        }
        if (typeof updates.address === "string") {
          clinicPatch.address = updates.address.trim() || null;
        }
        if (Object.keys(clinicPatch).length > 0) {
          await adminClient.from("clinics").update(clinicPatch).eq("id", targetId);
        }
      } else if (role === "doctor") {
        const doctorPatch: Record<string, unknown> = {};
        if (typeof updates.specialization === "string" && updates.specialization.trim()) {
          doctorPatch.specialization = updates.specialization.trim();
        }
        if (typeof updates.qualification === "string") {
          doctorPatch.qualification = updates.qualification.trim() || null;
        }
        if (updates.consultation_fee !== undefined && updates.consultation_fee !== null) {
          const fee = Number(updates.consultation_fee);
          if (Number.isFinite(fee)) doctorPatch.consultation_fee = fee;
        }
        if (Object.keys(doctorPatch).length > 0) {
          await adminClient.from("doctors").update(doctorPatch).eq("id", targetId);
        }
      }

      await adminClient.from("careflow_audit_logs").insert({
        actor_id: caller.id,
        action: "ADMIN_UPDATE_USER",
        resource_type: "profiles",
        resource_id: targetId,
        metadata: updates,
      });

      return jsonResponse({ success: true, message: "User details updated." });
    }

    // ---------------------------------------------------------
    // 4. DELETE USER ACCOUNT (STORAGE + DB CASCADE + AUTH.USERS)
    // ---------------------------------------------------------
    if (action === "delete_user") {
      if (targetId === caller.id) {
        return jsonResponse({ error: "Cannot delete your own Platform Admin account." }, 400);
      }

      const { data: targetProfile } = await adminClient
        .from("profiles")
        .select("id, role, full_name, email")
        .eq("id", targetId)
        .maybeSingle();

      if (String(targetProfile?.role ?? "").toLowerCase() === "platform_admin") {
        return jsonResponse({ error: "Cannot delete a Platform Admin account." }, 403);
      }

      // 4a. Clean storage folder `${targetId}/...` in careflow-reports
      try {
        const { data: objects } = await adminClient.storage
          .from("careflow-reports")
          .list(targetId, { limit: 100 });
        if (objects && objects.length > 0) {
          const paths = objects.map((obj: { name: string }) => `${targetId}/${obj.name}`);
          await adminClient.storage.from("careflow-reports").remove(paths);
        }
      } catch {
        // Storage cleanup best-effort
      }

      // 4b. Delete dependent clinical/relational rows cleanly as service_role
      await safeDeleteWhere(adminClient, "careflow_scheduled_doses", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_medication_adherence", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_report_extractions", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_reports", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_reports", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_reports", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_consultation_vitals", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_consultation_vitals", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_consultation_vitals", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_prescriptions", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_prescriptions", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_prescriptions", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_consultations", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_consultations", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_consultations", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_followups", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_followups", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_appointments", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_appointments", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_appointments", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_ai_daily_logs", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_ai_memory", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_access_grants", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_access_grants", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_clinic_fees", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_clinic_fees", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_availability", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_availability", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_doctor_exceptions", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_queue_counters", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_inventory_items", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "careflow_notifications", "user_id", targetId);
      await safeDeleteWhere(adminClient, "emergency_contacts", "patient_id", targetId);
      await safeDeleteWhere(adminClient, "clinic_doctors", "doctor_id", targetId);
      await safeDeleteWhere(adminClient, "clinic_doctors", "clinic_id", targetId);
      await safeDeleteWhere(adminClient, "doctors", "id", targetId);
      await safeDeleteWhere(adminClient, "clinics", "id", targetId);
      await safeDeleteWhere(adminClient, "patients", "id", targetId);
      await safeDeleteWhere(adminClient, "profiles", "id", targetId);

      // 4c. Delete auth.users record
      const { error: authDelErr } = await adminClient.auth.admin.deleteUser(targetId);
      if (authDelErr && !authDelErr.message.toLowerCase().includes("not found")) {
        return jsonResponse(
          { error: `DB records removed, auth user deletion failed: ${authDelErr.message}` },
          400,
        );
      }

      await adminClient.from("careflow_audit_logs").insert({
        actor_id: caller.id,
        action: "ADMIN_DELETE_USER",
        resource_type: "auth.users",
        resource_id: targetId,
        metadata: {
          deleted_role: targetProfile?.role ?? null,
          deleted_email: targetProfile?.email ?? null,
        },
      });

      return jsonResponse({ success: true, message: "Account permanently deleted." });
    }

    return jsonResponse({ error: `Unsupported action: ${action}` }, 400);
  } catch (error) {
    return jsonResponse(
      {
        error: "Unexpected server error.",
        details: error instanceof Error ? error.message : String(error),
      },
      500,
    );
  }
});
