import { createClient } from "supabase";

const PRIMARY_GEMINI_MODEL = "gemini-flash-latest";
const FALLBACK_GEMINI_MODEL = "gemini-2.0-flash";

const VALID_INTENTS = new Set([
  "general_question",
  "health_update",
  "history_recall",
  "casual_chat",
]);

const VALID_MEMORY_CATEGORIES = new Set([
  "personal",
  "allergy",
  "condition",
  "medication",
  "lifestyle",
]);

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

interface StructuredTags {
  symptoms: string[];
  severity: string;
  triggers: string[];
  meds_mentioned: string[];
  summary: string;
}

interface MemoryUpdate {
  category: string;
  fact_key: string;
  fact_value: string;
}

function emptyStructuredTags(): StructuredTags {
  return {
    symptoms: [],
    severity: "",
    triggers: [],
    meds_mentioned: [],
    summary: "",
  };
}

function jsonResponse(
  body: Record<string, unknown>,
  status = 200,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: corsHeaders,
  });
}

function cleanStringArray(val: unknown): string[] {
  if (!Array.isArray(val)) return [];
  return val
    .map((item) => String(item ?? "").trim())
    .filter((item) => item.length > 0);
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

function buildIdentityProfile(
  rawProfile: Record<string, unknown> | null,
): Record<string, unknown> | null {
  if (!rawProfile) return null;
  const identity: Record<string, unknown> = {};
  if (rawProfile.full_name) identity.full_name = rawProfile.full_name;
  if (rawProfile.email) identity.email = rawProfile.email;
  if (rawProfile.date_of_birth) identity.date_of_birth = rawProfile.date_of_birth;
  const age = rawProfile.age ?? computeAgeFromDob(rawProfile.date_of_birth);
  if (age !== null && age !== undefined) identity.age = age;
  if (rawProfile.gender) identity.gender = rawProfile.gender;
  if (rawProfile.blood_group) identity.blood_group = rawProfile.blood_group;
  return Object.keys(identity).length > 0 ? identity : null;
}

function normalizeFactKey(rawKey: unknown): string {
  return String(rawKey ?? "")
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "");
}

function normalizeMemoryUpdates(raw: unknown): MemoryUpdate[] {
  if (!Array.isArray(raw)) return [];
  const deduped = new Map<string, MemoryUpdate>();

  for (const item of raw) {
    if (!item || typeof item !== "object") continue;
    const record = item as Record<string, unknown>;
    const rawCat = String(record.category ?? "personal").trim().toLowerCase();
    const category = VALID_MEMORY_CATEGORIES.has(rawCat) ? rawCat : "personal";
    const factKey = normalizeFactKey(record.fact_key);
    const factValue = String(record.fact_value ?? "").trim();
    if (!factKey || !factValue) continue;
    deduped.set(factKey, {
      category,
      fact_key: factKey,
      fact_value: factValue,
    });
  }

  return Array.from(deduped.values());
}

/**
 * Calls Gemini generateContent with `gemini-flash-latest` first and falls back
 * to `gemini-2.0-flash` whenever the primary model returns a non-200 status.
 */
async function callGeminiWithFallback(
  apiKey: string,
  payload: Record<string, unknown>,
): Promise<Response | null> {
  const callModel = async (model: string): Promise<Response> => {
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;
    return await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
  };

  let primaryRes: Response | null = null;
  try {
    primaryRes = await callModel(PRIMARY_GEMINI_MODEL);
    if (primaryRes.status === 200) {
      return primaryRes;
    }
    const errBody = await primaryRes.text().catch(() => "");
    console.error(
      `[careflow-health-chat] Gemini primary (${PRIMARY_GEMINI_MODEL}) returned HTTP ${primaryRes.status}:`,
      errBody,
    );
  } catch (err) {
    console.error(
      `[careflow-health-chat] Gemini primary (${PRIMARY_GEMINI_MODEL}) request error:`,
      err,
    );
  }

  try {
    const fallbackRes = await callModel(FALLBACK_GEMINI_MODEL);
    if (fallbackRes.status === 200) {
      return fallbackRes;
    }
    const fallbackErrBody = await fallbackRes.text().catch(() => "");
    console.error(
      `[careflow-health-chat] Gemini fallback (${FALLBACK_GEMINI_MODEL}) returned HTTP ${fallbackRes.status}:`,
      fallbackErrBody,
    );
    return fallbackRes;
  } catch (fallbackErr) {
    console.error(
      `[careflow-health-chat] Gemini fallback (${FALLBACK_GEMINI_MODEL}) request error:`,
      fallbackErr,
    );
    return primaryRes;
  }
}

function buildConversationContents(
  sessionHistory: unknown,
  recentLogsChrono: Array<Record<string, unknown>>,
  logDate: string,
  effectiveCurrentTime: string,
  message: string,
): Array<{ role: string; parts: Array<{ text: string }> }> {
  const contents: Array<{ role: string; parts: Array<{ text: string }> }> = [];

  if (Array.isArray(sessionHistory) && sessionHistory.length > 0) {
    for (const turn of sessionHistory.slice(-12)) {
      if (!turn || typeof turn !== "object") continue;
      const t = turn as Record<string, unknown>;
      const role = t.role === "model" ? "model" : "user";
      const text = String(t.text ?? "").trim();
      if (!text) continue;
      contents.push({ role, parts: [{ text }] });
    }
  } else {
    for (const log of recentLogsChrono.slice(-12)) {
      const userMsg = String(log.raw_message ?? "").trim();
      const modelReply = String(log.ai_reply ?? "").trim();
      if (userMsg) {
        contents.push({
          role: "user",
          parts: [
            {
              text: `[Date: ${log.log_date || "unknown"}, Time: ${log.created_at || "unknown"}] ${userMsg}`,
            },
          ],
        });
      }
      if (modelReply) {
        contents.push({
          role: "model",
          parts: [{ text: modelReply }],
        });
      }
    }
  }

  contents.push({
    role: "user",
    parts: [
      {
        text: `[Current Date: ${logDate}, Current Time: ${effectiveCurrentTime}] ${message}`,
      },
    ],
  });

  return contents;
}

function isGreetingOrThanks(lower: string): boolean {
  const cleaned = lower.replace(/[!.,?]+$/g, "").trim();
  const greetings = [
    "hi",
    "hello",
    "hey",
    "good morning",
    "good afternoon",
    "good evening",
    "thanks",
    "thank you",
  ];
  return greetings.some(
    (g) =>
      cleaned === g ||
      cleaned.startsWith(`${g} `) ||
      cleaned.startsWith(`${g},`),
  );
}

function isQuestionLike(lower: string): boolean {
  if (lower.includes("?")) return true;
  return /^(what|how|why|when|where|who|which|is|are|can|could|should|do|does|did|tell me|explain|summarize|check|show|list)\b/.test(
    lower,
  );
}

function buildFallbackResponse(params: {
  message: string;
  logDate: string;
  targetQueryDate: string | null;
  patientProfile: Record<string, unknown> | null;
  memories: Array<Record<string, unknown>>;
  recentLogsDesc: Array<Record<string, unknown>>;
  targetDateLogs: Array<Record<string, unknown>>;
  reports: Array<Record<string, unknown>>;
}): {
  intent: string;
  reply: string;
  shouldLogToTimeline: boolean;
  structuredTags: StructuredTags;
} {
  const {
    message,
    logDate,
    targetQueryDate,
    patientProfile,
    memories,
    recentLogsDesc,
    targetDateLogs,
    reports,
  } = params;
  const lower = message.toLowerCase().trim();

  if (isGreetingOrThanks(lower)) {
    return {
      intent: "casual_chat",
      reply:
        "Hi! I'm CareFlow AI. Ask me any health question, share how you're feeling, or ask about your saved records anytime.",
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("my age") || lower.includes("how old am i")) {
    const ageMem = memories.find((m) => m.fact_key === "age");
    const knownAge = ageMem?.fact_value ?? patientProfile?.age;
    return {
      intent: "history_recall",
      reply: knownAge
        ? `According to your CareFlow profile and memory, your age is ${knownAge}.`
        : "I don't see your age saved in your CareFlow profile or memory yet. Tell me your age and I'll remember it.",
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("what happened") || targetQueryDate !== null) {
    const matchingLogs = targetQueryDate ? targetDateLogs : recentLogsDesc;
    const dateLabel = targetQueryDate || logDate;
    if (!matchingLogs || matchingLogs.length === 0) {
      return {
        intent: "history_recall",
        reply: `I checked your CareFlow records for ${dateLabel}, and there are no health events logged for that date.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }
    const summaries = matchingLogs
      .map((l) => {
        const tags = l.structured_tags as { summary?: string } | null;
        return tags?.summary || String(l.raw_message ?? "");
      })
      .filter(Boolean)
      .join("\n• ");
    return {
      intent: "history_recall",
      reply: `Here is what was recorded for ${dateLabel}:\n• ${summaries}`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (isQuestionLike(lower)) {
    if (lower.includes("report") && reports.length > 0) {
      const latest = reports[0];
      return {
        intent: "history_recall",
        reply: `Your latest report is "${latest.file_name}" (${latest.report_type}, ${latest.report_date}): ${latest.plain_summary}`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }

    return {
      intent: "general_question",
      reply:
        "I'm having trouble connecting to Gemini right now to answer your question. Please try again in a moment.",
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  return {
    intent: "health_update",
    reply: `I've noted that update on your timeline for ${logDate}.`,
    shouldLogToTimeline: true,
    structuredTags: {
      symptoms: [],
      severity: "",
      triggers: [],
      meds_mentioned: [],
      summary: message.slice(0, 140),
    },
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    // 1. Authenticate user from JWT in Authorization header
    const authHeader =
      req.headers.get("Authorization") || req.headers.get("authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Missing Authorization header" }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
    if (!supabaseUrl || !supabaseAnonKey) {
      return jsonResponse(
        { error: "Missing Supabase configuration in environment" },
        500,
      );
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

    const patientId = user.id;

    // 2. Parse request body
    const body = await req.json().catch(() => ({}));
    const message = (body.message || "").toString().trim();
    const explicitTargetDate = body.target_date
      ? body.target_date.toString().trim()
      : null;
    const clientLocalTime = body.local_time
      ? body.local_time.toString().trim()
      : null;

    if (!message) {
      return jsonResponse({ error: "Message is required." }, 400);
    }

    const now = new Date();
    const nowIso = now.toISOString();
    const todayStr = nowIso.split("T")[0];
    const logDate = explicitTargetDate || todayStr;
    const effectiveCurrentTime = clientLocalTime || nowIso;

    // Detect any YYYY-MM-DD mentioned inside the message
    const dateMatch = message.match(/\b(\d{4}-\d{2}-\d{2})\b/);
    const mentionedDate = dateMatch ? dateMatch[1] : null;
    const targetQueryDate = explicitTargetDate || mentionedDate;

    // 3. Load All 3 Layers of Patient Context in Parallel (fail-safe)
    const [
      rawProfileRes,
      aiMemoryRes,
      conditionsRes,
      allergiesRes,
      recentLogsRes,
      targetDateLogsRes,
      consultationsRes,
      prescriptionsRes,
      scheduledDosesRes,
      reportsRes,
    ] = await Promise.all([
      // LAYER 1: Permanent Identity (profiles)
      supabaseClient
        .from("profiles")
        .select("*")
        .eq("id", patientId)
        .maybeSingle()
        .then((r) => (r.data as Record<string, unknown> | null) ?? null)
        .catch(() => null),

      // LAYER 1: Permanent Living Memory (careflow_ai_memory)
      supabaseClient
        .from("careflow_ai_memory")
        .select("category, fact_key, fact_value, updated_at")
        .eq("patient_id", patientId)
        .order("updated_at", { ascending: false })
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

      // LAYER 2: Chronological Timeline - Last 15 daily logs
      supabaseClient
        .from("careflow_ai_daily_logs")
        .select("log_date, raw_message, ai_reply, structured_tags, created_at")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Target date logs (if requested/mentioned)
      targetQueryDate
        ? supabaseClient
            .from("careflow_ai_daily_logs")
            .select(
              "log_date, raw_message, ai_reply, structured_tags, created_at",
            )
            .eq("patient_id", patientId)
            .eq("log_date", targetQueryDate)
            .order("created_at", { ascending: true })
            .then((r) => r.data || [])
            .catch(() => [])
        : Promise.resolve([]),

      // LAYER 2: Past clinic consultations
      supabaseClient
        .from("careflow_consultations")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Active & historical prescriptions
      supabaseClient
        .from("careflow_prescriptions")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 2: Scheduled doses & adherence
      supabaseClient
        .from("careflow_scheduled_doses")
        .select("*")
        .eq("patient_id", patientId)
        .order("scheduled_time", { ascending: false })
        .limit(20)
        .then((r) => r.data || [])
        .catch(() => []),

      // LAYER 3: Visual & Document Intelligence (up to 25 extracted reports, newest first)
      supabaseClient
        .from("careflow_report_extractions")
        .select(
          "file_name, report_date, report_type, plain_summary, extracted_metrics, flagged_findings, created_at",
        )
        .eq("patient_id", patientId)
        .order("report_date", { ascending: false })
        .limit(25)
        .then((r) => r.data || [])
        .catch(() => []),
    ]);

    const patientProfile = buildIdentityProfile(rawProfileRes);
    const memories = Array.isArray(aiMemoryRes) ? aiMemoryRes : [];
    const recentLogsDesc = Array.isArray(recentLogsRes) ? recentLogsRes : [];
    const recentLogsChrono = [...recentLogsDesc].reverse();
    const targetDateLogs = Array.isArray(targetDateLogsRes)
      ? targetDateLogsRes
      : [];
    const reports = Array.isArray(reportsRes) ? reportsRes : [];

    // 4. Smart 4-Mode Intent Router System Prompt
    const systemPrompt = `You are CareFlow AI, a warm, intelligent, natural conversational health assistant powered by Gemini and connected to this patient's 3-Layer Living Health Database.

CURRENT CONTEXT:
- Current Date: ${todayStr}
- Current Local/Server Timestamp: ${effectiveCurrentTime}
- Active Date Filter: ${explicitTargetDate || "None"}

LAYER 1 — PERMANENT IDENTITY & LIVING HEALTH MEMORY:
- Patient Profile (profiles): ${JSON.stringify(patientProfile)}
- Long-Term Health Memory (careflow_ai_memory): ${JSON.stringify(memories)}
- Recorded Conditions (careflow_patient_conditions): ${JSON.stringify(conditionsRes)}
- Recorded Allergies (careflow_patient_allergies): ${JSON.stringify(allergiesRes)}

LAYER 2 — CHRONOLOGICAL HEALTH TIMELINE:
- Recent Daily Health Logs (careflow_ai_daily_logs, last 15): ${JSON.stringify(recentLogsChrono)}
- Target Date Logs (${targetQueryDate || "N/A"}): ${JSON.stringify(targetDateLogs)}
- Clinic Consultations (careflow_consultations): ${JSON.stringify(consultationsRes)}
- Prescriptions (careflow_prescriptions): ${JSON.stringify(prescriptionsRes)}
- Scheduled Medication Doses (careflow_scheduled_doses): ${JSON.stringify(scheduledDosesRes)}

LAYER 3 — VISUAL & DOCUMENT INTELLIGENCE:
- Extracted Medical Reports & Scans (careflow_report_extractions, up to 25): ${JSON.stringify(reports)}

SMART 4-MODE INTENT ROUTER — CLASSIFY EVERY MESSAGE INTO ONE INTENT:

1. "casual_chat":
   - Greetings, small talk, thank-yous, or sharing baseline personal/identity facts without reporting an acute today symptom/intake (e.g., "Hey", "Thanks!", "I am 22 years old", "My blood group is O+", "Remember I am allergic to penicillin").
   - Respond warmly and naturally like Gemini.
   - Set "should_log_to_timeline": false and keep "structured_tags" completely empty.
   - If the user shares durable personal/allergy/condition/medication/lifestyle facts, emit them in "memory_updates".

2. "general_question":
   - General health, nutrition, wellness, or medicine questions (e.g., "What is Paracetamol used for?", "Why do headaches happen?", "When can I take my next dose?").
   - Answer clearly and naturally in simple everyday language. If asked about next-dose timing, inspect Layer 2 logs, prescriptions, and scheduled doses to cite their last logged intake time and general interval guidance.
   - Set "should_log_to_timeline": false and keep "structured_tags" completely empty.

3. "history_recall":
   - Questions about the patient's own saved profile, memory, timeline, past symptoms, prescriptions, or uploaded reports (e.g., "What is my age?", "Do I have any allergies?", "What happened on 2026-10-12?", "Summarize my blood tests").
   - Answer strictly from Layers 1, 2, and 3, citing actual dates, file names, and concrete metrics/facts. Never invent values or dates. If a detail is not in the database yet, say so clearly and warmly.
   - Set "should_log_to_timeline": false and keep "structured_tags" completely empty.

4. "health_update":
   - Reporting an active symptom, feeling, vital reading, or medication intake (e.g., "I have a mild headache since morning", "I just took Paracetamol 500mg", "Feeling dizzy after skipping lunch").
   - Reply with genuine empathy, practical self-care suggestions, and red-flag guidance when relevant. When confirming medication intake, cite the current timestamp (${effectiveCurrentTime}).
   - Set "should_log_to_timeline": true and populate "structured_tags" accurately.
   - Also emit "memory_updates" if the message reveals a durable long-term fact (e.g., chronic condition, allergy, regular medication, lifestyle habit).

CRITICAL OUTPUT RULES:
- Respond ONLY with a valid JSON object matching this exact schema:
{
  "intent": "general_question | health_update | history_recall | casual_chat",
  "reply": "Natural, warm, Gemini-style response in simple language. NEVER append a medical disclaimer at the end of the reply (the app UI already has a permanent disclaimer bar).",
  "should_log_to_timeline": true,
  "structured_tags": {
    "symptoms": [],
    "severity": "",
    "triggers": [],
    "meds_mentioned": [],
    "summary": ""
  },
  "memory_updates": [
    { "category": "personal|allergy|condition|medication|lifestyle", "fact_key": "snake_case_key", "fact_value": "value" }
  ]
}
- NEVER append any medical disclaimer, legal footer, or repetitive "consult your doctor" boilerplate at the end of "reply" (the app UI already has a permanent disclaimer bar).
- Do NOT diagnose diseases or prescribe medicines.`;

    const conversationContents = buildConversationContents(
      body.history,
      recentLogsChrono,
      logDate,
      effectiveCurrentTime,
      message,
    );

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
    if (!geminiApiKey) {
      console.error(
        "[careflow-health-chat] GEMINI_API_KEY is missing from environment secrets.",
      );
    }

    let intent = "";
    let reply = "";
    let shouldLogToTimeline = false;
    let structuredTags: StructuredTags = emptyStructuredTags();
    let memoryUpdates: MemoryUpdate[] = [];

    if (geminiApiKey) {
      const geminiRes = await callGeminiWithFallback(geminiApiKey, {
        systemInstruction: {
          parts: [{ text: systemPrompt }],
        },
        contents: conversationContents,
        generationConfig: {
          responseMimeType: "application/json",
          temperature: 0.45,
        },
      });

      if (geminiRes && geminiRes.status === 200) {
        const geminiData = await geminiRes.json();
        const candidateText =
          geminiData?.candidates?.[0]?.content?.parts?.[0]?.text;

        if (candidateText) {
          try {
            const parsed = JSON.parse(stripJsonFences(String(candidateText)));
            const rawIntent = String(parsed.intent ?? "")
              .trim()
              .toLowerCase();
            intent = VALID_INTENTS.has(rawIntent)
              ? rawIntent
              : parsed.should_log_to_timeline === true
                ? "health_update"
                : "general_question";

            reply = String(parsed.reply ?? "").trim();

            shouldLogToTimeline =
              intent === "health_update" &&
              parsed.should_log_to_timeline === true;

            if (
              shouldLogToTimeline &&
              parsed.structured_tags &&
              typeof parsed.structured_tags === "object"
            ) {
              const rawTags = parsed.structured_tags as Record<string, unknown>;
              const sev = String(rawTags.severity ?? "").trim().toLowerCase();
              structuredTags = {
                symptoms: cleanStringArray(rawTags.symptoms),
                severity: ["mild", "moderate", "severe"].includes(sev)
                  ? sev
                  : "",
                triggers: cleanStringArray(rawTags.triggers),
                meds_mentioned: cleanStringArray(rawTags.meds_mentioned),
                summary: String(rawTags.summary ?? "").trim(),
              };
            } else {
              structuredTags = emptyStructuredTags();
            }

            memoryUpdates = normalizeMemoryUpdates(parsed.memory_updates);
          } catch (parseErr) {
            console.error(
              "[careflow-health-chat] Failed to parse Gemini JSON:",
              parseErr,
            );
            reply = String(candidateText).trim();
            intent = "general_question";
            shouldLogToTimeline = false;
            structuredTags = emptyStructuredTags();
          }
        }
      }
    }

    // 5. Smart fallback if Gemini key missing or API unavailable (never logs questions or adds disclaimers)
    if (!reply) {
      const fb = buildFallbackResponse({
        message,
        logDate,
        targetQueryDate,
        patientProfile,
        memories,
        recentLogsDesc,
        targetDateLogs,
        reports,
      });
      intent = fb.intent;
      reply = fb.reply;
      shouldLogToTimeline = fb.shouldLogToTimeline;
      structuredTags = fb.structuredTags;
    }

    // 6. Persist permanent memory updates into Layer 1 (careflow_ai_memory)
    let savedMemories: Array<Record<string, unknown>> = [];
    if (memoryUpdates.length > 0) {
      const nowTimestamp = new Date().toISOString();
      const rowsToUpsert = memoryUpdates.map((m) => ({
        patient_id: patientId,
        category: m.category,
        fact_key: m.fact_key,
        fact_value: m.fact_value,
        updated_at: nowTimestamp,
      }));

      const { data: upsertedMemories, error: memoryError } = await supabaseClient
        .from("careflow_ai_memory")
        .upsert(rowsToUpsert, { onConflict: "patient_id,fact_key" })
        .select("id, category, fact_key, fact_value, updated_at");

      if (memoryError) {
        console.error(
          "[careflow-health-chat] Error upserting careflow_ai_memory:",
          memoryError,
        );
      } else if (Array.isArray(upsertedMemories)) {
        savedMemories = upsertedMemories;
      }
    }

    // 7. Persist ONLY real health_update events into Layer 2 (careflow_ai_daily_logs)
    let savedLog: Record<string, unknown> | null = null;
    if (shouldLogToTimeline) {
      const { data: insertedLog, error: saveError } = await supabaseClient
        .from("careflow_ai_daily_logs")
        .insert({
          patient_id: patientId,
          log_date: logDate,
          raw_message: message,
          ai_reply: reply,
          structured_tags: structuredTags,
        })
        .select()
        .maybeSingle();

      if (saveError) {
        console.error(
          "[careflow-health-chat] Error saving log to careflow_ai_daily_logs:",
          saveError,
        );
      } else {
        savedLog = insertedLog ?? null;
      }
    }

    return jsonResponse({
      intent,
      reply,
      should_log_to_timeline: shouldLogToTimeline,
      structured_tags: structuredTags,
      saved_memories: savedMemories,
      log_date: logDate,
      saved_log: savedLog,
    });
  } catch (error) {
    console.error("Unhandled error in careflow-health-chat function:", error);
    return jsonResponse(
      {
        error: error instanceof Error ? error.message : "Internal Server Error",
      },
      500,
    );
  }
});
