import { createClient } from "supabase";
import { isAuthorizedInternalRequest } from "../_shared/auth.ts";
import {
  getGoogleOAuth2AccessToken,
  loadServiceAccountFromEnv,
  resolveChannelForCategory,
  sendFcmSilentDataPush,
  sendFcmVisiblePush,
} from "../_shared/fcm.ts";

// ============================================================================
// CAREFLOW EDGE FUNCTION: send-notification
// Unified dispatcher for the 12-type CareFlow Notification Hub.
//
// Modes:
//   1. { "notification_id": "<uuid>" } (or Database Webhook { "record": { "id" } })
//   2. { "mode": "dispatch_due" }      (default — sends up to 100 due rows)
//   3. { "mode": "daily_sweep" }       (runs refill & follow-up sweep + dispatch)
//
// Security:
//   Requires SUPABASE_SERVICE_ROLE_KEY or CRON_SECRET or WEBHOOK_SECRET.
// ============================================================================

interface NotificationRow {
  id: string;
  user_id: string;
  dependent_patient_id: string | null;
  type: string;
  category: string;
  title: string;
  body: string;
  target_screen: string;
  target_id: string | null;
  data_payload: Record<string, unknown> | null;
  delivery_status: string;
  scheduled_for: string | null;
}

interface PrefRow {
  medicine_reminders: boolean;
  appointments_queue: boolean;
  reports_records: boolean;
  clinic_updates: boolean;
  follow_ups: boolean;
}

function isMutedByPreferences(
  row: NotificationRow,
  pref: PrefRow | null,
): boolean {
  // Security alerts are NEVER muted by category preferences
  if (row.category === "security_alerts" || row.type === "security_alert") {
    return false;
  }
  if (!pref) return false;

  if (row.type === "follow_up_due" && pref.follow_ups === false) {
    return true;
  }
  switch (row.category) {
    case "medicine_reminders":
      return pref.medicine_reminders === false;
    case "appointments_queue":
      return pref.appointments_queue === false;
    case "reports_records":
      return pref.reports_records === false;
    case "clinic_updates":
      return pref.clinic_updates === false;
    default:
      return false;
  }
}

Deno.serve(async (req: Request) => {
  const correlationId = crypto.randomUUID();
  const corsHeaders = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type, x-cron-secret, x-webhook-secret",
    "Content-Type": "application/json",
  };

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const cronSecret = Deno.env.get("CRON_SECRET") ?? "";
    const webhookSecret = Deno.env.get("WEBHOOK_SECRET") ?? "";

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
      webhookSecret,
      allowWebhookSecret: true,
    });

    if (!isAuthorized) {
      return new Response(
        JSON.stringify({
          error: "Unauthorized.",
          correlation_id: correlationId,
        }),
        { status: 401, headers: corsHeaders },
      );
    }

    const saResult = loadServiceAccountFromEnv();
    if (!saResult.account) {
      return new Response(
        JSON.stringify({
          error: "Missing or invalid FIREBASE_SERVICE_ACCOUNT_JSON secret.",
          reason: saResult.reason,
          correlation_id: correlationId,
        }),
        { status: 503, headers: corsHeaders },
      );
    }
    const serviceAccount = saResult.account;

    let reqBody: Record<string, unknown> = {};
    if (req.method === "POST") {
      try {
        reqBody = await req.json();
      } catch {
        reqBody = {};
      }
    }

    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    const singleId = String(
      reqBody.notification_id ??
        (reqBody.record as Record<string, unknown> | undefined)?.id ??
        "",
    ).trim();
    const mode = String(
      reqBody.mode ?? (singleId ? "single" : "dispatch_due"),
    ).trim();

    let sweepStats: Record<string, unknown> | null = null;
    if (mode === "daily_sweep") {
      const { data: sweepData, error: sweepErr } = await supabase.rpc(
        "careflow_enqueue_refill_and_followup_reminders",
      );
      if (sweepErr) {
        return new Response(
          JSON.stringify({
            error: `Daily sweep failed: ${sweepErr.message}`,
            correlation_id: correlationId,
          }),
          { status: 500, headers: corsHeaders },
        );
      }
      sweepStats = (sweepData ?? {}) as Record<string, unknown>;
    }

    let rows: NotificationRow[] = [];
    if (singleId) {
      const { data, error } = await supabase
        .from("notifications")
        .select("*")
        .eq("id", singleId)
        .in("delivery_status", ["pending", "scheduled"])
        .maybeSingle();
      if (error) {
        return new Response(
          JSON.stringify({ error: error.message, correlation_id: correlationId }),
          { status: 500, headers: corsHeaders },
        );
      }
      if (data) rows = [data as NotificationRow];
    } else {
      const nowIso = new Date().toISOString();
      const { data, error } = await supabase
        .from("notifications")
        .select("*")
        .in("delivery_status", ["pending", "scheduled"])
        .or(`scheduled_for.is.null,scheduled_for.lte.${nowIso}`)
        .order("created_at", { ascending: true })
        .limit(100);
      if (error) {
        return new Response(
          JSON.stringify({ error: error.message, correlation_id: correlationId }),
          { status: 500, headers: corsHeaders },
        );
      }
      rows = (data ?? []) as NotificationRow[];
    }

    if (rows.length === 0) {
      return new Response(
        JSON.stringify({
          success: true,
          mode,
          processed: 0,
          sent: 0,
          skipped_muted: 0,
          failed: 0,
          sweep: sweepStats,
          correlation_id: correlationId,
        }),
        { status: 200, headers: corsHeaders },
      );
    }

    const accessToken = await getGoogleOAuth2AccessToken(serviceAccount);

    // Preload preferences & FCM tokens in bulk
    const userIds = Array.from(new Set(rows.map((r) => r.user_id)));
    const { data: prefsRows } = await supabase
      .from("notification_preferences")
      .select(
        "user_id, medicine_reminders, appointments_queue, reports_records, clinic_updates, follow_ups",
      )
      .in("user_id", userIds);

    const prefsMap = new Map<string, PrefRow>();
    for (const p of prefsRows ?? []) {
      prefsMap.set(String(p.user_id), p as PrefRow);
    }

    const { data: tokenRows } = await supabase
      .from("user_fcm_tokens")
      .select("user_id, fcm_token")
      .in("user_id", userIds);

    const tokensMap = new Map<string, Set<string>>();
    for (const t of tokenRows ?? []) {
      const uid = String(t.user_id);
      if (!tokensMap.has(uid)) tokensMap.set(uid, new Set<string>());
      if (t.fcm_token) tokensMap.get(uid)!.add(String(t.fcm_token));
    }

    let sentCount = 0;
    let skippedMuted = 0;
    let failedCount = 0;
    const errors: string[] = [];

    for (const row of rows) {
      const pref = prefsMap.get(row.user_id) ?? null;
      if (isMutedByPreferences(row, pref)) {
        await supabase
          .from("notifications")
          .update({ delivery_status: "skipped_muted" })
          .eq("id", row.id);
        skippedMuted++;
        continue;
      }

      // Defense-in-depth: skip refill_reminder pushes for paused/removed/deleted medicines.
      if (row.type === "refill_reminder" && row.target_id) {
        let { data: remState, error: remErr } = await supabase
          .from("medication_reminders")
          .select("is_active, removed_at, deleted_at")
          .eq("id", row.target_id)
          .maybeSingle();
        if (remErr && String(remErr.message || "").toLowerCase().includes("column")) {
          const fb = await supabase
            .from("medication_reminders")
            .select("is_active, removed_at")
            .eq("id", row.target_id)
            .maybeSingle();
          remState = fb.data as typeof remState;
        }
        if (
          !remState ||
          remState.is_active !== true ||
          remState.removed_at ||
          remState.deleted_at
        ) {
          await supabase
            .from("notifications")
            .update({ delivery_status: "skipped_muted" })
            .eq("id", row.id);
          skippedMuted++;
          continue;
        }
      }

      const tokens = tokensMap.get(row.user_id);
      const nowIso = new Date().toISOString();

      if (!tokens || tokens.size === 0) {
        // Still visible in the Bell inbox; mark sent so cron does not retry forever
        await supabase
          .from("notifications")
          .update({ delivery_status: "sent", sent_at: nowIso })
          .eq("id", row.id);
        sentCount++;
        continue;
      }

      const channelId = resolveChannelForCategory(row.category);
      const extraData = (row.data_payload ?? {}) as Record<string, unknown>;
      const silentAction = extraData.silent_action
        ? String(extraData.silent_action)
        : "";
      const silentOnly = extraData.silent_only === true;

      let anyDelivered = false;
      for (const fcmToken of tokens) {
        if (silentOnly && silentAction) {
          const silentRes = await sendFcmSilentDataPush({
            projectId: serviceAccount.project_id,
            accessToken,
            fcmToken,
            data: {
              action: silentAction,
              clinic_id: extraData.clinic_id ?? "",
              notification_id: row.id,
              type: row.type,
            },
          });
          if (silentRes.success) {
            anyDelivered = true;
          } else {
            errors.push(`${row.id}:${silentRes.error}`);
            if (silentRes.isInvalidToken) {
              await supabase
                .from("user_fcm_tokens")
                .delete()
                .eq("fcm_token", fcmToken);
              tokens.delete(fcmToken);
            }
          }
          continue;
        }

        const res = await sendFcmVisiblePush({
          projectId: serviceAccount.project_id,
          accessToken,
          fcmToken,
          title: row.title,
          body: row.body,
          channelId,
          highPriority: channelId !== "clinic_updates",
          data: {
            notification_id: row.id,
            type: row.type,
            category: row.category,
            target_screen: row.target_screen,
            target_id: row.target_id ?? "",
            dependent_patient_id: row.dependent_patient_id ?? "",
            action: silentAction,
            clinic_id: extraData.clinic_id ?? "",
          },
        });

        if (res.success) {
          anyDelivered = true;
          if (silentAction) {
            // Best-effort data-only silent sync push (e.g., sync_reminders / refresh_queue)
            await sendFcmSilentDataPush({
              projectId: serviceAccount.project_id,
              accessToken,
              fcmToken,
              data: {
                action: silentAction,
                clinic_id: extraData.clinic_id ?? "",
                notification_id: row.id,
                type: row.type,
              },
            });
          }
        } else {
          errors.push(`${row.id}:${res.error}`);
          if (res.isInvalidToken) {
            await supabase
              .from("user_fcm_tokens")
              .delete()
              .eq("fcm_token", fcmToken);
            tokens.delete(fcmToken);
          }
        }
      }

      if (anyDelivered || tokens.size === 0) {
        await supabase
          .from("notifications")
          .update({ delivery_status: "sent", sent_at: nowIso })
          .eq("id", row.id);
        sentCount++;
      } else {
        await supabase
          .from("notifications")
          .update({ delivery_status: "failed" })
          .eq("id", row.id);
        failedCount++;
      }
    }

    return new Response(
      JSON.stringify({
        success: true,
        mode,
        processed: rows.length,
        sent: sentCount,
        skipped_muted: skippedMuted,
        failed: failedCount,
        sweep: sweepStats,
        errors: errors.length > 0 ? errors.slice(0, 10) : undefined,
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
