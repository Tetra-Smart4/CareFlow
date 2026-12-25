import { createClient } from "supabase";
import { isAuthorizedInternalRequest } from "../_shared/auth.ts";
import {
  getGoogleOAuth2AccessToken,
  loadServiceAccountFromEnv,
  sendFcmSilentDataPush,
  sendFcmVisiblePush,
} from "../_shared/fcm.ts";
import {
  formatMissedDoseRelationshipCopy,
  last10Digits,
  normalizePhoneIn,
} from "../_shared/phone.ts";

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

interface CaretakerRecipient {
  userId: string;
  contactName: string | null;
  relationship: string | null;
  patientRelationLabel: string | null;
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
      // Defense-in-depth: re-verify parent reminder is still active, not paused,
      // not removed/deleted, and not a pre-resume historical dose.
      let { data: remState, error: remErr } = await supabase
        .from("medication_reminders")
        .select("is_active, removed_at, deleted_at, resumed_at")
        .eq("id", dose.reminder_id)
        .maybeSingle();

      if (remErr && String(remErr.message || "").toLowerCase().includes("column")) {
        const fb = await supabase
          .from("medication_reminders")
          .select("is_active, removed_at")
          .eq("id", dose.reminder_id)
          .maybeSingle();
        remState = fb.data as typeof remState;
        remErr = fb.error;
      }

      if (remErr || !remState || remState.is_active !== true) {
        continue;
      }
      if (remState.removed_at || remState.deleted_at) {
        continue;
      }
      if (
        remState.resumed_at &&
        new Date(dose.scheduled_at).getTime() <
          new Date(String(remState.resumed_at)).getTime()
      ) {
        continue;
      }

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

      // Resolve patient's full name & canonical phone for caretaker direct call
      let patientFullName = (dose.patient_first_name || "Your family member").trim();
      let patientPhone = "";
      try {
        const { data: patProfile } = await supabase
          .from("profiles")
          .select("full_name, phone, phone_normalized")
          .eq("id", dose.patient_id)
          .maybeSingle();
        if (patProfile?.full_name) {
          const full = String(patProfile.full_name).trim();
          if (full) patientFullName = full;
        }
        const rawPhone = String(
          patProfile?.phone_normalized || patProfile?.phone || "",
        ).trim();
        patientPhone = normalizePhoneIn(rawPhone) ?? rawPhone;
      } catch {
        // Non-fatal
      }

      // Linked emergency contacts & active family caregivers
      const recipients = new Map<string, CaretakerRecipient>();
      let firstContactName: string | null = null;
      let firstContactPhone: string | null = null;

      const addRecipient = (
        uid: string,
        meta: {
          contactName?: string | null;
          relationship?: string | null;
          patientRelationLabel?: string | null;
        },
      ) => {
        if (!uid || uid === dose.patient_id) return;
        const existing = recipients.get(uid);
        if (!existing) {
          recipients.set(uid, {
            userId: uid,
            contactName: meta.contactName ?? null,
            relationship: meta.relationship ?? null,
            patientRelationLabel: meta.patientRelationLabel ?? null,
          });
        } else if (!existing.patientRelationLabel && meta.patientRelationLabel) {
          existing.patientRelationLabel = meta.patientRelationLabel;
        }
      };

      const { data: emContacts } = await supabase
        .from("emergency_contacts")
        .select(
          "name, phone, phone_normalized, relationship, patient_relation_label, caretaker_email, linked_caretaker_user_id, caretaker_user_id, notify_on_missed_dose",
        )
        .eq("patient_id", dose.patient_id)
        .or("notify_on_missed_dose.is.null,notify_on_missed_dose.eq.true");

      for (const ec of emContacts ?? []) {
        const contactName = ec.name ? String(ec.name).trim() : null;
        const contactPhone = ec.phone ? String(ec.phone).trim() : null;
        const relationship = ec.relationship ? String(ec.relationship).trim() : null;
        const patientRelationLabel = ec.patient_relation_label
          ? String(ec.patient_relation_label).trim()
          : null;

        if (!firstContactName && contactName) firstContactName = contactName;
        if (!firstContactPhone && contactPhone) firstContactPhone = contactPhone;

        const meta = { contactName, relationship, patientRelationLabel };
        let matchedAny = false;

        if (ec.linked_caretaker_user_id) {
          addRecipient(String(ec.linked_caretaker_user_id), meta);
          matchedAny = true;
        }
        if (ec.caretaker_user_id) {
          addRecipient(String(ec.caretaker_user_id), meta);
          matchedAny = true;
        }

        // Match canonical phone_normalized (fallback to last-10 digits)
        const ecNormalized = normalizePhoneIn(
          String(ec.phone_normalized || ec.phone || ""),
        );
        if (!matchedAny && ecNormalized) {
          const { data: exactPhoneRows } = await supabase
            .from("profiles")
            .select("id")
            .eq("phone_normalized", ecNormalized)
            .limit(5);
          for (const row of exactPhoneRows ?? []) {
            if (row?.id) {
              addRecipient(String(row.id), meta);
              matchedAny = true;
            }
          }
        }

        if (!matchedAny) {
          const phoneLast10 = last10Digits(String(ec.phone || ""));
          if (phoneLast10.length >= 10) {
            const { data: phoneCandidates } = await supabase
              .from("profiles")
              .select("id, phone, phone_normalized")
              .ilike("phone", `%${phoneLast10}`)
              .limit(10);
            for (const row of phoneCandidates ?? []) {
              if (
                row?.id &&
                last10Digits(String(row.phone_normalized || row.phone || "")) ===
                  phoneLast10
              ) {
                addRecipient(String(row.id), meta);
                matchedAny = true;
              }
            }
          }
        }

        // Check email (case-insensitive)
        const email = String(ec.caretaker_email || "").trim().toLowerCase();
        if (email) {
          const { data: matchedEmail } = await supabase
            .from("profiles")
            .select("id")
            .ilike("email", email)
            .limit(5);
          for (const row of matchedEmail ?? []) {
            if (row?.id) addRecipient(String(row.id), meta);
          }
        }
      }

      try {
        const { data: familyLinks } = await supabase
          .from("careflow_family_access")
          .select("family_user_id, relationship")
          .eq("patient_id", dose.patient_id)
          .eq("active", true);
        for (const fl of familyLinks ?? []) {
          if (fl.family_user_id) {
            addRecipient(String(fl.family_user_id), {
              relationship: fl.relationship ? String(fl.relationship) : null,
            });
          }
        }
      } catch {
        // Non-fatal
      }

      recipients.delete(dose.patient_id);

      let emergencyNotified = false;
      if (recipients.size > 0) {
        const recipientIds = Array.from(recipients.keys());
        const { data: emTokenRows } = await supabase
          .from("user_fcm_tokens")
          .select("user_id, fcm_token, device_platform")
          .in("user_id", recipientIds);

        const tokensByEmUser = new Map<
          string,
          Map<string, string>
        >();
        for (const t of emTokenRows ?? []) {
          const uid = String(t.user_id || "");
          const tok = String(t.fcm_token || "");
          const platform = String(t.device_platform || "android").toLowerCase();
          if (!uid || !tok || patientTokens.has(tok)) continue;
          if (!tokensByEmUser.has(uid)) {
            tokensByEmUser.set(uid, new Map<string, string>());
          }
          tokensByEmUser.get(uid)!.set(tok, platform);
        }

        // Send per caretaker so each alert carries personalized relationship copy
        // (never misgenders, omits medicine name & diagnosis) and patient_phone.
        for (const [emUserId, recipient] of recipients.entries()) {
          const emTitle = "CareFlow Alert — Missed Dose";
          const emBody = formatMissedDoseRelationshipCopy({
            patientFirstName: firstName,
            patientRelationLabel: recipient.patientRelationLabel,
            scheduledTimeLabel: formattedTime,
          });
          const dataPayload = {
            patient_name: patientFullName,
            patient_first_name: firstName,
            patient_phone: patientPhone,
            scheduled_at: dose.scheduled_at,
            scheduled_time: formattedTime,
            relationship_message: emBody,
            patient_relation_label: recipient.patientRelationLabel ?? "",
            action_type: "missed_dose_call",
            deep_link: "/patient/notifications",
          };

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
                  title: emTitle,
                  body: emBody,
                  target_screen: "notifications_inbox",
                  target_id: dose.log_id,
                  data_payload: dataPayload,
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

          const userTokens = tokensByEmUser.get(emUserId) ?? new Map<string, string>();
          let userPushDelivered = false;
          const pushData: Record<string, string> = {
            notification_id: emNotifId,
            type: "medicine_emergency",
            category: "medicine_reminders",
            channel_id: "medicine_reminders",
            target_screen: "notifications_inbox",
            route: "/patient/notifications",
            deep_link: "/patient/notifications",
            title: emTitle,
            body: emBody,
            patient_name: patientFullName,
            patient_first_name: firstName,
            patient_phone: patientPhone,
            scheduled_at: dose.scheduled_at,
            scheduled_time: formattedTime,
            relationship_message: emBody,
            action_type: "missed_dose_call",
            log_id: dose.log_id,
          };

          for (const [fcmToken, platform] of userTokens.entries()) {
            // Android receives high-priority data-only FCM so Flutter background
            // handler renders the interactive "Call Now" AndroidNotificationAction
            // even when the app is backgrounded or killed.
            const res = platform === "android"
              ? await sendFcmSilentDataPush({
                projectId: serviceAccount.project_id,
                accessToken,
                fcmToken,
                data: pushData,
              })
              : await sendFcmVisiblePush({
                projectId: serviceAccount.project_id,
                accessToken,
                fcmToken,
                title: emTitle,
                body: emBody,
                channelId: "medicine_reminders",
                data: pushData,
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
              title: emTitle,
              body: emBody,
              message: emBody,
              type: "caregiver_alert",
              action_type: "missed_dose_call",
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
