import { createClient } from "supabase";

const PRIMARY_GEMINI_MODEL = "gemini-flash-latest";
const FALLBACK_GEMINI_MODEL = "gemini-2.0-flash";

const VALID_MODES = new Set([
  "general_question",
  "care_procedure",
  "health_update",
  "history_recall",
  "report_upload",
  "medicine_query",
  "doctor_recommendation",
  "casual_chat",
]);

const TIMELINE_LOGGABLE_MODES = new Set(["health_update", "report_upload"]);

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
    "authorization, x-client-info, apikey, content-type, x-region",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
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

interface ParsedDateRange {
  targetDate: string | null;
  startDate: string | null;
  endDate: string | null;
  label: string | null;
}

interface UnderstandResult {
  dateRange: ParsedDateRange;
  medicineHints: string[];
  isMedicineIntent: boolean;
  isCareProcedureIntent: boolean;
  durationHint: string | null;
  isDoctorIntent: boolean;
  specialtyHint: string | null;
  cityHint: string | null;
  patientLat: number | null;
  patientLng: number | null;
  hasRedFlagTerms: boolean;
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
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });
}

async function safeQueryRows(
  table: string,
  queryPromise: PromiseLike<{
    data: unknown[] | null;
    error: { code?: string; message?: string } | null;
  }>,
): Promise<Array<Record<string, unknown>>> {
  try {
    const res = await queryPromise;
    if (res.error) {
      console.error(`[careflow-health-chat] Context query error on ${table}:`, {
        code: res.error.code,
        message: res.error.message,
      });
    }
    return Array.isArray(res.data)
      ? (res.data as Array<Record<string, unknown>>)
      : [];
  } catch (err) {
    console.error(`[careflow-health-chat] ${table} fetch failed:`, err);
    return [];
  }
}

async function safeQuerySingle(
  table: string,
  queryPromise: PromiseLike<{
    data: unknown;
    error: { code?: string; message?: string } | null;
  }>,
): Promise<Record<string, unknown> | null> {
  try {
    const res = await queryPromise;
    if (res.error) {
      console.error(`[careflow-health-chat] Context query error on ${table}:`, {
        code: res.error.code,
        message: res.error.message,
      });
    }
    return (res.data as Record<string, unknown> | null) ?? null;
  } catch (err) {
    console.error(`[careflow-health-chat] ${table} fetch failed:`, err);
    return null;
  }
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
  if (rawProfile.city) identity.city = rawProfile.city;
  if (rawProfile.state) identity.state = rawProfile.state;
  if (rawProfile.date_of_birth) {
    identity.date_of_birth = rawProfile.date_of_birth;
  }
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
    deduped.set(factKey, { category, fact_key: factKey, fact_value: factValue });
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
  return /^(what|how|why|when|where|who|which|is|are|can|could|should|do|does|did|tell me|explain|summarize|check|show|list|find|recommend|suggest)\b/.test(
    lower,
  );
}

function formatIsoDateUtc(date: Date): string {
  return date.toISOString().split("T")[0];
}

function addDaysIso(baseDate: Date, deltaDays: number): string {
  const shifted = new Date(
    Date.UTC(
      baseDate.getUTCFullYear(),
      baseDate.getUTCMonth(),
      baseDate.getUTCDate() + deltaDays,
    ),
  );
  return formatIsoDateUtc(shifted);
}

function parseRequestedDateRange(params: {
  message: string;
  explicitTargetDate: string | null;
  explicitStartDate: string | null;
  explicitEndDate: string | null;
  now: Date;
}): ParsedDateRange {
  const {
    message,
    explicitTargetDate,
    explicitStartDate,
    explicitEndDate,
    now,
  } = params;
  const todayStr = formatIsoDateUtc(now);
  const lower = message.toLowerCase();

  if (explicitStartDate || explicitEndDate) {
    const start = explicitStartDate || explicitEndDate;
    const end = explicitEndDate || explicitStartDate;
    return {
      targetDate: start === end ? start : null,
      startDate: start,
      endDate: end,
      label: start === end ? start : `${start} to ${end}`,
    };
  }

  const allIsoDates = Array.from(
    message.matchAll(/\b(\d{4}-\d{2}-\d{2})\b/g),
  ).map((m) => m[1]);
  if (allIsoDates.length >= 2) {
    const sorted = [allIsoDates[0], allIsoDates[1]].sort();
    return {
      targetDate: null,
      startDate: sorted[0],
      endDate: sorted[1],
      label: `${sorted[0]} to ${sorted[1]}`,
    };
  }

  if (explicitTargetDate || allIsoDates.length === 1) {
    const d = explicitTargetDate || allIsoDates[0];
    return { targetDate: d, startDate: d, endDate: d, label: d };
  }

  const lastDaysMatch = lower.match(/\b(?:last|past)\s+(\d{1,3})\s+days?\b/);
  if (lastDaysMatch) {
    const days = Math.min(Math.max(Number(lastDaysMatch[1]) || 7, 1), 365);
    const start = addDaysIso(now, -(days - 1));
    return {
      targetDate: null,
      startDate: start,
      endDate: todayStr,
      label: `${start} to ${todayStr} (last ${days} days)`,
    };
  }

  const lastWeeksMatch = lower.match(/\b(?:last|past)\s+(\d{1,2})\s+weeks?\b/);
  if (lastWeeksMatch) {
    const weeks = Math.min(Math.max(Number(lastWeeksMatch[1]) || 1, 1), 52);
    const start = addDaysIso(now, -(weeks * 7 - 1));
    return {
      targetDate: null,
      startDate: start,
      endDate: todayStr,
      label: `${start} to ${todayStr} (last ${weeks} weeks)`,
    };
  }

  if (/\b(?:last|past|this)\s+week\b/.test(lower)) {
    const start = addDaysIso(now, -6);
    return {
      targetDate: null,
      startDate: start,
      endDate: todayStr,
      label: `${start} to ${todayStr} (past 7 days)`,
    };
  }

  if (/\b(?:last|past|this)\s+month\b/.test(lower)) {
    const start = addDaysIso(now, -29);
    return {
      targetDate: null,
      startDate: start,
      endDate: todayStr,
      label: `${start} to ${todayStr} (past 30 days)`,
    };
  }

  if (/\byesterday\b/.test(lower)) {
    const yest = addDaysIso(now, -1);
    return { targetDate: yest, startDate: yest, endDate: yest, label: yest };
  }

  if (/\btoday\b/.test(lower) && isQuestionLike(lower)) {
    return {
      targetDate: todayStr,
      startDate: todayStr,
      endDate: todayStr,
      label: todayStr,
    };
  }

  return { targetDate: null, startDate: null, endDate: null, label: null };
}

function haversineKm(
  lat1: number,
  lon1: number,
  lat2: number,
  lon2: number,
): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) *
      Math.cos(toRad(lat2)) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  return Math.round(R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a)) * 10) /
    10;
}

const COMMON_STOP_WORDS = new Set([
  "what",
  "which",
  "when",
  "where",
  "how",
  "why",
  "who",
  "is",
  "are",
  "was",
  "were",
  "the",
  "a",
  "an",
  "for",
  "to",
  "of",
  "in",
  "on",
  "with",
  "my",
  "me",
  "i",
  "take",
  "taking",
  "took",
  "use",
  "used",
  "about",
  "side",
  "effect",
  "effects",
  "tablet",
  "tablets",
  "capsule",
  "capsules",
  "syrup",
  "medicine",
  "medicines",
  "medication",
  "drug",
  "dose",
  "doses",
  "explain",
  "tell",
  "can",
  "should",
  "safe",
  "interaction",
  "interactions",
  "composition",
  "find",
  "doctor",
  "clinic",
  "near",
  "nearby",
  "recommend",
  "book",
  "appointment",
  "please",
  "hello",
  "hi",
  "and",
  "or",
  "this",
  "that",
  "have",
  "had",
  "feel",
  "feeling",
]);

/**
 * STAGE 1: UNDERSTAND
 * Pre-extracts structured signals (date range, medicine query terms,
 * doctor/clinic specialty + location, red-flag terms) so Stage 2 executes
 * exact targeted Supabase queries before response generation.
 */
function stage1Understand(params: {
  message: string;
  explicitTargetDate: string | null;
  explicitStartDate: string | null;
  explicitEndDate: string | null;
  locationBody: unknown;
  now: Date;
}): UnderstandResult {
  const {
    message,
    explicitTargetDate,
    explicitStartDate,
    explicitEndDate,
    locationBody,
    now,
  } = params;
  const lower = message.toLowerCase();
  const dateRange = parseRequestedDateRange({
    message,
    explicitTargetDate,
    explicitStartDate,
    explicitEndDate,
    now,
  });

  const loc =
    locationBody && typeof locationBody === "object"
      ? (locationBody as Record<string, unknown>)
      : {};
  const rawLat = Number(loc.latitude);
  const rawLng = Number(loc.longitude);
  const patientLat = Number.isFinite(rawLat) && rawLat !== 0 ? rawLat : null;
  const patientLng = Number.isFinite(rawLng) && rawLng !== 0 ? rawLng : null;
  const cityHint = loc.city ? String(loc.city).trim() : null;

  const isMedicineIntent =
    /\b(medicine|medication|tablet|capsule|syrup|inhaler|ointment|cream|drops|injection|mg|mcg|ml|side effect|dosage|composition|generic|interaction|paracetamol|dolo|augmentin|amoxicillin|metformin|azithromycin|pantoprazole|cetirizine|ibuprofen|aspirin|atorvastatin|amlodipine)\b/i.test(
      message,
    );

  // Extract candidate drug search tokens
  const words = message
    .replace(/[^a-zA-Z0-9\s-]/g, " ")
    .split(/\s+/)
    .map((w) => w.trim().toLowerCase())
    .filter((w) => w.length >= 4 && !COMMON_STOP_WORDS.has(w));
  const medicineHints = Array.from(new Set(words)).slice(0, 5);

  const specialtyMap: Array<[RegExp, string]> = [
    [/\b(cardio|heart|chest pain|palpitation|bp|hypertension)\b/i, "Cardiology"],
    [/\b(derma|skin|rash|acne|eczema|itch)\b/i, "Dermatology"],
    [/\b(ortho|bone|joint|fracture|knee|back pain)\b/i, "Orthopedics"],
    [/\b(pediatr|child|baby|infant)\b/i, "Pediatrics"],
    [/\b(gynec|obstet|pregnan|period|pcos)\b/i, "Gynecology"],
    [/\b(ent|ear|nose|throat|sinus|tonsil)\b/i, "ENT"],
    [/\b(neuro|migraine|seizure|stroke|nerve|vertigo)\b/i, "Neurology"],
    [/\b(gastro|stomach|ulcer|acid|liver|diarrhea)\b/i, "Gastroenterology"],
    [/\b(pulmo|lung|asthma|breath|cough|wheeze)\b/i, "Pulmonology"],
    [/\b(diabet|thyroid|endocrin)\b/i, "Endocrinology"],
    [/\b(psych|anxiety|depress|sleep|insomnia)\b/i, "Psychiatry"],
    [/\b(eye|ophthalm|vision)\b/i, "Ophthalmology"],
    [/\b(dent|tooth|gum)\b/i, "Dentistry"],
  ];

  let specialtyHint: string | null = null;
  for (const [pattern, spec] of specialtyMap) {
    if (pattern.test(message)) {
      specialtyHint = spec;
      break;
    }
  }

  const hasRedFlagTerms =
    /\b(chest pain|shortness of breath|difficulty breathing|can't breathe|fainted|unconscious|stroke|paralysis|severe bleeding|suicidal|anaphylaxis|swelling of throat)\b/i.test(
      lower,
    );

  const durationMatch = message.match(
    /\b(?:for|since)\s+(?:past\s+)?(\d+\s+(?:hour|hours|day|days|week|weeks)|yesterday|morning|last\s+night)\b/i,
  );
  const durationHint = durationMatch ? durationMatch[0].trim() : null;

  const isCareProcedureIntent =
    /\b(how\s+to\s+(?:cure|treat|recover|manage|relieve|stop|reduce|calm)|what\s+(?:should\s+i\s+do|procedure|steps|to\s+do|remedy|remedies)|home\s+(?:care|remedy|remedies|treatment)|recover\s+from|get\s+rid\s+of|cold|cough|sore\s+throat|fever|acidity|indigestion|headache|body\s+ache|dehydration)\b/i.test(
      lower,
    ) && !hasRedFlagTerms;

  const isDoctorIntent =
    hasRedFlagTerms ||
    /\b(doctor|clinic|hospital|specialist|book|appointment|near me|nearby|consult|visit a doctor|which doctor)\b/i.test(
      lower,
    );

  return {
    dateRange,
    medicineHints,
    isMedicineIntent,
    isCareProcedureIntent,
    durationHint,
    isDoctorIntent,
    specialtyHint,
    cityHint,
    patientLat,
    patientLng,
    hasRedFlagTerms,
  };
}

/**
 * STAGE 2: RETRIEVE
 * Executes parallel SQL retrieval across Layers 1, 2, 3, internal verified
 * medicine catalogue, and real approved clinic/doctor availability.
 */
async function stage2Retrieve(params: {
  supabaseClient: ReturnType<typeof createClient>;
  patientId: string;
  understand: UnderstandResult;
}) {
  const { supabaseClient, patientId, understand } = params;
  const { dateRange, medicineHints, isMedicineIntent, isDoctorIntent } =
    understand;
  const targetQueryDate = dateRange.targetDate;
  const rangeStart = dateRange.startDate;
  const rangeEnd = dateRange.endDate;
  const rangeStartIso = rangeStart ? `${rangeStart}T00:00:00.000Z` : null;
  const rangeEndIso = rangeEnd ? `${rangeEnd}T23:59:59.999Z` : null;

  // Build medicine catalogue OR filter if candidate drug terms exist
  const medOrClauses = medicineHints
    .map((h) => {
      const safe = h.replace(/[%_,()]/g, "");
      return `name.ilike.%${safe}%,generic_name.ilike.%${safe}%,brand_name.ilike.%${safe}%,composition.ilike.%${safe}%`;
    })
    .filter(Boolean)
    .join(",");

  const shouldQueryMedicines =
    (isMedicineIntent || medicineHints.length > 0) && medOrClauses.length > 0;

  const [
    rawProfileRes,
    aiMemoryRes,
    conditionsRes,
    allergiesRes,
    medicalHistoryRes,
    recentLogsRes,
    targetDateLogsRes,
    rangeLogsRes,
    consultationsRes,
    rangeConsultationsRes,
    vitalsRes,
    prescriptionsRes,
    rangePrescriptionsRes,
    followupsRes,
    scheduledDosesRes,
    adherenceRes,
    rangeAdherenceRes,
    reportsMetaRes,
    reportExtractionsRes,
    rangeReportExtractionsRes,
    medicineMatchesRes,
    approvedClinicsRes,
    clinicDoctorsRes,
    doctorsRes,
    clinicFeesRes,
    availabilityRes,
  ] = await Promise.all([
    // LAYER 1: Identity
    safeQuerySingle(
      "profiles",
      supabaseClient
        .from("profiles")
        .select("*")
        .eq("id", patientId)
        .maybeSingle(),
    ),
    safeQueryRows(
      "careflow_ai_memory",
      supabaseClient
        .from("careflow_ai_memory")
        .select("category, fact_key, fact_value, updated_at")
        .eq("patient_id", patientId)
        .order("updated_at", { ascending: false }),
    ),
    safeQueryRows(
      "careflow_patient_conditions",
      supabaseClient
        .from("careflow_patient_conditions")
        .select("*")
        .eq("patient_id", patientId),
    ),
    safeQueryRows(
      "careflow_patient_allergies",
      supabaseClient
        .from("careflow_patient_allergies")
        .select("*")
        .eq("patient_id", patientId),
    ),
    safeQuerySingle(
      "careflow_patient_medical_history",
      supabaseClient
        .from("careflow_patient_medical_history")
        .select(
          "questionnaire_data, status, completion_percentage, last_reviewed_at",
        )
        .eq("patient_id", patientId)
        .maybeSingle(),
    ),

    // LAYER 2: Chronological Health Timeline
    safeQueryRows(
      "careflow_ai_daily_logs",
      supabaseClient
        .from("careflow_ai_daily_logs")
        .select(
          "id, log_date, raw_message, ai_reply, structured_tags, created_at",
        )
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15),
    ),
    targetQueryDate
      ? safeQueryRows(
          "careflow_ai_daily_logs(target)",
          supabaseClient
            .from("careflow_ai_daily_logs")
            .select(
              "id, log_date, raw_message, ai_reply, structured_tags, created_at",
            )
            .eq("patient_id", patientId)
            .eq("log_date", targetQueryDate)
            .order("created_at", { ascending: true }),
        )
      : Promise.resolve([]),
    rangeStart && rangeEnd
      ? safeQueryRows(
          "careflow_ai_daily_logs(range)",
          supabaseClient
            .from("careflow_ai_daily_logs")
            .select(
              "id, log_date, raw_message, ai_reply, structured_tags, created_at",
            )
            .eq("patient_id", patientId)
            .gte("log_date", rangeStart)
            .lte("log_date", rangeEnd)
            .order("log_date", { ascending: true })
            .limit(50),
        )
      : Promise.resolve([]),
    safeQueryRows(
      "careflow_consultations",
      supabaseClient
        .from("careflow_consultations")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15),
    ),
    rangeStartIso && rangeEndIso
      ? safeQueryRows(
          "careflow_consultations(range)",
          supabaseClient
            .from("careflow_consultations")
            .select("*")
            .eq("patient_id", patientId)
            .gte("created_at", rangeStartIso)
            .lte("created_at", rangeEndIso)
            .order("created_at", { ascending: false })
            .limit(25),
        )
      : Promise.resolve([]),
    safeQueryRows(
      "careflow_consultation_vitals",
      supabaseClient
        .from("careflow_consultation_vitals")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(10),
    ),
    safeQueryRows(
      "careflow_prescriptions",
      supabaseClient
        .from("careflow_prescriptions")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(20),
    ),
    rangeStartIso && rangeEndIso
      ? safeQueryRows(
          "careflow_prescriptions(range)",
          supabaseClient
            .from("careflow_prescriptions")
            .select("*")
            .eq("patient_id", patientId)
            .gte("created_at", rangeStartIso)
            .lte("created_at", rangeEndIso)
            .order("created_at", { ascending: false })
            .limit(25),
        )
      : Promise.resolve([]),
    safeQueryRows(
      "careflow_followups",
      supabaseClient
        .from("careflow_followups")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(10),
    ),
    safeQueryRows(
      "careflow_scheduled_doses",
      supabaseClient
        .from("careflow_scheduled_doses")
        .select("*")
        .eq("patient_id", patientId)
        .order("scheduled_time", { ascending: false })
        .limit(25),
    ),
    safeQueryRows(
      "careflow_medication_adherence",
      supabaseClient
        .from("careflow_medication_adherence")
        .select("*")
        .eq("patient_id", patientId)
        .order("recorded_at", { ascending: false })
        .limit(30),
    ),
    rangeStartIso && rangeEndIso
      ? safeQueryRows(
          "careflow_medication_adherence(range)",
          supabaseClient
            .from("careflow_medication_adherence")
            .select("*")
            .eq("patient_id", patientId)
            .gte("recorded_at", rangeStartIso)
            .lte("recorded_at", rangeEndIso)
            .order("recorded_at", { ascending: false })
            .limit(40),
        )
      : Promise.resolve([]),

    // LAYER 3: Linked Reports & Extractions (up to 25 newest first)
    safeQueryRows(
      "careflow_reports",
      supabaseClient
        .from("careflow_reports")
        .select(
          "id, title, report_type, report_date, storage_path, mime_type, extraction_id, consultation_id, created_at",
        )
        .eq("patient_id", patientId)
        .order("report_date", { ascending: false })
        .limit(25),
    ),
    safeQueryRows(
      "careflow_report_extractions",
      supabaseClient
        .from("careflow_report_extractions")
        .select(
          "id, report_id, file_name, storage_path, mime_type, report_date, report_type, plain_summary, extracted_metrics, flagged_findings, created_at",
        )
        .eq("patient_id", patientId)
        .order("report_date", { ascending: false })
        .limit(25),
    ),
    rangeStart && rangeEnd
      ? safeQueryRows(
          "careflow_report_extractions(range)",
          supabaseClient
            .from("careflow_report_extractions")
            .select(
              "id, report_id, file_name, storage_path, mime_type, report_date, report_type, plain_summary, extracted_metrics, flagged_findings, created_at",
            )
            .eq("patient_id", patientId)
            .gte("report_date", rangeStart)
            .lte("report_date", rangeEnd)
            .order("report_date", { ascending: false })
            .limit(25),
        )
      : Promise.resolve([]),

    // INTERNAL MEDICINE INTELLIGENCE (2,098 verified PMBI drugs)
    shouldQueryMedicines
      ? safeQueryRows(
          "careflow_medicine_catalogue",
          supabaseClient
            .from("careflow_medicine_catalogue")
            .select(
              "id, name, brand_name, generic_name, composition, strength, dosage_form, classification, overview, common_uses, side_effects, precautions, contraindications, drug_interactions, verification_status, mrp_inr, is_prescription_required",
            )
            .neq("clinical_verification_status", "unverified")
            .neq("identity_verification_status", "withdrawn")
            .or(medOrClauses)
            .limit(10),
        )
      : Promise.resolve([]),

    // NEARBY DOCTOR & CLINIC DISCOVERY (only when doctor/specialty/red-flag intent)
    isDoctorIntent
      ? safeQueryRows(
          "clinics",
          supabaseClient
            .from("clinics")
            .select(
              "id, name, address, city, state, pincode, phone, clinic_type, status, latitude, longitude, rating, review_count",
            )
            .eq("status", "approved")
            .limit(40),
        )
      : Promise.resolve([]),
    isDoctorIntent
      ? safeQueryRows(
          "clinic_doctors",
          supabaseClient
            .from("clinic_doctors")
            .select(
              "clinic_id, doctor_id, active, status, is_available, consultation_fee",
            )
            .eq("active", true)
            .eq("status", "active")
            .limit(80),
        )
      : Promise.resolve([]),
    isDoctorIntent
      ? safeQueryRows(
          "doctors",
          supabaseClient
            .from("doctors")
            .select(
              "id, doctor_id, specialization, qualification, experience, consultation_fee, is_available, rating, review_count",
            )
            .limit(80),
        )
      : Promise.resolve([]),
    isDoctorIntent
      ? safeQueryRows(
          "careflow_doctor_clinic_fees",
          supabaseClient
            .from("careflow_doctor_clinic_fees")
            .select("clinic_id, doctor_id, approved_fee, proposal_status")
            .eq("proposal_status", "approved")
            .limit(80),
        )
      : Promise.resolve([]),
    isDoctorIntent
      ? safeQueryRows(
          "careflow_doctor_availability",
          supabaseClient
            .from("careflow_doctor_availability")
            .select("doctor_id, clinic_id, day_of_week, start_time, end_time")
            .limit(160),
        )
      : Promise.resolve([]),
  ]);

  // Fetch doctor profile names if doctor matches are relevant
  let doctorProfiles: Array<Record<string, unknown>> = [];
  if (isDoctorIntent && clinicDoctorsRes.length > 0) {
    const docIds = Array.from(
      new Set(
        clinicDoctorsRes
          .map((d) => String(d.doctor_id ?? ""))
          .filter(Boolean),
      ),
    );
    if (docIds.length > 0) {
      doctorProfiles = await safeQueryRows(
        "profiles(doctors)",
        supabaseClient
          .from("profiles")
          .select("id, full_name")
          .in("id", docIds),
      );
    }
  }

  // Merge verified doctor + clinic + fee + geo + availability ranking
  const patientProfile = buildIdentityProfile(rawProfileRes);
  const effectiveCity = (
    understand.cityHint ||
    String(patientProfile?.city ?? "")
  )
    .trim()
    .toLowerCase();

  const clinicById = new Map<string, Record<string, unknown>>();
  for (const c of approvedClinicsRes) {
    clinicById.set(String(c.id), c);
  }
  const doctorById = new Map<string, Record<string, unknown>>();
  for (const d of doctorsRes) {
    if (d.id) doctorById.set(String(d.id), d);
    if (d.doctor_id) doctorById.set(String(d.doctor_id), d);
  }
  const profileNameById = new Map<string, string>();
  for (const p of doctorProfiles) {
    if (p.id && p.full_name) {
      profileNameById.set(String(p.id), String(p.full_name));
    }
  }
  const feeByPair = new Map<string, number>();
  for (const f of clinicFeesRes) {
    if (typeof f.approved_fee === "number") {
      feeByPair.set(`${f.clinic_id}:${f.doctor_id}`, f.approved_fee);
    }
  }
  const availDaysByPair = new Map<string, number[]>();
  for (const a of availabilityRes) {
    const key = `${a.clinic_id}:${a.doctor_id}`;
    const list = availDaysByPair.get(key) ?? [];
    const dow = Number(a.day_of_week);
    if (Number.isFinite(dow) && !list.includes(dow)) list.push(dow);
    availDaysByPair.set(key, list);
  }

  const recommendedDoctors: Array<Record<string, unknown>> = [];
  for (const assoc of clinicDoctorsRes) {
    const cid = String(assoc.clinic_id ?? "");
    const did = String(assoc.doctor_id ?? "");
    const clinic = clinicById.get(cid);
    if (!clinic) continue; // strict approved clinic filter
    const docRow = doctorById.get(did) ?? {};
    const spec = String(docRow.specialization ?? "General Physician");
    if (
      understand.specialtyHint &&
      !spec.toLowerCase().includes(understand.specialtyHint.toLowerCase()) &&
      !spec.toLowerCase().includes("general")
    ) {
      continue;
    }

    const fee =
      feeByPair.get(`${cid}:${did}`) ??
      assoc.consultation_fee ??
      docRow.consultation_fee ??
      null;
    const cLat =
      typeof clinic.latitude === "number" ? clinic.latitude : null;
    const cLng =
      typeof clinic.longitude === "number" ? clinic.longitude : null;
    const distanceKm =
      understand.patientLat !== null &&
      understand.patientLng !== null &&
      cLat !== null &&
      cLng !== null
        ? haversineKm(understand.patientLat, understand.patientLng, cLat, cLng)
        : null;

    const clinicCity = String(clinic.city ?? "");
    const cityMatches =
      effectiveCity.length > 0 &&
      clinicCity.toLowerCase().includes(effectiveCity);
    const ratingVal =
      typeof docRow.rating === "number" && docRow.rating > 0
        ? docRow.rating
        : typeof clinic.rating === "number"
          ? clinic.rating
          : 0;
    const rawName = profileNameById.get(did) || "CareFlow Doctor";
    const doctorName = rawName.toLowerCase().startsWith("dr.")
      ? rawName
      : `Dr. ${rawName}`;
    const availDays = availDaysByPair.get(`${cid}:${did}`) ?? [];

    recommendedDoctors.push({
      doctor_id: did,
      clinic_id: cid,
      doctor_name: doctorName,
      specialization: spec,
      qualification: docRow.qualification ?? "",
      clinic_name: clinic.name ?? "CareFlow Clinic",
      clinic_city: clinicCity,
      clinic_address: clinic.address ?? "",
      approved_fee: fee,
      rating: ratingVal,
      review_count: docRow.review_count ?? clinic.review_count ?? 0,
      distance_km: distanceKm,
      city_match: cityMatches,
      available_days: availDays.sort((a, b) => a - b),
      is_available: assoc.is_available !== false && docRow.is_available !== false,
    });
  }

  recommendedDoctors.sort((a, b) => {
    const specMatchA =
      understand.specialtyHint &&
      String(a.specialization ?? "")
        .toLowerCase()
        .includes(understand.specialtyHint.toLowerCase())
        ? 0
        : 1;
    const specMatchB =
      understand.specialtyHint &&
      String(b.specialization ?? "")
        .toLowerCase()
        .includes(understand.specialtyHint.toLowerCase())
        ? 0
        : 1;
    if (specMatchA !== specMatchB) return specMatchA - specMatchB;

    const dA = typeof a.distance_km === "number" ? a.distance_km : 999999;
    const dB = typeof b.distance_km === "number" ? b.distance_km : 999999;
    if (dA !== dB) return dA - dB;

    if (a.city_match !== b.city_match) return a.city_match ? -1 : 1;

    const rA = typeof a.rating === "number" ? a.rating : 0;
    const rB = typeof b.rating === "number" ? b.rating : 0;
    if (rA !== rB) return rB - rA;

    const fA = typeof a.approved_fee === "number" ? a.approved_fee : 999999;
    const fB = typeof b.approved_fee === "number" ? b.approved_fee : 999999;
    return fA - fB;
  });

  return {
    patientProfile,
    memories: aiMemoryRes,
    conditions: conditionsRes,
    allergies: allergiesRes,
    medicalHistory: medicalHistoryRes,
    recentLogsDesc: recentLogsRes,
    recentLogsChrono: [...recentLogsRes].reverse(),
    targetDateLogs: targetDateLogsRes,
    rangeLogs: rangeLogsRes,
    consultations: consultationsRes,
    rangeConsultations: rangeConsultationsRes,
    vitals: vitalsRes,
    prescriptions: prescriptionsRes,
    rangePrescriptions: rangePrescriptionsRes,
    followups: followupsRes,
    scheduledDoses: scheduledDosesRes,
    adherenceLogs: adherenceRes,
    rangeAdherenceLogs: rangeAdherenceRes,
    reportsMeta: reportsMetaRes,
    reports: reportExtractionsRes,
    rangeReports: rangeReportExtractionsRes,
    medicineMatches: medicineMatchesRes,
    recommendedDoctors: recommendedDoctors.slice(0, 5),
  };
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
    for (const log of recentLogsChrono.slice(-10)) {
      const userMsg = String(log.raw_message ?? "").trim();
      const modelReply = String(log.ai_reply ?? "").trim();
      if (userMsg) {
        contents.push({
          role: "user",
          parts: [
            {
              text: `[Date: ${log.log_date || "unknown"}] ${userMsg}`,
            },
          ],
        });
      }
      if (modelReply) {
        contents.push({ role: "model", parts: [{ text: modelReply }] });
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

function buildFallbackResponse(params: {
  message: string;
  logDate: string;
  understand: UnderstandResult;
  retrieved: Awaited<ReturnType<typeof stage2Retrieve>>;
}): {
  mode: string;
  response: string;
  shouldLogToTimeline: boolean;
  structuredTags: StructuredTags;
} {
  const { message, logDate, understand, retrieved } = params;
  const lower = message.toLowerCase().trim();
  const { dateRange, hasRedFlagTerms } = understand;

  if (isGreetingOrThanks(lower)) {
    return {
      mode: "casual_chat",
      response:
        "1. Greeting: Hi! I'm CareFlow AI.\n2. Medicines & reports: Ask about any medicine or upload a PDF/photo report anytime.\n3. Care & history: Ask everyday care steps or check your saved health timeline.\n4. Clinic visits: Ask me to find approved nearby doctors whenever you need a checkup.",
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (hasRedFlagTerms) {
    const docTip = retrieved.recommendedDoctors.length > 0
      ? `Nearby option: ${retrieved.recommendedDoctors[0].doctor_name} at ${retrieved.recommendedDoctors[0].clinic_name}.`
      : "Use Nearby Doctors to locate the closest open clinic or hospital.";
    return {
      mode: "health_update",
      response:
        `1. Urgent alert: These symptoms need fast in-person medical evaluation.\n2. Immediate action: Please visit the nearest emergency center or clinic right away.\n3. Nearest CareFlow option: ${docTip}\n4. Safety reminder: Do not drive yourself if you feel dizzy, faint, or short of breath.`,
      shouldLogToTimeline: true,
      structuredTags: {
        symptoms: [message.slice(0, 80)],
        severity: "severe",
        triggers: [],
        meds_mentioned: [],
        summary: `Urgent red-flag symptom reported: ${message.slice(0, 120)}`,
      },
    };
  }

  if (
    understand.isMedicineIntent &&
    retrieved.medicineMatches.length > 0
  ) {
    const med = retrieved.medicineMatches[0];
    const uses = cleanStringArray(med.common_uses).slice(0, 3).join(", ");
    const precautions = cleanStringArray(med.precautions).slice(0, 2).join("; ");
    const sideEffects = cleanStringArray(med.side_effects).slice(0, 3).join(", ");
    return {
      mode: "medicine_query",
      response:
        `1. What it is used for: ${med.name} (${med.generic_name} ${med.strength}) — ${med.overview}${uses ? ` Common uses: ${uses}.` : ""}\n` +
        `2. How to take safely: ${precautions || "Follow the exact dose and timing prescribed by your doctor, and avoid taking extra doses."}\n` +
        `3. Common side effects: ${sideEffects || "Mild stomach upset or nausea can happen in some people."}\n` +
        `4. Important warning / when to ask a doctor: Check your allergies and ask an in-clinic doctor if symptoms continue or you notice a rash.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (
    understand.isCareProcedureIntent &&
    !lower.includes("report") &&
    !lower.includes("consultation") &&
    !understand.isMedicineIntent &&
    !understand.isDoctorIntent
  ) {
    const allergyNotes = retrieved.allergies
      .map((a) => String(a.allergen ?? a.name ?? "").trim())
      .filter(Boolean);
    const safetySuffix = allergyNotes.length > 0
      ? ` (Note your saved allergies: ${allergyNotes.join(", ")}.)`
      : "";

    if (/\b(cold|cough|sore throat|runny nose|congestion)\b/.test(lower)) {
      return {
        mode: "care_procedure",
        response:
          `1. Step 1 (Rest & fluids): Rest well and drink warm water, clear soup, or herbal tea through the day.\n` +
          `2. Step 2 (Home relief): Do warm salt-water gargles 2–3 times daily and breathe plain warm steam for a blocked nose.\n` +
          `3. Step 3 (What to avoid): Skip very cold drinks, smoke, and dusty air until your throat and nose settle.${safetySuffix}\n` +
          `4. When to visit a clinic doctor: How many days have you had these symptoms, and do you have a high fever or tight breathing? Visit a clinic if fever lasts over 3 days.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }

    if (/\b(fever|temperature|chills)\b/.test(lower)) {
      return {
        mode: "care_procedure",
        response:
          `1. Step 1 (Rest & fluids): Rest in a cool room and take small, frequent sips of water or oral rehydration fluids.\n` +
          `2. Step 2 (Home relief): Wear light clothes, check your temperature every 4–6 hours, and use a lukewarm water forehead sponge.\n` +
          `3. Step 3 (What to avoid): Avoid heavy blankets, alcohol, and unprescribed painkillers on an empty stomach.${safetySuffix}\n` +
          `4. When to visit a clinic doctor: What is your temperature right now, and how many days has it lasted? See a clinic doctor right away if fever goes above 102°F or stays past 2–3 days.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }

    if (/\b(acidity|heartburn|gas|indigestion|stomach)\b/.test(lower)) {
      return {
        mode: "care_procedure",
        response:
          `1. Step 1 (Rest & fluids): Sip plain cool water slowly and eat small, simple home-cooked meals.\n` +
          `2. Step 2 (Home relief): Stay upright for at least 2 hours after eating and loosen tight waist clothing.\n` +
          `3. Step 3 (What to avoid): Skip spicy, oily, fried, or sour foods, fizzy drinks, and coffee on an empty stomach.${safetySuffix}\n` +
          `4. When to visit a clinic doctor: Do you feel chest tightness or severe pain? Visit an in-clinic doctor if pain feels strong or lasts over 2 days.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }

    return {
      mode: "care_procedure",
      response:
        `1. Step 1 (Rest & fluids): Slow down, rest well today, and drink plenty of clean water.\n` +
        `2. Step 2 (Home relief): Eat light, simple home food and note when your symptoms feel better or worse.\n` +
        `3. Step 3 (What to avoid): Avoid heavy exertion, skipped meals, smoke, or known personal triggers.${safetySuffix}\n` +
        `4. When to visit a clinic doctor: How long have you felt this way? Book an in-clinic visit if symptoms worsen or do not ease within 2–3 days.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (
    understand.isDoctorIntent &&
    retrieved.recommendedDoctors.length > 0
  ) {
    const top = retrieved.recommendedDoctors[0];
    const dist =
      typeof top.distance_km === "number" ? ` (${top.distance_km} km away)` : "";
    const fee =
      top.approved_fee != null ? `₹${top.approved_fee}` : "clinic standard fee";
    return {
      mode: "doctor_recommendation",
      response:
        `1. Best clinic match: ${top.doctor_name} (${top.specialization}) at ${top.clinic_name}${dist}.\n` +
        `2. Location & fee: ${top.clinic_city || "Approved clinic"} • Consultation fee: ${fee}.\n` +
        `3. Next step: Tap Book Clinic Visit on the card below to pick a date and open slot.\n` +
        `4. Clinic visit reminder: Carry any recent reports or medicines you are taking.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("my age") || lower.includes("how old am i")) {
    const ageMem = retrieved.memories.find((m) => m.fact_key === "age");
    const knownAge = ageMem?.fact_value ?? retrieved.patientProfile?.age;
    return {
      mode: "history_recall",
      response: knownAge
        ? `1. Main finding: Your saved CareFlow age is ${knownAge}.\n2. Source: Stored in your CareFlow profile and personal memory.\n3. Update anytime: Tell me if your profile details change.\n4. Next step: Ask me whenever you want to review other saved profile facts.`
        : `1. Main finding: Your age is not saved in CareFlow yet.\n2. What it means: No profile or memory entry exists for age.\n3. Easy fix: Reply with your age and I will save it safely.\n4. Next step: Your future doctors will see accurate profile context once updated.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("missed") || lower.includes("skipped")) {
    const source =
      retrieved.rangeAdherenceLogs.length > 0
        ? retrieved.rangeAdherenceLogs
        : retrieved.adherenceLogs;
    const missed = source.filter((a) => {
      const st = String(a.status ?? "").toLowerCase();
      return st === "missed" || st === "skipped" || st === "not_taken";
    });
    if (missed.length === 0) {
      return {
        mode: "history_recall",
        response:
          `1. Main finding: No missed or skipped medicine doses were found${dateRange.label ? ` for ${dateRange.label}` : ""}.\n` +
          `2. What it means in simple words: Your recorded dose log looks on track.\n` +
          `3. Comparison with past records: No gaps flagged in CareFlow adherence logs.\n` +
          `4. Next step to discuss with your doctor: Keep confirming doses daily in Today's Medications.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }
    const items = missed
      .slice(0, 5)
      .map(
        (m) =>
          `${m.medication_name ?? "Medication"} (${m.status ?? "missed"} on ${String(m.recorded_at ?? m.dose_time ?? "").slice(0, 10) || "recent"})`,
      )
      .join(", ");
    return {
      mode: "history_recall",
      response:
        `1. Main finding: Missed or skipped doses recorded${dateRange.label ? ` (${dateRange.label})` : ""}: ${items}.\n` +
        `2. What it means in simple words: Some scheduled medicine timings were missed.\n` +
        `3. Comparison with past records: Pulled directly from your medication adherence table.\n` +
        `4. Next step to discuss with your doctor: Ask your doctor before doubling any missed dose.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("allerg")) {
    const allergyList = [
      ...retrieved.allergies.map((a) =>
        String(a.allergen_name ?? a.allergen ?? a.name ?? "").trim(),
      ),
      ...retrieved.memories
        .filter((m) => m.category === "allergy")
        .map((m) => String(m.fact_value ?? "").trim()),
    ].filter(Boolean);
    return {
      mode: "history_recall",
      response: allergyList.length > 0
        ? `1. Main finding: Saved allergies: ${allergyList.join(", ")}.\n2. What it means in simple words: CareFlow avoids suggesting these triggers.\n3. Source: Checked across your allergies table and long-term memory.\n4. Next step to discuss with your doctor: Always confirm these before taking any new medicine.`
        : `1. Main finding: No allergies are currently saved in your profile.\n2. What it means in simple words: None have been logged or added yet.\n3. Easy update: Tell me any medicine or food allergy and I will remember it.\n4. Next step: Share known allergies during clinic visits too.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("consultation") || lower.includes("last visit")) {
    const list =
      retrieved.rangeConsultations.length > 0
        ? retrieved.rangeConsultations
        : retrieved.consultations;
    if (list.length === 0) {
      return {
        mode: "history_recall",
        response:
          `1. Main finding: No past clinic consultations are recorded yet.\n2. What it means in simple words: Your visit history is currently empty.\n3. Easy check: Completed in-clinic visits will appear here automatically.\n4. Next step: Use Nearby Doctors when you are ready to book a clinic visit.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }
    const latest = list[0];
    return {
      mode: "history_recall",
      response:
        `1. Main finding: Doctor-confirmed consultation (${String(latest.created_at ?? "").slice(0, 10) || "recent"}) — Diagnosis: ${latest.diagnosis ?? "N/A"}.\n` +
        `2. What it means in simple words: ${latest.notes ? String(latest.notes).slice(0, 120) : "Recorded during your in-clinic checkup."}\n` +
        `3. Comparison with past records: ${list.length} consultation(s) found in your CareFlow timeline.\n` +
        `4. Next step to discuss with your doctor: Follow your prescribed plan and book a follow-up if symptoms return.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (lower.includes("report") && retrieved.reports.length > 0) {
    const latest = retrieved.reports[0];
    const prev = retrieved.reports.length > 1 ? retrieved.reports[1] : null;
    return {
      mode: "history_recall",
      response:
        `1. Main finding: Latest report "${latest.file_name}" (${latest.report_type}, ${latest.report_date}).\n` +
        `2. What it means in simple words: ${String(latest.plain_summary ?? "").replace(/\n+/g, " ").trim()}\n` +
        `3. Comparison with past records: ${prev ? `Previous report on ${prev.report_date} (${prev.report_type}) is also saved in your records.` : "No older report available for comparison yet."}\n` +
        `4. Next step to discuss with your doctor: Review flagged values with your clinic doctor during your next visit.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (
    lower.includes("what happened") ||
    dateRange.targetDate !== null ||
    dateRange.startDate !== null
  ) {
    const matchingLogs =
      dateRange.startDate && dateRange.startDate !== dateRange.endDate
        ? retrieved.rangeLogs
        : dateRange.targetDate
          ? retrieved.targetDateLogs
          : retrieved.recentLogsDesc;
    const dateLabel = dateRange.label || dateRange.targetDate || logDate;
    if (
      matchingLogs.length === 0 &&
      retrieved.rangeConsultations.length === 0 &&
      retrieved.rangeReports.length === 0
    ) {
      return {
        mode: "history_recall",
        response:
          `1. Main finding: No health logs, consultations, or reports were found for ${dateLabel}.\n` +
          `2. What it means in simple words: Nothing was saved in CareFlow during that period.\n` +
          `3. Comparison with past records: Ask about another date or upload past reports anytime.\n` +
          `4. Next step: Log how you feel today if you want to start tracking.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }
    const items = [
      ...matchingLogs.map(
        (l) => `[Log ${l.log_date ?? ""}] ${l.raw_message ?? ""}`,
      ),
      ...retrieved.rangeConsultations.map(
        (c) =>
          `[Clinic Visit ${String(c.created_at ?? "").slice(0, 10)}] ${c.diagnosis ?? "Visit"}`,
      ),
      ...retrieved.rangeReports.map(
        (r) =>
          `[Report ${r.report_date ?? ""}] ${r.file_name ?? "Report"}`,
      ),
    ]
      .filter(Boolean)
      .slice(0, 4);
    const numbered = items
      .map((line, idx) => `${idx + 1}. ${line}`)
      .join("\n");
    return {
      mode: "history_recall",
      response: numbered,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  return {
    mode: "general_question",
    response:
      "1. Connection issue: I could not reach CareFlow AI right now.\n2. Safety check: This message was not logged to your health timeline.\n3. What you can do: Please retry your question in a moment.\n4. Urgent help: Visit a clinic or emergency service directly if symptoms feel severe.",
    shouldLogToTimeline: false,
    structuredTags: emptyStructuredTags(),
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
    // Authenticate caller JWT
    const authHeader =
      req.headers.get("Authorization") || req.headers.get("authorization");
    if (!authHeader) {
      console.error("[careflow-health-chat] 401: Missing Authorization header");
      return jsonResponse({ error: "Missing Authorization header" }, 401);
    }

    const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
    const accessToken = bearerMatch?.[1]?.trim();
    if (!accessToken) {
      return jsonResponse(
        { error: "Unauthorized: Invalid Authorization header format" },
        401,
      );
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
      global: { headers: { Authorization: `Bearer ${accessToken}` } },
    });

    const {
      data: { user },
      error: userError,
    } = await supabaseClient.auth.getUser();
    if (userError || !user) {
      return jsonResponse(
        { error: "Unauthorized: Invalid or expired user session" },
        401,
      );
    }
    const patientId = user.id;

    // Parse body
    const body = await req.json().catch(() => ({}));
    const message = (body.message || "").toString().trim();
    const explicitTargetDate = body.target_date
      ? body.target_date.toString().trim()
      : null;
    const explicitStartDate = body.start_date
      ? body.start_date.toString().trim()
      : null;
    const explicitEndDate = body.end_date
      ? body.end_date.toString().trim()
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

    // STAGE 1: UNDERSTAND
    const understand = stage1Understand({
      message,
      explicitTargetDate,
      explicitStartDate,
      explicitEndDate,
      locationBody: body.location,
      now,
    });

    // STAGE 2: RETRIEVE
    const retrieved = await stage2Retrieve({
      supabaseClient,
      patientId,
      understand,
    });

    // STAGE 3: RESPOND
    const systemPrompt = `You are CareFlow AI, a calm, clear health assistant connected to the patient's verified SQL health records.

PIPELINE CONTRACT (UNDERSTAND -> RETRIEVE -> RESPOND -> UPDATE & SAVE):
- Current Date: ${todayStr}
- Current Timestamp: ${effectiveCurrentTime}
- Active Date Filter: ${understand.dateRange.label || explicitTargetDate || "None"}

LAYER 1 (IDENTITY & MEMORY):
- Profile: ${JSON.stringify(retrieved.patientProfile)}
- Living Memory (careflow_ai_memory): ${JSON.stringify(retrieved.memories)}
- Patient Conditions: ${JSON.stringify(retrieved.conditions)}
- Patient Allergies: ${JSON.stringify(retrieved.allergies)}
- Medical History Questionnaire: ${JSON.stringify(retrieved.medicalHistory)}

LAYER 2 (TIMELINE & CLINICAL RECORDS):
- Recent Daily Logs: ${JSON.stringify(retrieved.recentLogsChrono)}
- Target Date Logs: ${JSON.stringify(retrieved.targetDateLogs)}
- Date-Range Logs: ${JSON.stringify(retrieved.rangeLogs)}
- Doctor Consultations: ${JSON.stringify(retrieved.consultations)}
- Consultation Vitals: ${JSON.stringify(retrieved.vitals)}
- Active/Historical Prescriptions: ${JSON.stringify(retrieved.prescriptions)}
- Follow-ups: ${JSON.stringify(retrieved.followups)}
- Scheduled Doses: ${JSON.stringify(retrieved.scheduledDoses)}
- Medication Adherence: ${JSON.stringify(retrieved.adherenceLogs)}
- Date-Range Consultations/Prescriptions/Adherence: ${JSON.stringify({ consultations: retrieved.rangeConsultations, prescriptions: retrieved.rangePrescriptions, adherence: retrieved.rangeAdherenceLogs })}

LAYER 3 (VERIFIED REPORTS):
- Report Records (careflow_reports): ${JSON.stringify(retrieved.reportsMeta)}
- Report Extractions (careflow_report_extractions, newest 25): ${JSON.stringify(retrieved.reports)}
- Date-Range Reports: ${JSON.stringify(retrieved.rangeReports)}

INTERNAL VERIFIED MEDICINE CATALOGUE MATCHES (PMBI):
- Verified Catalogue Matches: ${JSON.stringify(retrieved.medicineMatches)}

NEARBY APPROVED DOCTORS & CLINICS:
- Ranked Doctor Matches: ${JSON.stringify(retrieved.recommendedDoctors)}

8-MODE ROUTER — CLASSIFY INTO ONE MODE:
1. "casual_chat": greetings, thanks, or durable personal profile facts. Set log_to_timeline=false; emit memory_updates if new personal/allergy/condition/medication/lifestyle facts were stated.
2. "care_procedure": everyday health/recovery or self-care step questions (e.g., "how to cure cold", "what procedure to follow for fever/acidity/cough", "what should I do now"). Tailor safely to Layer 1 allergies/conditions/prescriptions, ask 1–2 short clarifying questions inside Point 4 if needed, and NEVER prescribe prescription-only drugs or recommend telemedicine/video calls. Set log_to_timeline=false.
3. "general_question": general wellness/body/next-dose questions. Set log_to_timeline=false.
4. "medicine_query": asking about any medicine, composition, usage, dosage safety, side effect, or drug interaction. Answer strictly using Verified Catalogue Matches and patient's Prescriptions/Allergies; never invent unverified medicines. Set log_to_timeline=false.
5. "doctor_recommendation": asking for nearby in-clinic doctors, clinics, specialists, booking, or experiencing red-flag symptoms. Summarize top matched approved clinics/doctors (distance, specialty, fee) and invite them to book an in-clinic visit from the cards shown in UI. Never suggest video calls or telemedicine. Set log_to_timeline=false.
6. "history_recall": asking about past symptoms, diagnoses, vitals, prescribed drugs, missed doses, date ranges, or comparing medical reports. Ground every number/date strictly in Layer 1/2/3 SQL results and distinguish Doctor-confirmed diagnosis vs. Verified report value vs. Patient-reported log. Set log_to_timeline=false.
7. "report_upload": confirming or discussing a newly attached medical report.
8. "health_update": actively reporting a personal acute symptom, vital reading, or medication intake right now. Set log_to_timeline=true and populate symptoms/severity/triggers/mentioned_medications/health_summary.

MANDATORY NUMBERED-POINT RESPONSE FORMAT (NO PARAGRAPH WALLS):
- EVERY "response" MUST be formatted as clear, short, numbered points ("1.", "2.", "3.", "4.") separated by newlines — NEVER write paragraphs.
- Keep each point to one simple everyday sentence without medical jargon.
- Use these exact structures:
  * Medicine Queries ("medicine_query"):
    1. What it is used for: ...
    2. How to take safely: ...
    3. Common side effects: ...
    4. Important warning / when to ask a doctor: ...
  * Care Procedures / Everyday Symptoms ("care_procedure", "health_update", "general_question"):
    1. Step 1 (Rest & fluids): ...
    2. Step 2 (Home relief): ...
    3. Step 3 (What to avoid): ...
    4. When to visit a clinic doctor: ...
  * Report Explanations & History Recall ("report_upload", "history_recall"):
    1. Main finding: ...
    2. What it means in simple words: ...
    3. Comparison with past records (if available): ...
    4. Next step to discuss with your doctor: ...
  * Nearby Doctor Recommendations ("doctor_recommendation"):
    1. Best clinic match: ...
    2. Location & fee: ...
    3. Availability & next step: ...
    4. What to carry to your clinic visit: ...

SAFETY & PERSISTENCE RULES:
- CareFlow supports **in-clinic visits + continuous AI health memory** ONLY—never mention or suggest telemedicine, video consultations, or online video calls.
- ONLY set "log_to_timeline": true when mode is "health_update" or "report_upload". NEVER set "log_to_timeline": true for medicine_query, general_question, care_procedure, history_recall, doctor_recommendation, or casual_chat.
- NEVER write "Saved to your database/records" yourself because Stage 4 executes after you reply and the client UI renders the real Stage 4 persistence badge.
- Do NOT append repetitive legal disclaimers. Never diagnose or prescribe.
- Output ONLY valid JSON matching:
{
  "mode": "general_question | care_procedure | health_update | history_recall | report_upload | medicine_query | doctor_recommendation | casual_chat",
  "response": "1. ...\\n2. ...\\n3. ...\\n4. ...",
  "log_to_timeline": false,
  "symptoms": [],
  "severity": "",
  "triggers": [],
  "mentioned_medications": [],
  "health_summary": "",
  "memory_updates": [
    { "category": "personal|allergy|condition|medication|lifestyle", "fact_key": "snake_case_key", "fact_value": "value" }
  ],
  "include_doctor_cards": false,
  "include_medicine_cards": false
}`;

    const conversationContents = buildConversationContents(
      body.history,
      retrieved.recentLogsChrono,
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

    let mode = "";
    let reply = "";
    let shouldLogToTimeline = false;
    let structuredTags: StructuredTags = emptyStructuredTags();
    let memoryUpdates: MemoryUpdate[] = [];
    let includeDoctorCards =
      understand.isDoctorIntent && retrieved.recommendedDoctors.length > 0;
    let includeMedicineCards =
      understand.isMedicineIntent && retrieved.medicineMatches.length > 0;

    if (geminiApiKey) {
      const geminiRes = await callGeminiWithFallback(geminiApiKey, {
        systemInstruction: { parts: [{ text: systemPrompt }] },
        contents: conversationContents,
        generationConfig: {
          responseMimeType: "application/json",
          temperature: 0.35,
        },
      });

      if (geminiRes && geminiRes.status === 200) {
        const geminiData = await geminiRes.json();
        const candidateText =
          geminiData?.candidates?.[0]?.content?.parts?.[0]?.text;

        if (candidateText) {
          try {
            const parsed = JSON.parse(stripJsonFences(String(candidateText)));
            const rawMode = String(parsed.mode ?? parsed.intent ?? "")
              .trim()
              .toLowerCase();
            const rawLogFlag =
              parsed.log_to_timeline === true ||
              parsed.should_log_to_timeline === true;

            mode = VALID_MODES.has(rawMode)
              ? rawMode
              : rawLogFlag
                ? "health_update"
                : "general_question";

            reply = String(parsed.response ?? parsed.reply ?? "").trim();
            shouldLogToTimeline =
              TIMELINE_LOGGABLE_MODES.has(mode) && rawLogFlag;

            if (
              mode === "doctor_recommendation" ||
              parsed.include_doctor_cards === true ||
              (understand.hasRedFlagTerms &&
                retrieved.recommendedDoctors.length > 0)
            ) {
              includeDoctorCards = retrieved.recommendedDoctors.length > 0;
            }
            if (
              mode === "medicine_query" ||
              parsed.include_medicine_cards === true
            ) {
              includeMedicineCards = retrieved.medicineMatches.length > 0;
            }

            if (shouldLogToTimeline) {
              const rawTags =
                parsed.structured_tags && typeof parsed.structured_tags === "object"
                  ? (parsed.structured_tags as Record<string, unknown>)
                  : {};
              const sev = String(parsed.severity ?? rawTags.severity ?? "")
                .trim()
                .toLowerCase();
              structuredTags = {
                symptoms: cleanStringArray(parsed.symptoms ?? rawTags.symptoms),
                severity: ["mild", "moderate", "severe"].includes(sev) ? sev : "",
                triggers: cleanStringArray(parsed.triggers ?? rawTags.triggers),
                meds_mentioned: cleanStringArray(
                  parsed.mentioned_medications ??
                    parsed.meds_mentioned ??
                    rawTags.mentioned_medications ??
                    rawTags.meds_mentioned,
                ),
                summary: String(
                  parsed.health_summary ??
                    rawTags.health_summary ??
                    rawTags.summary ??
                    "",
                ).trim(),
              };
            }

            memoryUpdates = normalizeMemoryUpdates(parsed.memory_updates);
          } catch (parseErr) {
            console.error(
              "[careflow-health-chat] Failed to parse Gemini JSON:",
              parseErr,
            );
            reply = String(candidateText).trim();
            mode = "general_question";
            shouldLogToTimeline = false;
          }
        }
      }
    }

    if (!reply) {
      const fb = buildFallbackResponse({
        message,
        logDate,
        understand,
        retrieved,
      });
      mode = fb.mode;
      reply = fb.response;
      shouldLogToTimeline = fb.shouldLogToTimeline;
      structuredTags = fb.structuredTags;
      includeDoctorCards =
        (mode === "doctor_recommendation" || understand.isDoctorIntent) &&
        retrieved.recommendedDoctors.length > 0;
      includeMedicineCards =
        mode === "medicine_query" && retrieved.medicineMatches.length > 0;
    }

    // STAGE 4: UPDATE & SAVE (VERIFIED PERSISTENCE)
    let savedMemories: Array<Record<string, unknown>> = [];
    let memorySaved = memoryUpdates.length === 0;
    let memoryErrorMessage: string | null = null;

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
        memorySaved = false;
        memoryErrorMessage = memoryError.message;
      } else {
        savedMemories = Array.isArray(upsertedMemories) ? upsertedMemories : [];
        memorySaved = savedMemories.length > 0;
      }
    }

    let savedLog: Record<string, unknown> | null = null;
    let logSaved = !shouldLogToTimeline;
    let logErrorMessage: string | null = null;

    if (shouldLogToTimeline && TIMELINE_LOGGABLE_MODES.has(mode)) {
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

      if (saveError || !insertedLog) {
        console.error(
          "[careflow-health-chat] Error saving log to careflow_ai_daily_logs:",
          saveError,
        );
        logSaved = false;
        logErrorMessage = saveError?.message || "Failed to insert daily health log.";
      } else {
        savedLog = insertedLog;
        logSaved = true;
      }
    }

    const dbSaved = memorySaved && logSaved;
    const persistenceError = memoryErrorMessage || logErrorMessage;

    return jsonResponse({
      // Standardized v2 response fields
      mode,
      response: reply,
      log_to_timeline: shouldLogToTimeline,
      symptoms: structuredTags.symptoms,
      severity: structuredTags.severity,
      triggers: structuredTags.triggers,
      mentioned_medications: structuredTags.meds_mentioned,
      health_summary: structuredTags.summary,
      memory_updates: memoryUpdates,
      date_range:
        understand.dateRange.startDate && understand.dateRange.endDate
          ? {
              start_date: understand.dateRange.startDate,
              end_date: understand.dateRange.endDate,
            }
          : null,
      // Stage 4 explicit verified persistence receipt
      persistence: {
        storage_saved: false,
        db_saved: dbSaved,
        memory_saved: memorySaved,
        log_saved: logSaved,
        log_id: savedLog?.id ?? null,
        memory_count: savedMemories.length,
        error: persistenceError,
      },
      // Structured rich payloads for simplified CareFlow AI UI
      recommended_doctors: includeDoctorCards
        ? retrieved.recommendedDoctors
        : [],
      medicine_info: includeMedicineCards
        ? retrieved.medicineMatches.slice(0, 3)
        : [],
      // Legacy compatible aliases
      intent: mode,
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
