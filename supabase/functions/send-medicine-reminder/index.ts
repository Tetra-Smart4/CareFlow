import { createClient } from "supabase";
import { isAuthorizedInternalRequest } from "../_shared/auth.ts";
import {
  getGoogleOAuth2AccessToken,
  loadServiceAccountFromEnv,
  sendFcmVisiblePush,
} from "../_shared/fcm.ts";

// ============================================================================
// CAREFLOW EDGE FUNCTION: send-medicine-reminder
// Checks pending medication_dose_logs past grace_minutes and dispatches
// privacy-first FCM HTTP v1 push notifications to the patient and linked
// emergency contacts — mirroring every sent alert into public.notifications.
// ============================================================================

interface DueDoseRow {
  log_id: string;
  reminder_id: string;
  patient_id: string;
  scheduled_at: string;
  medicine_name: string;
  dosage: string | null;
  meal_instruction: string | null;
  grace_minutes: number;
  timezone: string | null;
  patient_first_name: string | null;
}

function formatTimeForLocale(iso: string, timeZone: string | null): string {
  const tz = (timeZone || "Asia/Kolkata").trim() || "Asia/Kolkata";
  const dt = new Date(iso);
  if (Number.isNaN(dt.getTime())) return "scheduled";
  try {
    return new Intl.DateTimeFormat("en-US", {
      hour: "numeric",
      minute: "2-digit",
      hour12: true,
      timeZone: tz,
    }).format(dt);
  } catch {
    return new Intl.DateTimeFormat("en-US", {
      hour: "numeric",
      minute: "2-digit",
      hour12: true,
      timeZone: "Asia/Kolkata",
    }).format(dt);
  }
}

function last10Digits(raw: string): string {
  const digits = raw.replace(/\D/g, "");
  return digits.length >= 10 ? digits.slice(-10) : digits;
}

Deno.serve(async (req: Request) => {
  const correlationId = crypto.randomUUID();
  const corsHeaders = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type, x-cron-secret",
    "Content-Type": "application/json",
  };

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const cronSecret = Deno.env.get("CRON_SECRET") ?? "";

    if (!supabaseUrl || !supabaseServiceKey) {
      return new Response(
        JSON.stringify({
          error: "Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY.",
          correlation_id: correlationId,
        }),
        { status: 500, headers: corsHeaders },
      );
    }

    const isAuthorized = await isAuthorizedInternalRequest(req, {
      supabaseUrl,
      supabaseServiceKey,
      cronSecret,
    });

    if (!isAuthorized) {
      return new Response(
        JSON.stringify({
          error: "Unauthorized. Use service_role key or CRON_SECRET.",
          correlation_id: correlationId,
        }),
        { status: 401, headers: corsHeaders },
      );
    }

    const saResult = loadServiceAccountFromEnv();
    if (!saResult.account) {
      return new Response(
        JSON.stringify({
          error:
            "Missing or invalid FIREBASE_SERVICE_ACCOUNT_JSON secret in Supabase.",
          reason: saResult.reason,
          correlation_id: correlationId,
        }),
        { status: 503, headers: corsHeaders },
      );
    }
    const serviceAccount = saResult.account;

    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    const { data: dueRows, error: dueErr } = await supabase.rpc(
      "careflow_get_due_missed_dose_logs",
      { p_limit: 100 },
    );

    if (dueErr) {
      return new Response(
        JSON.stringify({
          error: `Failed to query due missed dose logs: ${dueErr.message}`,
          correlation_id: correlationId,
        }),
        { status: 500, headers: corsHeaders },
      );
    }

    const doses = (dueRows ?? []) as DueDoseRow[];
    if (doses.length === 0) {
      return new Response(
        JSON.stringify({
          success: true,
          processed: 0,
          patient_pushes_sent: 0,
          emergency_pushes_sent: 0,
          correlation_id: correlationId,
        }),
        { status: 200, headers: corsHeaders },
      );
    }

    const accessToken = await getGoogleOAuth2AccessToken(serviceAccount);

    let processed = 0;
    let patientPushesSent = 0;
    let emergencyPushesSent = 0;
    const errors: string[] = [];

    for (const dose of doses) {
      const nowIso = new Date().toISOString();
      const { data: claimed, error: claimErr } = await supabase
        .from("medication_dose_logs")
        .update({
          status: "missed",
          notified_missed_at: nowIso,
          reported_at: nowIso,
        })
        .eq("id", dose.log_id)
        .eq("status", "pending")
        .is("notified_missed_at", null)
        .select("id")
        .maybeSingle();

      if (claimErr || !claimed) continue;

      const formattedTime = formatTimeForLocale(dose.scheduled_at, dose.timezone);
      const firstName = (dose.patient_first_name || "Your family member").trim();
      const patientTitle = "\u23F0 Missed Dose Alert";
      const patientBody =
        `You haven't marked your ${formattedTime} tablet yet. Open CareFlow to update.`;

      // Check patient preference for medicine_reminders (defaults to true)
      const { data: patPref } = await supabase
        .from("notification_preferences")
        .select("medicine_reminders")
        .eq("user_id", dose.patient_id)
        .maybeSingle();
      const patientMuted = patPref?.medicine_reminders === false;

      // Mirror medicine_missed into unified public.notifications inbox and capture its ID
      let patientNotifId = "";
      try {
        const dedupeKey = `med_missed:${dose.log_id}`;
        const { data: upsertedNotif } = await supabase
          .from("notifications")
          .upsert(
            {
              user_id: dose.patient_id,
              type: "medicine_missed",
              category: "medicine_reminders",
              title: patientTitle,
              body: patientBody,
              target_screen: "medicine_tracker",
              target_id: dose.reminder_id,
              data_payload: {
                log_id: dose.log_id,
                reminder_id: dose.reminder_id,
                scheduled_at: dose.scheduled_at,
              },
              delivery_status: patientMuted ? "skipped_muted" : "pending",
              dedupe_key: dedupeKey,
            },
            { onConflict: "dedupe_key", ignoreDuplicates: true },
          )
          .select("id")
          .maybeSingle();

        if (upsertedNotif?.id) {
          patientNotifId = String(upsertedNotif.id);
        } else {
          const { data: existingNotif } = await supabase
            .from("notifications")
            .select("id")
            .eq("dedupe_key", dedupeKey)
            .maybeSingle();
          if (existingNotif?.id) patientNotifId = String(existingNotif.id);
        }
      } catch {
        // Non-fatal if unified table migration not yet pushed
      }

      // Patient FCM push
      const { data: patientTokenRows } = await supabase
        .from("user_fcm_tokens")
        .select("fcm_token")
        .eq("user_id", dose.patient_id);

      const patientTokens = new Set<string>(
        (patientTokenRows ?? [])
          .map((t: { fcm_token: string }) => t.fcm_token)
          .filter(Boolean),
      );

      let patientAnyDelivered = false;
      if (!patientMuted) {
        for (const fcmToken of patientTokens) {
          const res = await sendFcmVisiblePush({
            projectId: serviceAccount.project_id,
            accessToken,
            fcmToken,
            title: patientTitle,
            body: patientBody,
            channelId: "medicine_reminders",
            data: {
              notification_id: patientNotifId,
              type: "medicine_missed",
              category: "medicine_reminders",
              target_screen: "medicine_tracker",
              target_id: dose.reminder_id,
              route: "/patient/medications/reminder",
              log_id: dose.log_id,
              reminder_id: dose.reminder_id,
              scheduled_at: dose.scheduled_at,
            },
          });
          if (res.success) {
            patientPushesSent++;
            patientAnyDelivered = true;
          } else {
            errors.push(`patient:${dose.log_id}:${res.error}`);
            if (res.isInvalidToken) {
              await supabase
                .from("user_fcm_tokens")
                .delete()
                .eq("fcm_token", fcmToken);
            }
          }
        }
      }

      // Update mirrored notification delivery status honestly
      if (patientNotifId && !patientMuted) {
        try {
          await supabase
            .from("notifications")
            .update({
              delivery_status: patientAnyDelivered ? "sent" : "failed",
              sent_at: patientAnyDelivered ? nowIso : null,
            })
            .eq("id", patientNotifId);
        } catch {
          // Non-fatal
        }
      }

      // Legacy in-app table mirror (non-fatal)
      try {
        await supabase.from("careflow_notifications").insert({
          user_id: dose.patient_id,
          title: patientTitle,
          body: patientBody,
          message: patientBody,
          type: "medication_reminder",
          dose_id: dose.log_id,
          action_type: "missed_dose_alert",
          is_read: false,
        });
      } catch {
        // Non-fatal
      }

      // Linked emergency contacts & active family caregivers
      const emergencyUserIds = new Set<string>();
      let firstContactName: string | null = null;
      let firstContactPhone: string | null = null;

      const { data: emContacts } = await supabase
        .from("emergency_contacts")
        .select(
          "name, phone, caretaker_email, caretaker_user_id, notify_on_missed_dose",
        )
        .eq("patient_id", dose.patient_id)
        .or("notify_on_missed_dose.is.null,notify_on_missed_dose.eq.true");

      for (const ec of emContacts ?? []) {
        if (!firstContactName && ec.name) firstContactName = String(ec.name);
        if (!firstContactPhone && ec.phone) firstContactPhone = String(ec.phone);

        if (ec.caretaker_user_id) {
          emergencyUserIds.add(String(ec.caretaker_user_id));
        }

        // Check BOTH email (case-insensitive) AND normalized phone (last 10 digits)
        const email = String(ec.caretaker_email || "").trim().toLowerCase();
        if (email) {
          const { data: matchedEmail } = await supabase
            .from("profiles")
            .select("id")
            .ilike("email", email)
            .limit(5);
          for (const row of matchedEmail ?? []) {
            if (row?.id) emergencyUserIds.add(String(row.id));
          }
        }

        const phoneLast10 = last10Digits(String(ec.phone || ""));
        if (phoneLast10.length >= 10) {
          const { data: phoneCandidates } = await supabase
            .from("profiles")
            .select("id, phone")
            .ilike("phone", `%${phoneLast10}`)
            .limit(10);
          for (const row of phoneCandidates ?? []) {
            if (
              row?.id &&
              last10Digits(String(row.phone || "")) === phoneLast10
            ) {
              emergencyUserIds.add(String(row.id));
            }
          }
        }
      }

      try {
        const { data: familyLinks } = await supabase
          .from("careflow_family_access")
          .select("family_user_id")
          .eq("patient_id", dose.patient_id)
          .eq("active", true);
        for (const fl of familyLinks ?? []) {
          if (fl.family_user_id) emergencyUserIds.add(String(fl.family_user_id));
        }
      } catch {
        // Non-fatal
      }

      emergencyUserIds.delete(dose.patient_id);

      let emergencyNotified = false;
      if (emergencyUserIds.size > 0) {
        const emBody =
          `${firstName} missed their scheduled ${formattedTime} medicine reminder.`;

        const { data: emTokenRows } = await supabase
          .from("user_fcm_tokens")
          .select("user_id, fcm_token")
          .in("user_id", Array.from(emergencyUserIds));

        const tokensByEmUser = new Map<string, Set<string>>();
        for (const t of emTokenRows ?? []) {
          const uid = String(t.user_id || "");
          const tok = String(t.fcm_token || "");
          if (!uid || !tok || patientTokens.has(tok)) continue;
          if (!tokensByEmUser.has(uid)) {
            tokensByEmUser.set(uid, new Set<string>());
          }
          tokensByEmUser.get(uid)!.add(tok);
        }

        // Send per emergency user so each push carries its own notification_id
        for (const emUserId of emergencyUserIds) {
          let emNotifId = "";
          const emDedupeKey = `med_emerg:${dose.log_id}:${emUserId}`;
          try {
            const { data: upsertedEm } = await supabase
              .from("notifications")
              .upsert(
                {
                  user_id: emUserId,
                  dependent_patient_id: dose.patient_id,
                  type: "medicine_emergency",
                  category: "medicine_reminders",
                  title: "CareFlow Alert",
                  body: emBody,
                  target_screen: "notifications_inbox",
                  target_id: dose.log_id,
                  data_payload: {
                    scheduled_at: dose.scheduled_at,
                  },
                  delivery_status: "pending",
                  dedupe_key: emDedupeKey,
                },
                { onConflict: "dedupe_key", ignoreDuplicates: true },
              )
              .select("id")
              .maybeSingle();

            if (upsertedEm?.id) {
              emNotifId = String(upsertedEm.id);
            } else {
              const { data: existingEm } = await supabase
                .from("notifications")
                .select("id")
                .eq("dedupe_key", emDedupeKey)
                .maybeSingle();
              if (existingEm?.id) emNotifId = String(existingEm.id);
            }
          } catch {
            // Non-fatal
          }

          const userTokens = tokensByEmUser.get(emUserId) ?? new Set<string>();
          let userPushDelivered = false;

          for (const fcmToken of userTokens) {
            const res = await sendFcmVisiblePush({
              projectId: serviceAccount.project_id,
              accessToken,
              fcmToken,
              title: "CareFlow Alert",
              body: emBody,
              channelId: "medicine_reminders",
              data: {
                notification_id: emNotifId,
                type: "medicine_emergency",
                category: "medicine_reminders",
                target_screen: "notifications_inbox",
                route: "/patient/notifications",
                scheduled_at: dose.scheduled_at,
              },
            });
            if (res.success) {
              emergencyPushesSent++;
              emergencyNotified = true;
              userPushDelivered = true;
            } else {
              errors.push(`emergency:${dose.log_id}:${res.error}`);
              if (res.isInvalidToken) {
                await supabase
                  .from("user_fcm_tokens")
                  .delete()
                  .eq("fcm_token", fcmToken);
              }
            }
          }

          // Honest status: only 'sent' when at least one FCM push succeeded
          if (emNotifId) {
            try {
              await supabase
                .from("notifications")
                .update({
                  delivery_status: userPushDelivered ? "sent" : "failed",
                  sent_at: userPushDelivered ? nowIso : null,
                })
                .eq("id", emNotifId);
            } catch {
              // Non-fatal
            }
          }

          try {
            await supabase.from("careflow_notifications").insert({
              user_id: emUserId,
              title: "CareFlow Alert",
              body: emBody,
              message: emBody,
              type: "caregiver_alert",
              action_type: "missed_dose_alert",
              is_read: false,
            });
          } catch {
            // Non-fatal
          }
        }
      }

      if (emergencyNotified || firstContactName || firstContactPhone) {
        await supabase
          .from("medication_dose_logs")
          .update({
            caretaker_notified: emergencyNotified,
            caretaker_name: firstContactName,
            caretaker_phone: firstContactPhone,
          })
          .eq("id", dose.log_id);
      }

      processed++;
    }

    return new Response(
      JSON.stringify({
        success: true,
        processed,
        patient_pushes_sent: patientPushesSent,
        emergency_pushes_sent: emergencyPushesSent,
        errors: errors.length > 0 ? errors : undefined,
        correlation_id: correlationId,
      }),
      { status: 200, headers: corsHeaders },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({
        error: err instanceof Error ? err.message : String(err),
        correlation_id: correlationId,
      }),
      { status: 500, headers: corsHeaders },
    );
  }
});
