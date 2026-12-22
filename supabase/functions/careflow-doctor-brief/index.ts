import { createClient } from "supabase";
import {
  buildGeminiGenerateUrl,
  buildGeminiThinkingConfig,
  extractGeminiCandidateInfo,
  fetchWithTotalTimeout,
  getDoctorBriefModels,
} from "../_shared/gemini_config.ts";

const DOCTOR_BRIEF_TIMEOUT_MS = 12000;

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

function stripJsonFences(text: string): string {
  const trimmed = text.trim();
  if (trimmed.startsWith("```")) {
    return trimmed
      .replace(/^```(?:json)?\s*/i, "")
      .replace(/\s*```$/, "")
      .trim();
  }
  return trimmed;
}

function computeAgeFromDob(dob: unknown): number | null {
  if (!dob) return null;
  const parsed = new Date(String(dob));
  if (Number.isNaN(parsed.getTime())) return null;
  const now = new Date();
  let age = now.getUTCFullYear() - parsed.getUTCFullYear();
  const monthDiff = now.getUTCMonth() - parsed.getUTCMonth();
  if (
    monthDiff < 0 ||
    (monthDiff === 0 && now.getUTCDate() < parsed.getUTCDate())
  ) {
    age--;
  }
  return age >= 0 && age <= 130 ? age : null;
}

function buildIdentitySummary(
  rawProfile: Record<string, unknown> | null,
): Record<string, unknown> | null {
  if (!rawProfile) return null;
  const identity: Record<string, unknown> = {};
  if (rawProfile.full_name) identity.full_name = rawProfile.full_name;
  if (rawProfile.date_of_birth) identity.date_of_birth = rawProfile.date_of_birth;
  const age = rawProfile.age ?? computeAgeFromDob(rawProfile.date_of_birth);
  if (age !== null && age !== undefined) identity.age = age;
  if (rawProfile.gender) identity.gender = rawProfile.gender;
  if (rawProfile.blood_group) identity.blood_group = rawProfile.blood_group;
  return Object.keys(identity).length > 0 ? identity : null;
}

/**
 * Calls Gemini generateContent using active configured models from `_shared/gemini_config.ts`
 * with timeout spanning both headers and body read, plus finishReason/truncation checks.
 */
async function callGeminiWithFallback(
  apiKey: string,
  payload: Record<string, unknown>,
): Promise<{
  text: string;
  modelUsed: string;
  isTruncated: boolean;
  isBlocked: boolean;
} | null> {
  const models = getDoctorBriefModels();
  const baseGenConfig =
    payload.generationConfig && typeof payload.generationConfig === "object"
      ? (payload.generationConfig as Record<string, unknown>)
      : {};

  for (const model of models) {
    try {
      const url = buildGeminiGenerateUrl(model);
      const attemptPayload = {
        ...payload,
        generationConfig: {
          ...baseGenConfig,
          maxOutputTokens: 2048,
          ...buildGeminiThinkingConfig(model, "medium"),
        },
      };

      const res = await fetchWithTotalTimeout(
        url,
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": apiKey,
          },
          body: JSON.stringify(attemptPayload),
        },
        DOCTOR_BRIEF_TIMEOUT_MS,
      );

      if (res.status !== 200) {
        console.error(
          `[careflow-doctor-brief] Gemini (${model}) HTTP ${res.status}: ${res.bodyText.slice(0, 180)}`,
        );
        continue;
      }

      const geminiData = JSON.parse(res.bodyText) as Record<string, unknown>;
      const info = extractGeminiCandidateInfo(geminiData);
      if (info.isBlocked) {
        console.error(
          `[careflow-doctor-brief] Gemini (${model}) blocked: ${info.blockReason || info.finishReason}`,
        );
        continue;
      }
      if (info.isTruncated) {
        console.error(
          `[careflow-doctor-brief] Gemini (${model}) truncated (MAX_TOKENS)`,
        );
        continue;
      }
      if (!info.text) {
        console.error(
          `[careflow-doctor-brief] Gemini (${model}) returned empty candidate text`,
        );
        continue;
      }

      return {
        text: info.text,
        modelUsed: model,
        isTruncated: false,
        isBlocked: false,
      };
    } catch (err) {
      console.error(
        `[careflow-doctor-brief] Gemini (${model}) request error:`,
        err instanceof Error ? err.message : String(err),
      );
    }
  }

  return null;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    // 1. Verify Doctor JWT
    const authHeader =
      req.headers.get("Authorization") || req.headers.get("authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Missing Authorization header" }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
    if (!supabaseUrl || !supabaseAnonKey) {
      return jsonResponse({ error: "Missing Supabase configuration" }, 500);
    }

    const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });

    const {
      data: { user },
      error: userError,
    } = await supabaseClient.auth.getUser();

    if (userError || !user) {
      return jsonResponse(
        { error: "Unauthorized: Invalid or expired token" },
        401,
      );
    }

    const doctorId = user.id;

    // 2. Parse request payload
    const body = await req.json().catch(() => ({}));
    const patientId = (body.patient_id || "").toString().trim();

    if (!patientId) {
      return jsonResponse({ error: "patient_id is required." }, 400);
    }

    // 3. Confirm active consultation/appointment access via careflow_has_active_access
    let hasGrant = false;
    try {
      const { data: activeAccess, error: rpcErr } = await supabaseClient.rpc(
        "careflow_has_active_access",
        { p_patient_id: patientId, p_doctor_id: doctorId },
      );
      if (!rpcErr && activeAccess === true) {
        hasGrant = true;
      } else {
        const { data: grants, error: grantError } = await supabaseClient
          .from("careflow_doctor_access_grants")
          .select("id, is_revoked, expires_at, granted_at")
          .eq("patient_id", patientId)
          .eq("doctor_id", doctorId)
          .eq("is_revoked", false)
          .order("granted_at", { ascending: false })
          .limit(10);

        if (grantError) {
          console.error(
            "[careflow-doctor-brief] Grant lookup error:",
            grantError,
          );
        } else if (Array.isArray(grants)) {
          const nowMs = Date.now();
          hasGrant = grants.some((grant) => {
            const notRevoked = grant.is_revoked === false;
            const notExpired =
              !grant.expires_at ||
              new Date(String(grant.expires_at)).getTime() > nowMs;
            return notRevoked && notExpired;
          });
        }
      }
    } catch (grantErr) {
      console.error("[careflow-doctor-brief] Grant lookup exception:", grantErr);
    }

    if (!hasGrant) {
      return jsonResponse(
        {
          error: "Patient consent required to view AI Clinical Brief",
          code: "CONSENT_REQUIRED",
        },
        403,
      );
    }

    // 4. Load All 3 Layers of Patient Context in Parallel
    const [
      rawProfileRes,
      aiMemoryRes,
      healthMemoryRes,
      conditionsRes,
      allergiesRes,
      medicalHistoryRes,
      dailyLogsRes,
      reportExtractionsRes,
      prescriptionsRes,
      consultationsRes,
      vitalsRes,
      adherenceRes,
    ] = await Promise.all([
      // LAYER 1: Identity
      supabaseClient
        .from("profiles")
        .select("*")
        .eq("id", patientId)
        .maybeSingle()
        .then((r) => (r.data as Record<string, unknown> | null) ?? null)
        .catch(() => null),

      // LAYER 1: Permanent Living Health Memory
      supabaseClient
        .from("careflow_ai_memory")
        .select("category, fact_key, fact_value, updated_at")
        .eq("patient_id", patientId)
        .order("updated_at", { ascending: false })
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 1 supplemental: CareFlow AI Health Memory conditions/symptoms
      supabaseClient
        .from("careflow_patient_health_memory")
        .select("category, condition_key, condition_label, severity, notes, last_updated_at")
        .eq("patient_id", patientId)
        .eq("is_active", true)
        .order("last_updated_at", { ascending: false })
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 1 supplemental: conditions
      supabaseClient
        .from("careflow_patient_conditions")
        .select("*")
        .eq("patient_id", patientId)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 1 supplemental: allergies
      supabaseClient
        .from("careflow_patient_allergies")
        .select("*")
        .eq("patient_id", patientId)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 1 supplemental: medical questionnaire
      supabaseClient
        .from("careflow_patient_medical_history")
        .select("questionnaire_data, status, completion_percentage, last_reviewed_at")
        .eq("patient_id", patientId)
        .maybeSingle()
        .then((r) => (r.data as Record<string, unknown> | null) ?? null)
        .catch(() => null),

      // LAYER 2: Daily AI Health Logs
      supabaseClient
        .from("careflow_ai_daily_logs")
        .select("log_date, raw_message, ai_reply, structured_tags, created_at")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 3: Extracted Reports (up to 25, newest first)
      supabaseClient
        .from("careflow_report_extractions")
        .select(
          "file_name, report_date, report_type, plain_summary, extracted_metrics, flagged_findings",
        )
        .eq("patient_id", patientId)
        .order("report_date", { ascending: false })
        .limit(25)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Prescriptions
      supabaseClient
        .from("careflow_prescriptions")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Past Consultations
      supabaseClient
        .from("careflow_consultations")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(10)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Consultation Vitals
      supabaseClient
        .from("careflow_consultation_vitals")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(5)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Medication Adherence
      supabaseClient
        .from("careflow_medication_adherence")
        .select("*")
        .eq("patient_id", patientId)
        .order("recorded_at", { ascending: false })
        .limit(20)
        .then((r) => r.data || [])
        .catch(() => []),
    ]);

    const patientProfile = buildIdentitySummary(rawProfileRes);
    const aiMemory = Array.isArray(aiMemoryRes) ? aiMemoryRes : [];
    const healthMemory = Array.isArray(healthMemoryRes) ? healthMemoryRes : [];
    const conditions = Array.isArray(conditionsRes) ? conditionsRes : [];
    const allergies = Array.isArray(allergiesRes) ? allergiesRes : [];
    const dailyLogs = Array.isArray(dailyLogsRes) ? dailyLogsRes : [];
    const reportExtractions = Array.isArray(reportExtractionsRes)
      ? reportExtractionsRes
      : [];
    const prescriptions = Array.isArray(prescriptionsRes)
      ? prescriptionsRes
      : [];
    const consultations = Array.isArray(consultationsRes)
      ? consultationsRes
      : [];
    const vitals = Array.isArray(vitalsRes) ? vitalsRes : [];
    const adherenceLogs = Array.isArray(adherenceRes) ? adherenceRes : [];

    // 5. Call Gemini to synthesize 30-Second Clinical Brief across all 3 layers
    const systemPrompt = `You are CareFlow Clinical AI, an expert medical summarizer for licensed physicians.

TASK:
Produce an ultra-concise, high-density "30-Second Clinical Brief" summarizing this patient's 3-Layer Health Profile:
- Layer 1 (Permanent Identity & Living Health Memory): demographics, allergies, chronic conditions, baseline medications, lifestyle habits from "patient_profile" and "permanent_memory".
- Layer 2 (Chronological Timeline): patient symptom logs ("daily_logs"), prescriptions, consultations, and recent vitals.
- Layer 3 (Visual & Document Intelligence): extracted lab/scan reports ("past_reports").

RULES:
1. STRICT FACTUAL ACCURACY: Only synthesize from the provided records. Never invent diagnoses, symptoms, allergies, or lab findings.
2. HIGHLIGHT LAYER 1 ALERTS: In "overview", clearly surface critical permanent memory facts (such as known allergies, age/sex, or chronic conditions) alongside the clinical trajectory.
3. CITATIONS: In "key_report_findings", cite the specific report date and abnormal parameter values (e.g., "2024-05-12 Blood Test: Hemoglobin 11.2 g/dL (Low)").
4. OUTPUT FORMAT: Respond ONLY with a valid JSON object matching this schema:
{
  "overview": "2-3 concise clinical summary sentences highlighting baseline identity/allergies/conditions, current health trajectory, and major trends.",
  "recent_symptoms": [
    "YYYY-MM-DD: Symptom description and severity (e.g. '2026-11-28: Mild tension headache, resolved with rest')"
  ],
  "key_report_findings": [
    "YYYY-MM-DD (Report Type): Flagged abnormal or critical finding"
  ],
  "active_medications": [
    "Medication Name Dosage Frequency (e.g. 'Metformin 500mg BID')"
  ],
  "suggested_questions": [
    "2-3 high-yield clinical questions for the physician to ask during consultation"
  ]
}`;

    const contextPayload = {
      patient_id: patientId,
      patient_profile: patientProfile,
      permanent_memory: aiMemory,
      health_profile_memory: healthMemory,
      conditions,
      allergies,
      medical_questionnaire: medicalHistoryRes,
      daily_logs: dailyLogs,
      past_reports: reportExtractions,
      prescriptions,
      past_consultations: consultations,
      recent_vitals: vitals,
      medication_adherence: adherenceLogs,
    };

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
    if (!geminiApiKey) {
      console.error(
        "[careflow-doctor-brief] GEMINI_API_KEY is missing from environment secrets.",
      );
    }

    let brief = {
      overview:
        "Patient records reviewed. Clinical history includes permanent patient memory, recent symptom logs, diagnostic report extractions, and medication schedules.",
      recent_symptoms: [] as string[],
      key_report_findings: [] as string[],
      active_medications: [] as string[],
      suggested_questions: [
        "How are you currently feeling compared to your last check-in?",
        "Have you experienced any changes in symptoms or side effects with your current medicines?",
      ],
    };

    let synthesizedByGemini = false;

    if (geminiApiKey) {
      const geminiResult = await callGeminiWithFallback(geminiApiKey, {
        systemInstruction: {
          parts: [{ text: systemPrompt }],
        },
        contents: [
          {
            role: "user",
            parts: [
              {
                text: `Generate a 30-Second Clinical Brief from the following verified 3-layer patient records:\n${JSON.stringify(contextPayload)}`,
              },
            ],
          },
        ],
        generationConfig: {
          responseMimeType: "application/json",
          temperature: 0.1,
        },
      });

      if (geminiResult && geminiResult.text) {
        try {
          const parsed = JSON.parse(stripJsonFences(geminiResult.text));
          brief = {
            overview: parsed.overview
              ? String(parsed.overview)
              : brief.overview,
            recent_symptoms: Array.isArray(parsed.recent_symptoms)
              ? parsed.recent_symptoms.map((x: unknown) => String(x))
              : [],
            key_report_findings: Array.isArray(parsed.key_report_findings)
              ? parsed.key_report_findings.map((x: unknown) => String(x))
              : [],
            active_medications: Array.isArray(parsed.active_medications)
              ? parsed.active_medications.map((x: unknown) => String(x))
              : [],
            suggested_questions: Array.isArray(parsed.suggested_questions)
              ? parsed.suggested_questions.map((x: unknown) => String(x))
              : brief.suggested_questions,
          };
          synthesizedByGemini = true;
        } catch (pErr) {
          console.error(
            "[careflow-doctor-brief] Failed to parse Gemini brief JSON:",
            pErr,
          );
        }
      }
    }

    // Fallback synthesis from live DB rows if Gemini key missing or request failed
    if (!synthesizedByGemini) {
      if (aiMemory.length > 0) {
        const memSummary = aiMemory
          .slice(0, 6)
          .map(
            (m: { fact_key?: string; fact_value?: string }) =>
              `${m.fact_key || "fact"}: ${m.fact_value || ""}`,
          )
          .join("; ");
        brief.overview = `Known patient memory: ${memSummary}.`;
      }
      if (dailyLogs.length > 0) {
        brief.recent_symptoms = dailyLogs
          .slice(0, 3)
          .map(
            (l: {
              log_date?: string;
              raw_message?: string;
              structured_tags?: { summary?: string };
            }) =>
              `${l.log_date || "Recent"}: ${l.structured_tags?.summary || l.raw_message || "Health check-in logged"}`,
          );
      }
      if (reportExtractions.length > 0) {
        brief.key_report_findings = reportExtractions
          .slice(0, 3)
          .map(
            (r: {
              report_date?: string;
              report_type?: string;
              flagged_findings?: string[];
            }) =>
              `${r.report_date || "Report"} (${r.report_type || "Lab"}): ${(r.flagged_findings && r.flagged_findings[0]) || "Review with patient"}`,
          );
      }
      if (prescriptions.length > 0) {
        brief.active_medications = prescriptions.map(
          (p: {
            medicine_name?: string;
            medication_name?: string;
            dosage?: string;
            frequency?: string;
          }) =>
            `${p.medicine_name || p.medication_name || "Rx"} ${p.dosage || ""} ${p.frequency || ""}`.trim(),
        );
      }
    }

    return jsonResponse({
      success: true,
      brief,
      patient_id: patientId,
    });
  } catch (error) {
    console.error("Unhandled error in careflow-doctor-brief:", error);
    return jsonResponse(
      {
        error: error instanceof Error ? error.message : "Internal Server Error",
      },
      500,
    );
  }
});
