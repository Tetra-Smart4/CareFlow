import { createClient } from "supabase";
import {
  buildGeminiGenerateUrl,
  buildGeminiThinkingConfig,
  detailLevelInstruction,
  detectMessageLanguage,
  extractGeminiCandidateInfo,
  fetchWithTotalTimeout,
  getChatModels,
  getIstDateParts,
  languageInstruction,
  normalizeDetailLevel,
  normalizeLanguage,
  recordDeadModel,
  recordNoThinkingModel,
  recordWorkingModel,
  sanitizePostgrestFilterValue,
  shouldSkipThinking,
} from "../_shared/gemini_config.ts";
import {
  buildAiErrorReply,
  buildInstantGreetingReply,
  buildInstantSmallTalkReply,
  buildInstantTimeReply,
  buildTodayMedicinesReply,
  classifyFastRoute,
  extractFirstName,
  filterFreshMemories,
  isExplicitHistoryQuery,
  type ChatRoute,
} from "../_shared/chat_router.ts";
import {
  computeBiomarkerTrends,
  type BiomarkerTrendDiff,
} from "../_shared/biomarkers.ts";

const CHAT_PER_CALL_TIMEOUT_MS = 6000;
const CHAT_SUMMARY_TIMEOUT_MS = 4800;
const CHAT_TOTAL_BUDGET_MS = 11500;
const DB_QUERY_TIMEOUT_MS = 2800;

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
  "report_finding",
  "observation",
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

interface CareDiagramStep {
  step: number;
  title: string;
  caption: string;
  icon_name: string;
}

interface CareDiagram {
  title: string;
  subtitle: string;
  steps: CareDiagramStep[];
  tip: string;
}

type PersonScope = "first_person" | "third_person";

interface HealthMemoryDraft {
  category: string;
  condition_key: string;
  condition_label: string;
  severity: string;
  notes?: string;
}

interface UnderstandResult {
  personScope: PersonScope;
  dateRange: ParsedDateRange;
  medicineHints: string[];
  isMedicineIntent: boolean;
  isCareProcedureIntent: boolean;
  isReproductiveHealthIntent: boolean;
  isPregnancyTerminationIntent: boolean;
  isImageOrDiagramIntent: boolean;
  isFoodDietIntent: boolean;
  isConditionFollowUpIntent: boolean;
  isPersonalHealthSummaryIntent: boolean;
  hasFirstPersonHealthReport: boolean;
  firstPersonSymptoms: string[];
  firstPersonVitals: string[];
  extractedHealthMemory: HealthMemoryDraft[];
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

async function withQueryTimeout<T>(
  table: string,
  queryPromise: PromiseLike<T>,
  timeoutMs: number = DB_QUERY_TIMEOUT_MS,
): Promise<T | null> {
  let timerId: number | undefined;
  const timeoutPromise = new Promise<null>((resolve) => {
    timerId = setTimeout(() => {
      console.error(
        `[careflow-health-chat] Query timeout (${timeoutMs}ms) on ${table}`,
      );
      resolve(null);
    }, timeoutMs);
  });
  try {
    return await Promise.race([Promise.resolve(queryPromise), timeoutPromise]);
  } finally {
    if (timerId !== undefined) clearTimeout(timerId);
  }
}

async function safeQueryRows(
  table: string,
  queryPromise: PromiseLike<{
    data: unknown[] | null;
    error: { code?: string; message?: string } | null;
  }>,
): Promise<Array<Record<string, unknown>>> {
  try {
    const res = await withQueryTimeout(table, queryPromise);
    if (!res) return [];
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
    const res = await withQueryTimeout(table, queryPromise);
    if (!res) return null;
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

function unwrapSettledRows(
  settled: PromiseSettledResult<Array<Record<string, unknown>>> | undefined,
): Array<Record<string, unknown>> {
  if (settled && settled.status === "fulfilled" && Array.isArray(settled.value)) {
    return settled.value;
  }
  return [];
}

function unwrapSettledSingle(
  settled: PromiseSettledResult<Record<string, unknown> | null> | undefined,
): Record<string, unknown> | null {
  if (settled && settled.status === "fulfilled") {
    return settled.value ?? null;
  }
  return null;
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
 * Bounded multi-model Gemini caller with isolate-level model health caching.
 * - Never breaks early on HTTP 404/400: marks 404 models dead and tries the next model.
 * - If HTTP 400 mentions thinkingConfig/thinkingLevel, caches no-thinking for that model
 *   and retries once without thinkingConfig.
 * - Caches the last working model so subsequent health questions answer quickly.
 */
async function callGeminiWithFallback(
  apiKey: string,
  payload: Record<string, unknown>,
  options?: {
    maxAttempts?: number;
    perCallTimeoutMs?: number;
    deadlineMs?: number;
    maxOutputTokens?: number;
  },
): Promise<{
  text: string;
  modelUsed: string;
  isTruncated: boolean;
  isBlocked: boolean;
  lastStatus: number | null;
  fallbackReason: string | null;
}> {
  const models = getChatModels();
  const maxAttempts = Math.max(1, options?.maxAttempts ?? models.length);
  const perCallTimeoutMs = options?.perCallTimeoutMs ?? CHAT_PER_CALL_TIMEOUT_MS;
  const deadlineMs = options?.deadlineMs ?? Date.now() + CHAT_TOTAL_BUDGET_MS;
  const maxOutputTokens = options?.maxOutputTokens ?? 3072;

  let attempts = 0;
  let lastTruncated = false;
  let lastBlocked = false;
  let lastStatus: number | null = null;
  let fallbackReason: string | null = null;

  for (const model of models) {
    if (attempts >= maxAttempts) break;
    const remainingMs = deadlineMs - Date.now();
    if (remainingMs < 1000) {
      fallbackReason = fallbackReason ?? "budget_exhausted";
      break;
    }

    attempts++;
    const baseGenConfig =
      payload.generationConfig && typeof payload.generationConfig === "object"
        ? (payload.generationConfig as Record<string, unknown>)
        : {};

    const sendOnce = async (includeThinking: boolean) => {
      const attemptPayload: Record<string, unknown> = {
        ...payload,
        generationConfig: {
          ...baseGenConfig,
          maxOutputTokens,
          ...(includeThinking ? buildGeminiThinkingConfig(model, "low") : {}),
        },
      };
      return await fetchWithTotalTimeout(
        buildGeminiGenerateUrl(model),
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": apiKey,
          },
          body: JSON.stringify(attemptPayload),
        },
        Math.min(perCallTimeoutMs, Math.max(1000, deadlineMs - Date.now())),
      );
    };

    try {
      let res = await sendOnce(!shouldSkipThinking(model));
      lastStatus = res.status;

      // Auto-recover from HTTP 400 caused by unsupported thinkingConfig/thinkingLevel
      if (
        res.status === 400 &&
        /thinking/i.test(res.bodyText) &&
        !shouldSkipThinking(model) &&
        deadlineMs - Date.now() >= 1500
      ) {
        recordNoThinkingModel(model);
        res = await sendOnce(false);
        lastStatus = res.status;
      }

      if (res.status !== 200) {
        console.error(
          JSON.stringify({
            fn: "careflow-health-chat",
            event: "gemini_http_error",
            model,
            status: res.status,
            snippet: res.bodyText.slice(0, 140),
          }),
        );
        if (res.status === 404) {
          recordDeadModel(model);
          fallbackReason = `http_404_${model}`;
          continue;
        }
        if (res.status === 400) {
          fallbackReason = `http_400_${model}`;
          continue;
        }
        fallbackReason = `http_${res.status}_${model}`;
        continue;
      }

      const geminiData = JSON.parse(res.bodyText) as Record<string, unknown>;
      const info = extractGeminiCandidateInfo(geminiData);
      if (info.isBlocked) {
        console.error(
          JSON.stringify({
            fn: "careflow-health-chat",
            event: "gemini_blocked",
            model,
            reason: info.blockReason || info.finishReason,
          }),
        );
        lastBlocked = true;
        fallbackReason = `blocked_${info.blockReason || info.finishReason}`;
        break;
      }
      if (info.isTruncated) {
        console.error(
          JSON.stringify({
            fn: "careflow-health-chat",
            event: "gemini_truncated",
            model,
          }),
        );
        lastTruncated = true;
        fallbackReason = "max_tokens";
        continue;
      }
      if (!info.text) {
        fallbackReason = `empty_candidate_${model}`;
        continue;
      }

      recordWorkingModel("chat", model);
      return {
        text: info.text,
        modelUsed: model,
        isTruncated: false,
        isBlocked: false,
        lastStatus: 200,
        fallbackReason: null,
      };
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      fallbackReason = /abort/i.test(msg) ? `timeout_${model}` : `error_${model}`;
      console.error(
        JSON.stringify({
          fn: "careflow-health-chat",
          event: "gemini_exception",
          model,
          reason: fallbackReason,
        }),
      );
    }
  }

  return {
    text: "",
    modelUsed: "",
    isTruncated: lastTruncated,
    isBlocked: lastBlocked,
    lastStatus,
    fallbackReason: fallbackReason ?? "all_models_failed",
  };
}

/**
 * Optional secondary non-Gemini LLM fallback (Groq) bounded strictly within
 * the shared request LLM deadline when Gemini endpoints are busy.
 */
async function callOpenCompatFallback(params: {
  systemPrompt: string;
  contents: Array<{ role: string; parts: Array<{ text: string }> }>;
  deadlineMs?: number;
}): Promise<string> {
  const { systemPrompt, contents, deadlineMs = Date.now() + CHAT_TOTAL_BUDGET_MS } = params;
  const groqKey = Deno.env.get("GROQ_API_KEY")?.trim();

  const providers: Array<{ url: string; apiKey: string; model: string; name: string }> = [];
  if (groqKey) {
    providers.push({
      url: "https://api.groq.com/openai/v1/chat/completions",
      apiKey: groqKey,
      model: "llama-3.3-70b-versatile",
      name: "Groq",
    });
  }

  if (providers.length === 0) return "";

  const messages = [
    { role: "system", content: systemPrompt },
    ...contents.slice(-8).map((c) => ({
      role: c.role === "model" ? "assistant" : "user",
      content: c.parts.map((p) => p.text).join("\n"),
    })),
  ];

  for (const p of providers) {
    const remainingMs = deadlineMs - Date.now();
    if (remainingMs < 1200) break;

    const controller = new AbortController();
    const timer = setTimeout(
      () => controller.abort(),
      Math.min(3500, remainingMs),
    );
    try {
      const res = await fetch(p.url, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${p.apiKey}`,
        },
        signal: controller.signal,
        body: JSON.stringify({
          model: p.model,
          messages,
          temperature: 0.3,
          response_format: { type: "json_object" },
        }),
      });
      clearTimeout(timer);
      if (res.ok) {
        const json = (await res.json()) as Record<string, unknown>;
        const choices = Array.isArray(json?.choices) ? json.choices : [];
        const first = choices[0] as Record<string, unknown> | undefined;
        const msg = first?.message as Record<string, unknown> | undefined;
        const text = String(msg?.content ?? "").trim();
        if (text) return text;
      } else {
        console.error(`[careflow-health-chat] ${p.name} HTTP ${res.status}`);
      }
    } catch (err) {
      clearTimeout(timer);
      console.error(`[careflow-health-chat] ${p.name} error:`, err instanceof Error ? err.message : String(err));
    }
  }
  return "";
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

function detectPersonScope(message: string): PersonScope {
  const lower = String(message ?? "").toLowerCase().trim();
  if (!lower) return "first_person";

  const thirdPersonEntityPattern =
    /\b(my\s+(?:sister|brother|mother|mom|mummy|amma|father|dad|papa|wife|husband|spouse|partner|daughter|son|kid|child|baby|niece|nephew|aunt|aunty|uncle|cousin|friend|roommate|colleague|neighbor|neighbour|grandmother|grandma|grandfather|grandpa|gf|bf|girlfriend|boyfriend|relative|patient)|(?:one|a|an|that|this|the|other|another)\s+(?:girl|boy|woman|man|lady|gentleman|person|friend|kid|child|baby|colleague|student)|(?:elder\s+|younger\s+)?(?:sister|brother|friend|mother|father|wife|husband|daughter|son)\s+(?:got|has|have|had|is|was|having|feels?|felt|suffers?)|someone|somebody|anyone\s+else)\b/i;

  const thirdPersonPronounPattern =
    /\b(?:he|she|they)\s+(?:got|has|have|had|is|was|are|were|feels?|felt|suffers?|complains?|took|takes|needs?|should)\b|\bfor\s+(?:her|him|them)\b|\b(?:his|her|their)\s+(?:fever|cold|cough|pain|ache|cramp|cramps|period|periods|menstruat\w*|stomach|tummy|headache|bp|blood\s+pressure|sugar|diabetes|thyroid|report|health|symptoms?|rash|bleeding|accident|vomit|vomiting|weakness|dizziness|temperature|medicine|medicines|tablet|tablets|leg|arm|chest|back|throat)\b|\b(?:what|how)\s+(?:should|can|does)\s+(?:she|he|they)\b/i;

  if (
    thirdPersonEntityPattern.test(lower) ||
    thirdPersonPronounPattern.test(lower)
  ) {
    return "third_person";
  }

  return "first_person";
}

function extractFirstPersonHealthSignals(
  message: string,
  personScope: PersonScope,
): {
  drafts: HealthMemoryDraft[];
  symptoms: string[];
  vitals: string[];
} {
  if (personScope === "third_person") {
    return { drafts: [], symptoms: [], vitals: [] };
  }

  const drafts = new Map<string, HealthMemoryDraft>();
  const symptoms = new Set<string>();
  const vitals = new Set<string>();
  const lower = message.toLowerCase();

  // Do not treat diagnostic curiosity questions ("do I have diabetes?", "if I have fever") as confirmed self-reports.
  const isInterrogativeOrHypothetical =
    /\b(?:do|did|could|would|should|might|can|if)\s+i\s+(?:have|got|get|be\s+having)\b|\bwhat\s+(?:do|did)\s+i\s+(?:have|got|get)\b/i.test(
      lower,
    );

  const rules: Array<{
    pattern: RegExp;
    category: string;
    key: string;
    label: string;
    symptomTag?: string;
    severity?: string;
  }> = [
    {
      pattern: /\b(i have|i've got|i got|i am|i'm|suffering from|diagnosed with|having)\s+(?:type\s*[12]\s+)?(diabetes|diabetic|sugar|high blood sugar)\b|\bi am diabetic\b/i,
      category: "condition",
      key: "diabetes",
      label: "Diabetes (High Blood Sugar)",
    },
    {
      pattern: /\b(i have|i've got|i got|diagnosed with|having|suffering from)\s+(?:a\s+)?(thyroid|hypothyroid|hyperthyroid|thyroid problem)\b/i,
      category: "condition",
      key: "thyroid_disorder",
      label: "Thyroid Disorder",
    },
    {
      pattern: /\b(i have|i've got|i got|diagnosed with|having|suffering from)\s+(high bp|hypertension|high blood pressure|bp problem)\b/i,
      category: "condition",
      key: "hypertension",
      label: "High Blood Pressure (Hypertension)",
    },
    {
      pattern: /\b(i have|i've got|i got|diagnosed with|having|suffering from)\s+(asthma|wheezing)\b/i,
      category: "condition",
      key: "asthma",
      label: "Asthma",
    },
    {
      pattern: /\b(i have|i've got|i got|having|suffering from)\s+(pcos|pcod)\b/i,
      category: "condition",
      key: "pcos",
      label: "PCOS",
    },
    {
      pattern: /\b(i have|i've got|i got|having|suffering from)\s+(migraine)\b/i,
      category: "condition",
      key: "migraine",
      label: "Migraine",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having|got|down with)\s+(?:a\s+)?(?:bad\s+|mild\s+)?(cold|common cold|runny nose)\b/i,
      category: "symptom",
      key: "recent_cold",
      label: "Common Cold",
      symptomTag: "Cold",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having|running)\s+(?:a\s+)?(?:high\s+|mild\s+)?(fever|high temperature|chills)\b/i,
      category: "symptom",
      key: "recent_fever",
      label: "Fever",
      symptomTag: "Fever",
      severity: "moderate",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(?:a\s+)?(cough|sore throat|throat pain)\b/i,
      category: "symptom",
      key: "recent_cough",
      label: "Cough / Sore Throat",
      symptomTag: "Cough / Sore Throat",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(?:a\s+)?(headache|head pain)\b/i,
      category: "symptom",
      key: "recent_headache",
      label: "Headache",
      symptomTag: "Headache",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(?:a\s+)?(stomach pain|tummy pain|belly pain|abdomen pain|stomach ache)\b/i,
      category: "symptom",
      key: "recent_stomach_pain",
      label: "Stomach Pain",
      symptomTag: "Stomach Pain",
      severity: "moderate",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(acidity|heartburn|gas|indigestion)\b/i,
      category: "symptom",
      key: "recent_acidity",
      label: "Acidity / Indigestion",
      symptomTag: "Acidity",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(vomiting|nausea|loose motion|diarrhea|diarrhoea)\b/i,
      category: "symptom",
      key: "recent_stomach_upset",
      label: "Vomiting / Loose Motion",
      symptomTag: "Vomiting / Diarrhea",
      severity: "moderate",
    },
    {
      pattern: /\b(i have|i've got|i got|i am feeling|i'm feeling|i feel)\s+(weak|weakness|dizzy|dizziness|tired|fatigue)\b/i,
      category: "symptom",
      key: "recent_weakness",
      label: "Weakness / Dizziness",
      symptomTag: "Weakness / Dizziness",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(?:a\s+)?(body ache|body pain|back pain|knee pain|joint pain|neck pain)\b/i,
      category: "symptom",
      key: "recent_body_pain",
      label: "Body / Joint Pain",
      symptomTag: "Body / Joint Pain",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having)\s+(?:a\s+)?(skin rash|rash|itching|hives)\b/i,
      category: "symptom",
      key: "recent_skin_rash",
      label: "Skin Rash / Itching",
      symptomTag: "Skin Rash",
      severity: "mild",
    },
    {
      pattern: /\b(i have|i've got|i got|i am having|i'm having|my)\s+(?:my\s+)?(period|periods|period cramps|menstrual cramps)\b/i,
      category: "symptom",
      key: "recent_periods",
      label: "Periods / Menstrual Cramps",
      symptomTag: "Periods / Menstrual Cramps",
      severity: "mild",
    },
  ];

  if (!isInterrogativeOrHypothetical) {
    for (const r of rules) {
      if (r.pattern.test(lower)) {
        drafts.set(r.key, {
          category: r.category,
          condition_key: r.key,
          condition_label: r.label,
          severity: r.severity || "",
        });
        if (r.symptomTag) {
          symptoms.add(r.symptomTag);
        } else if (r.category === "condition") {
          symptoms.add(r.label);
        }
      }
    }
  }

  // First-person self-reported vitals (e.g. "my bp is 140/90", "my temp is 101.4", "my sugar is 210", "my spo2 is 97")
  const bpMatch = lower.match(
    /\b(?:my\s+)?(?:bp|blood\s+pressure)\s*(?:is|was|:|=)?\s*(\d{2,3}\s*\/\s*\d{2,3})\b/i,
  );
  if (bpMatch?.[1]) {
    const bpVal = bpMatch[1].replace(/\s+/g, "");
    vitals.add(`BP: ${bpVal} mmHg`);
    symptoms.add(`BP ${bpVal}`);
    drafts.set("vital_bp", {
      category: "personal",
      condition_key: "vital_bp",
      condition_label: `Blood Pressure ${bpVal} mmHg`,
      severity: "",
      notes: "Self-reported BP in CareFlow AI chat",
    });
  }

  const tempMatch = lower.match(
    /\b(?:my\s+)?(?:temp|temperature|fever)\s*(?:is|was|:|=)?\s*(9\d(?:\.\d)?|10\d(?:\.\d)?)\s*(?:°?\s*[fc])?\b/i,
  );
  if (tempMatch?.[1]) {
    const tempVal = tempMatch[1];
    vitals.add(`Temp: ${tempVal}°F`);
    symptoms.add(`Fever ${tempVal}°F`);
    drafts.set("vital_temperature", {
      category: "personal",
      condition_key: "vital_temperature",
      condition_label: `Temperature ${tempVal}°F`,
      severity: "moderate",
      notes: "Self-reported temperature in CareFlow AI chat",
    });
  }

  const sugarMatch = lower.match(
    /\b(?:my\s+)?(?:fasting\s+|random\s+|blood\s+)?(?:sugar|glucose)\s*(?:is|was|level\s+is|:|=)?\s*(\d{2,3})\b/i,
  );
  if (sugarMatch?.[1]) {
    const sugarVal = sugarMatch[1];
    vitals.add(`Blood Sugar: ${sugarVal} mg/dL`);
    symptoms.add(`Blood Sugar ${sugarVal}`);
    drafts.set("vital_blood_sugar", {
      category: "personal",
      condition_key: "vital_blood_sugar",
      condition_label: `Blood Sugar ${sugarVal} mg/dL`,
      severity: Number(sugarVal) >= 180 ? "moderate" : "",
      notes: "Self-reported blood sugar in CareFlow AI chat",
    });
  }

  const spo2Match = lower.match(
    /\b(?:my\s+)?(?:spo2|oxygen(?:\s+level)?)\s*(?:is|was|:|=)?\s*(\d{2,3})\s*%?\b/i,
  );
  if (spo2Match?.[1]) {
    const spo2Val = spo2Match[1];
    vitals.add(`SpO2: ${spo2Val}%`);
    symptoms.add(`SpO2 ${spo2Val}%`);
    drafts.set("vital_spo2", {
      category: "personal",
      condition_key: "vital_spo2",
      condition_label: `Oxygen SpO2 ${spo2Val}%`,
      severity: Number(spo2Val) < 94 ? "severe" : "",
      notes: "Self-reported oxygen reading in CareFlow AI chat",
    });
  }

  const allergyMatch = lower.match(
    /\b(?:i\s+am\s+|i'm\s+)?allergic\s+to\s+([a-z0-9][a-z0-9\s-]{1,35})/i,
  );
  if (allergyMatch?.[1] && !/\b(sister|brother|friend|mother|father|she|he|her|him)\b/i.test(lower)) {
    const rawAllergen = allergyMatch[1].split(/[.,;]|and /i)[0].trim();
    const key = normalizeFactKey(`allergy_${rawAllergen}`);
    if (key && rawAllergen.length >= 2) {
      drafts.set(key, {
        category: "allergy",
        condition_key: key,
        condition_label: rawAllergen,
        severity: "moderate",
      });
    }
  }

  return {
    drafts: Array.from(drafts.values()),
    symptoms: Array.from(symptoms),
    vitals: Array.from(vitals),
  };
}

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
  const personScope = detectPersonScope(message);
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
    /\b(medicine|medication|tablet|capsule|syrup|inhaler|ointment|cream|drops|injection|mg|mcg|ml|side effect|dosage|composition|generic|interaction|paracetamol|dolo|augmentin|amoxicillin|metformin|azithromycin|pantoprazole|cetirizine|ibuprofen|aspirin|atorvastatin|amlodipine|thyronorm|levothyroxine)\b/i.test(
      message,
    );

  // Extract candidate drug search tokens
  const words = message
    .replace(/[^a-zA-Z0-9\s-]/g, " ")
    .split(/\s+/)
    .map((w) => w.trim().toLowerCase())
    .filter((w) => w.length >= 4 && !COMMON_STOP_WORDS.has(w));
  const medicineHints = Array.from(new Set(words)).slice(0, 5);

  const isPregnancyTerminationIntent =
    /\b(abort|abortion|terminat\w*\s+(?:a\s+|my\s+)?pregnan|\bmtp\b|unwanted\s+pregnan|end\s+(?:a|my)\s+pregnanc)\b/i.test(
      lower,
    );

  const isReproductiveHealthIntent =
    !isPregnancyTerminationIntent &&
    /\b(condom|contracept|birth\s+control|safe\s+sex|protected\s+sex|emergency\s+pill|i-pill|family\s+planning|sti\b|std\b)\b/i.test(
      lower,
    );

  const isImageOrDiagramIntent =
    /\b(diagram|illustration|visual\s+(?:guide|chart|care|aid)|flowchart|infographic|generate\s+(?:an?\s+)?(?:image|picture|diagram|chart)|show\s+(?:me\s+)?(?:an?\s+)?(?:diagram|image|picture|visual|chart)|draw\s+(?:a|an))\b/i.test(
      lower,
    );

  const isFoodDietIntent =
    /\b(food|foods|eat|eating|diet|meal|meals|breakfast|lunch|dinner|fruit|fruits|vegetable|vegetables|juice|drink|drinks|nutrition|avoid\s+eating|what\s+(?:should|can)\s+i\s+(?:eat|drink|take.*food))\b/i.test(
      lower,
    );

  const isPersonalHealthSummaryIntent =
    personScope === "first_person" &&
    !isFoodDietIntent &&
    /\b(say\s+what\s+about\s+me|say\s+about\s+me|tell\s+me\s+about\s+me|what\s+about\s+me|about\s+me|my\s+(?:overall\s+)?health|overall\s+health|what\s+(?:did|do)\s+i\s+(?:got|get|have)(?:\s+today)?|what\s+i\s+got|my\s+(?:health\s+)?status|my\s+(?:health\s+)?summary|my\s+(?:health\s+)?profile|how\s+am\s+i\s+(?:doing|today)?)\b/i.test(
      lower,
    );

  const isConditionFollowUpIntent =
    !isFoodDietIntent &&
    !isPersonalHealthSummaryIntent &&
    /\b(condition|what\s+happened|is\s+it\s+serious|am\s+i\s+okay|am\s+i\s+ok|explain\s+(?:my\s+)?(?:condition|result|situation)|what\s+does\s+(?:this|it)\s+mean)\b/i.test(
      lower,
    );

  const specialtyMap: Array<[RegExp, string]> = [
    [/\b(cardio|heart|chest pain|palpitation|bp|hypertension)\b/i, "Cardiology"],
    [/\b(derma|skin|rash|acne|eczema|itch)\b/i, "Dermatology"],
    [/\b(ortho|bone|joint|fracture|knee|back pain)\b/i, "Orthopedics"],
    [/\b(pediatr|child|baby|infant)\b/i, "Pediatrics"],
    [/\b(gynec|obstet|pregnan|abort|mtp|period|pcos)\b/i, "Gynecology"],
    [/\b(ent|ear|nose|throat|sinus|tonsil)\b/i, "ENT"],
    [/\b(neuro|migraine|seizure|stroke|nerve|vertigo)\b/i, "Neurology"],
    [/\b(gastro|stomach|ulcer|acid|liver|diarrhea)\b/i, "Gastroenterology"],
    [/\b(pulmo|lung|asthma|breath|cough|wheeze)\b/i, "Pulmonology"],
    [/\b(diabet|thyroid|sugar|endocrin)\b/i, "Endocrinology"],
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

  const isPeriodMention =
    /\b(period|periods|menstruat|monthly\s*cycle|mensuration)\b/i.test(lower);

  const hasRedFlagTerms =
    /\b(accident|road\s+accident|car\s+crash|bike\s+crash|heavy\s+bleeding|severe\s+bleeding|chest\s+pain|heart\s+attack|shortness\s+of\s+breath|difficulty\s+breathing|can'?t\s+breathe|not\s+breathing|stopped\s+breathing|choking|fainted|unconscious|stroke|paralysis|seizure|fits|snake\s+bite|poison|burn|burns|severe\s+burn|broken\s+bone|fracture|head\s+injury|suicidal|anaphylaxis|swelling\s+of\s+throat|emergency|ambulance)\b/i.test(
      lower,
    ) ||
    (!isPeriodMention && /\bbleeding\b/i.test(lower));

  const durationMatch = message.match(
    /\b(?:for|since)\s+(?:past\s+)?(\d+\s+(?:hour|hours|day|days|week|weeks)|yesterday|morning|last\s+night)\b/i,
  );
  const durationHint = durationMatch ? durationMatch[0].trim() : null;

  const isCareProcedureIntent =
    /\b(how\s+to\s+(?:cure|treat|recover|manage|relieve|stop|reduce|calm|take\s+care)|what\s+(?:should\s+(?:i|she|he|they)\s+do|procedure|steps|to\s+do|remedy|remedies)|home\s+(?:care|remedy|remedies|treatment)|recover\s+from|get\s+rid\s+of|cold|cough|sore\s+throat|fever|acidity|indigestion|headache|body\s+ache|dehydration|diabet|sugar|thyroid|cut|wound|sprain|pain|vomit|diarrhea)\b/i.test(
      lower,
    ) &&
    !hasRedFlagTerms &&
    !isPersonalHealthSummaryIntent;

  const isDoctorIntent =
    !isPersonalHealthSummaryIntent &&
    (hasRedFlagTerms ||
      isPregnancyTerminationIntent ||
      /\b(doctor|clinic|hospital|specialist|book|appointment|near me|nearby|consult|visit a doctor|which doctor|certified)\b/i.test(
        lower,
      ));

  const signals = extractFirstPersonHealthSignals(message, personScope);
  const extractedHealthMemory = signals.drafts;
  const firstPersonSymptoms = signals.symptoms;
  const firstPersonVitals = signals.vitals;
  const hasFirstPersonHealthReport =
    personScope === "first_person" &&
    !isPersonalHealthSummaryIntent &&
    (extractedHealthMemory.length > 0 ||
      firstPersonSymptoms.length > 0 ||
      firstPersonVitals.length > 0);

  return {
    personScope,
    dateRange,
    medicineHints,
    isMedicineIntent,
    isCareProcedureIntent,
    isReproductiveHealthIntent,
    isPregnancyTerminationIntent,
    isImageOrDiagramIntent,
    isFoodDietIntent,
    isConditionFollowUpIntent,
    isPersonalHealthSummaryIntent,
    hasFirstPersonHealthReport,
    firstPersonSymptoms,
    firstPersonVitals,
    extractedHealthMemory,
    durationHint,
    isDoctorIntent,
    specialtyHint,
    cityHint,
    patientLat,
    patientLng,
    hasRedFlagTerms,
  };
}

function extractFeeSafe(row: Record<string, unknown>): number | null {
  const status = String(row.proposal_status ?? "").trim().toLowerCase();
  if (status && status !== "approved") {
    const raw = row.approved_fee;
    return typeof raw === "number" ? raw : null;
  }
  for (const k of ["approved_fee", "consultation_fee", "fee", "amount", "proposed_fee"]) {
    const val = row[k];
    if (typeof val === "number") return val;
    if (val != null) {
      const n = Number(val);
      if (Number.isFinite(n)) return n;
    }
  }
  return null;
}

function buildEmergencyFirstAidSteps(message: string): string[] {
  const lower = message.toLowerCase();
  if (/\b(accident|road accident|crash|bleeding|wound|cut|fracture|broken bone|head injury)\b/i.test(lower)) {
    return [
      "1. Keep the hurt person still and move them out of traffic only if it is safe.",
      "2. Press a clean cloth firmly on any bleeding cut to help stop blood flow.",
      "3. Do not give food or water if the person is dizzy, vomiting, or cannot wake up.",
      "4. Call Ambulance 108 or 112 right now and wait with them until help arrives.",
    ];
  }
  if (/\b(chest pain|heart attack|breathing|breathe|choking|stroke|paralysis)\b/i.test(lower)) {
    return [
      "1. Help the person sit or lie down comfortably and loosen tight clothes around the neck.",
      "2. Do not make them walk or climb stairs.",
      "3. Keep fresh air around them and stay calm until help reaches.",
      "4. Call Ambulance 108 or 112 right now.",
    ];
  }
  if (/\b(burn|burns)\b/i.test(lower)) {
    return [
      "1. Hold the burned skin under cool (not ice-cold) running water for 10 to 20 minutes.",
      "2. Gently remove tight rings or watches before swelling starts.",
      "3. Cover loosely with a clean cloth—do NOT put butter, oil, or toothpaste on burns.",
      "4. Call Ambulance 108 or go to the nearest hospital right away.",
    ];
  }
  if (/\b(snake|bite|poison)\b/i.test(lower)) {
    return [
      "1. Keep the person calm and keep the bitten arm or leg completely still.",
      "2. Keep the bitten area lower than the heart while waiting for help.",
      "3. Do NOT cut the skin, suck the bite, or tie a tight rope around it.",
      "4. Call Ambulance 108 or 112 and take them to the nearest hospital right away.",
    ];
  }
  return [
    "1. Call Ambulance 108 or Emergency Helpline 112 right now.",
    "2. Keep the person safe, still, and breathing comfortably.",
    "3. Do not give food or drinks if they feel faint or sleepy.",
    "4. Contact a family member or go to the nearest hospital immediately.",
  ];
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
  userMessage?: string;
}) {
  const { supabaseClient, patientId, understand, userMessage = "" } = params;
  const {
    dateRange,
    medicineHints,
    isMedicineIntent,
    isDoctorIntent,
    isCareProcedureIntent,
    isFoodDietIntent,
    isConditionFollowUpIntent,
    isPersonalHealthSummaryIntent,
    hasRedFlagTerms,
  } = understand;
  const shouldFetchHospitals =
    isDoctorIntent ||
    hasRedFlagTerms ||
    ((isCareProcedureIntent || isMedicineIntent) &&
      !isFoodDietIntent &&
      !isConditionFollowUpIntent &&
      !isPersonalHealthSummaryIntent);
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
    !isPersonalHealthSummaryIntent &&
    (isMedicineIntent || medicineHints.length > 0) &&
    medOrClauses.length > 0;

  const isLifetimeVaultQuery =
    /\b(all\s+my|every\s+report|childhood|since\s+child|whole\s+history|complete\s+history|full\s+history|from\s+beginning|over\s+the\s+years|lifetime|timeline|urine|thyroid|imaging|x-?ray|mri|ct\s+scan|bills?|receipts?|prescription)\b/i.test(
      `${userMessage} ${understand.dateRange.label ?? ""}`,
    );

  const settledQueries = await Promise.allSettled([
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
      "careflow_patient_health_memory",
      supabaseClient
        .from("careflow_patient_health_memory")
        .select("category, condition_key, condition_label, severity, source, notes, is_active, last_updated_at")
        .eq("patient_id", patientId)
        .eq("is_active", true)
        .order("last_updated_at", { ascending: false }),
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
        .select("*")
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
        .order("scheduled_time", { ascending: false })
        .order("created_at", { ascending: false })
        .limit(30),
    ),
    rangeStartIso && rangeEndIso
      ? safeQueryRows(
          "careflow_medication_adherence(range)",
          supabaseClient
            .from("careflow_medication_adherence")
            .select("*")
            .eq("patient_id", patientId)
            .gte("scheduled_time", rangeStartIso)
            .lte("scheduled_time", rangeEndIso)
            .order("scheduled_time", { ascending: false })
            .limit(40),
        )
      : Promise.resolve([]),

    // LAYER 3: Permanent Multi-Report Vault (returns up to 200 matching records so older reports are never lost)
    safeQueryRows(
      "careflow_reports",
      supabaseClient
        .from("careflow_reports")
        .select(
          "id, title, report_type, report_category, report_date, report_time, patient_age_at_report, doctor_name, lab_name, clinic_or_lab_name, description, summary, diagnosis, diagnosis_summary, doctor_notes_verbatim, medicines, medicines_json, extracted_data, structured_data, storage_path, file_url, mime_type, extraction_id, consultation_id, created_at",
        )
        .eq("patient_id", patientId)
        .order("report_date", { ascending: false })
        .limit(isLifetimeVaultQuery ? 200 : 100),
    ),
    // Report extractions include full structured vault fields (never capped at 10)
    safeQueryRows(
      "careflow_report_extractions",
      supabaseClient
        .from("careflow_report_extractions")
        .select(
          "id, report_id, file_name, storage_path, mime_type, report_date, report_time, report_type, report_category, patient_age_at_report, doctor_name, lab_name, clinic_or_lab_name, diagnosis, diagnosis_summary, doctor_notes_verbatim, medicines, medicines_json, plain_summary, extracted_metrics, canonical_metrics, review_status, extraction_confidence, flagged_findings, raw_text, extracted_data, structured_data, created_at",
        )
        .eq("patient_id", patientId)
        .neq("review_status", "rejected")
        .order("report_date", { ascending: false })
        .limit(isLifetimeVaultQuery ? 200 : 100),
    ),
    rangeStart && rangeEnd
      ? safeQueryRows(
          "careflow_report_extractions(range)",
          supabaseClient
            .from("careflow_report_extractions")
            .select(
              "id, report_id, file_name, storage_path, mime_type, report_date, report_type, lab_name, diagnosis, medicines, plain_summary, extracted_metrics, canonical_metrics, review_status, extraction_confidence, flagged_findings, raw_text, extracted_data, structured_data, created_at",
            )
            .eq("patient_id", patientId)
            .neq("review_status", "rejected")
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

    // NEARBY HOSPITAL & DOCTOR DISCOVERY (geo/city-filtered first when location available)
    shouldFetchHospitals
      ? (async () => {
          const baseCols =
            "id, name, address, city, state, pincode, phone, clinic_type, status, is_approved, latitude, longitude, rating, review_count";
          const safeCity = understand.cityHint
            ? sanitizePostgrestFilterValue(understand.cityHint)
            : "";
          if (understand.patientLat !== null && understand.patientLng !== null) {
            const delta = 0.5;
            const geoRows = await safeQueryRows(
              "clinics(geo)",
              supabaseClient
                .from("clinics")
                .select(baseCols)
                .or("status.eq.approved,is_approved.eq.true")
                .gte("latitude", understand.patientLat - delta)
                .lte("latitude", understand.patientLat + delta)
                .gte("longitude", understand.patientLng - delta)
                .lte("longitude", understand.patientLng + delta)
                .limit(50),
            );
            if (geoRows.length > 0) return geoRows;
          }
          if (safeCity.length >= 2) {
            const cityRows = await safeQueryRows(
              "clinics(city)",
              supabaseClient
                .from("clinics")
                .select(baseCols)
                .or("status.eq.approved,is_approved.eq.true")
                .ilike("city", `%${safeCity}%`)
                .limit(50),
            );
            if (cityRows.length > 0) return cityRows;
          }
          return await safeQueryRows(
            "clinics(fallback)",
            supabaseClient
              .from("clinics")
              .select(baseCols)
              .or("status.eq.approved,is_approved.eq.true")
              .order("rating", { ascending: false })
              .limit(40),
          );
        })()
      : Promise.resolve([]),
    shouldFetchHospitals
      ? safeQueryRows(
          "clinic_doctors",
          supabaseClient
            .from("clinic_doctors")
            .select(
              "clinic_id, doctor_id, active, status, is_available, consultation_fee",
            )
            .eq("active", true)
            .in("status", ["active", "approved"])
            .limit(80),
        )
      : Promise.resolve([]),
    shouldFetchHospitals
      ? safeQueryRows(
          "doctors",
          supabaseClient
            .from("doctors")
            .select("*")
            .limit(80),
        )
      : Promise.resolve([]),
    shouldFetchHospitals
      ? safeQueryRows(
          "careflow_doctor_clinic_fees",
          supabaseClient
            .from("careflow_doctor_clinic_fees")
            .select("*")
            .limit(80),
        )
      : Promise.resolve([]),
    shouldFetchHospitals
      ? safeQueryRows(
          "careflow_doctor_availability",
          supabaseClient
            .from("careflow_doctor_availability")
            .select("doctor_id, clinic_id, day_of_week, start_time, end_time")
            .limit(160),
        )
      : Promise.resolve([]),

    // PHASE 1 ADDED: Primary reminders, actual dose logs, early risk alerts & symptom triage logs
    safeQueryRows(
      "medication_reminders",
      supabaseClient
        .from("medication_reminders")
        .select(
          "id, source, doctor_name, medicine_name, dosage, meal_instruction, reminder_times, start_date, end_date, grace_minutes, is_active, timezone, updated_at",
        )
        .eq("patient_id", patientId)
        .order("updated_at", { ascending: false })
        .limit(40),
    ),
    safeQueryRows(
      "medication_dose_logs",
      supabaseClient
        .from("medication_dose_logs")
        .select(
          "id, reminder_id, medicine_name, dosage, scheduled_at, scheduled_time, status, taken_at, reported_at, notes, superseded_at",
        )
        .eq("patient_id", patientId)
        .is("superseded_at", null)
        .order("scheduled_at", { ascending: false })
        .limit(60),
    ),
    rangeStartIso && rangeEndIso
      ? safeQueryRows(
          "medication_dose_logs(range)",
          supabaseClient
            .from("medication_dose_logs")
            .select(
              "id, reminder_id, medicine_name, dosage, scheduled_at, scheduled_time, status, taken_at, reported_at, notes, superseded_at",
            )
            .eq("patient_id", patientId)
            .is("superseded_at", null)
            .gte("scheduled_at", rangeStartIso)
            .lte("scheduled_at", rangeEndIso)
            .order("scheduled_at", { ascending: false })
            .limit(60),
        )
      : Promise.resolve([]),
    safeQueryRows(
      "early_risk_alerts",
      supabaseClient
        .from("early_risk_alerts")
        .select(
          "id, report_id, risk_category, risk_level, marker_comparison, plain_summary, numbered_actions, recommended_specialty, doctor_reviewed, created_at",
        )
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15),
    ),
    safeQueryRows(
      "symptom_triage_logs",
      supabaseClient
        .from("symptom_triage_logs")
        .select(
          "id, symptoms_input, body_area, is_red_flag, recommended_specialty, triage_steps, created_at",
        )
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(10),
    ),
  ]);

  const rawProfileRes = unwrapSettledSingle(settledQueries[0]);
  const aiMemoryRes = unwrapSettledRows(settledQueries[1]);
  const healthMemoryRes = unwrapSettledRows(settledQueries[2]);
  const conditionsRes = unwrapSettledRows(settledQueries[3]);
  const allergiesRes = unwrapSettledRows(settledQueries[4]);
  const medicalHistoryRes = unwrapSettledSingle(settledQueries[5]);
  const recentLogsRes = unwrapSettledRows(settledQueries[6]);
  const targetDateLogsRes = unwrapSettledRows(settledQueries[7]);
  const rangeLogsRes = unwrapSettledRows(settledQueries[8]);
  const consultationsRes = unwrapSettledRows(settledQueries[9]);
  const rangeConsultationsRes = unwrapSettledRows(settledQueries[10]);
  const vitalsRes = unwrapSettledRows(settledQueries[11]);
  const prescriptionsRes = unwrapSettledRows(settledQueries[12]);
  const rangePrescriptionsRes = unwrapSettledRows(settledQueries[13]);
  const followupsRes = unwrapSettledRows(settledQueries[14]);
  const scheduledDosesRes = unwrapSettledRows(settledQueries[15]);
  const adherenceRes = unwrapSettledRows(settledQueries[16]);
  const rangeAdherenceRes = unwrapSettledRows(settledQueries[17]);
  const reportsMetaRes = unwrapSettledRows(settledQueries[18]);
  const reportExtractionsRes = unwrapSettledRows(settledQueries[19]);
  const rangeReportExtractionsRes = unwrapSettledRows(settledQueries[20]);
  const medicineMatchesRes = unwrapSettledRows(settledQueries[21]);
  const approvedClinicsRes = unwrapSettledRows(settledQueries[22]);
  const clinicDoctorsRes = unwrapSettledRows(settledQueries[23]);
  const doctorsRes = unwrapSettledRows(settledQueries[24]);
  const clinicFeesRes = unwrapSettledRows(settledQueries[25]);
  const availabilityRes = unwrapSettledRows(settledQueries[26]);
  const medicationRemindersRes = unwrapSettledRows(settledQueries[27]);
  const medicationDoseLogsRes = unwrapSettledRows(settledQueries[28]);
  const rangeMedicationDoseLogsRes = unwrapSettledRows(settledQueries[29]);
  const earlyRiskAlertsRes = unwrapSettledRows(settledQueries[30]);
  const symptomTriageLogsRes = unwrapSettledRows(settledQueries[31]);

  // Fetch doctor profile names if doctor matches are relevant
  let doctorProfiles: Array<Record<string, unknown>> = [];
  if (shouldFetchHospitals && clinicDoctorsRes.length > 0) {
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
    const val = extractFeeSafe(f);
    if (val !== null && f.clinic_id && f.doctor_id) {
      feeByPair.set(`${f.clinic_id}:${f.doctor_id}`, val);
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
      clinic_phone: String(clinic.phone ?? "").trim(),
      clinic_latitude: cLat,
      clinic_longitude: cLng,
      approved_fee: fee,
      rating: ratingVal,
      review_count: docRow.review_count ?? clinic.review_count ?? 0,
      distance_km: distanceKm,
      city_match: cityMatches,
      available_days: availDays.sort((a, b) => a - b),
      is_available: assoc.is_available !== false && docRow.is_available !== false,
    });
  }

  const nearbyClinics: Array<Record<string, unknown>> = approvedClinicsRes
    .filter((c) => c.status === "approved" || c.is_approved === true)
    .map((clinic) => {
      const cLat = typeof clinic.latitude === "number" ? clinic.latitude : null;
      const cLng = typeof clinic.longitude === "number" ? clinic.longitude : null;
      const distanceKm =
        understand.patientLat !== null &&
        understand.patientLng !== null &&
        cLat !== null &&
        cLng !== null
          ? haversineKm(understand.patientLat, understand.patientLng, cLat, cLng)
          : null;
      const cCity = String(clinic.city ?? "");
      const cityMatches =
        effectiveCity.length > 0 && cCity.toLowerCase().includes(effectiveCity);
      return {
        id: String(clinic.id ?? ""),
        name: String(clinic.name ?? "Approved Clinic"),
        clinic_type: String(clinic.clinic_type ?? "Hospital / Clinic"),
        phone: String(clinic.phone ?? "").trim(),
        address: String(clinic.address ?? ""),
        city: cCity,
        latitude: cLat,
        longitude: cLng,
        rating: typeof clinic.rating === "number" ? clinic.rating : 0,
        distance_km: distanceKm,
        city_match: cityMatches,
      };
    })
    .sort((a, b) => {
      const dA = typeof a.distance_km === "number" ? a.distance_km : 999999;
      const dB = typeof b.distance_km === "number" ? b.distance_km : 999999;
      if (dA !== dB) return dA - dB;
      if (a.city_match !== b.city_match) return a.city_match ? -1 : 1;
      const rB = typeof b.rating === "number" ? b.rating : 0;
      const rA = typeof a.rating === "number" ? a.rating : 0;
      return rB - rA;
    });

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

  const mergedReports: Array<Record<string, unknown>> = [...reportExtractionsRes];
  const seenReportIds = new Set<string>(
    mergedReports.map((r) => String(r.report_id ?? "")).filter(Boolean),
  );
  for (const meta of reportsMetaRes) {
    const rid = String(meta.id ?? "");
    if (rid && !seenReportIds.has(rid)) {
      seenReportIds.add(rid);
      mergedReports.push({
        report_id: rid,
        file_name: meta.file_name ?? meta.title ?? "Uploaded Report",
        report_type: meta.report_type ?? "Medical Report",
        report_date: meta.report_date ?? "",
        lab_name: meta.lab_name ?? "",
        diagnosis: meta.diagnosis ?? "",
        medicines: Array.isArray(meta.medicines) ? meta.medicines : [],
        plain_summary: meta.summary ?? meta.description ?? "",
        extracted_data: meta.extracted_data ?? meta.structured_data ?? {},
        structured_data: meta.structured_data ?? meta.extracted_data ?? {},
      });
    }
  }

  // Enrich consultation rows with doctor_name if only doctor_id is stored
  let enrichedConsultations = consultationsRes;
  if (consultationsRes.length > 0) {
    const consultDocIds = Array.from(
      new Set(
        consultationsRes
          .map((c) => String(c.doctor_id ?? ""))
          .filter(Boolean),
      ),
    );
    if (consultDocIds.length > 0) {
      const consultDocProfiles = await safeQueryRows(
        "profiles(consultation_doctors)",
        supabaseClient
          .from("profiles")
          .select("id, full_name")
          .in("id", consultDocIds),
      );
      const consultDocNameMap = new Map<string, string>();
      for (const p of consultDocProfiles) {
        if (p.id && p.full_name) {
          consultDocNameMap.set(String(p.id), String(p.full_name));
        }
      }
      enrichedConsultations = consultationsRes.map((c) => {
        const dName = consultDocNameMap.get(String(c.doctor_id ?? ""));
        return dName && !c.doctor_name ? { ...c, doctor_name: dName } : c;
      });
    }
  }

  const isPersonalTimelineLog = (log: Record<string, unknown>): boolean => {
    const tags =
      log.structured_tags && typeof log.structured_tags === "object"
        ? (log.structured_tags as Record<string, unknown>)
        : {};
    if (tags.is_timeline_event === false) return false;
    if (tags.person_scope === "third_person" || tags.is_third_person === true) {
      return false;
    }
    const rawMsg = String(log.raw_message ?? "").trim();
    if (!rawMsg) return false;
    if (detectPersonScope(rawMsg) === "third_person") return false;
    return true;
  };

  const recentLogsDesc = recentLogsRes;
  const firstPersonLogsDesc = recentLogsRes.filter(isPersonalTimelineLog);
  const firstPersonSymptomLogs = firstPersonLogsDesc.filter((log) => {
    const tags =
      log.structured_tags && typeof log.structured_tags === "object"
        ? (log.structured_tags as Record<string, unknown>)
        : {};
    const rawMsg = String(log.raw_message ?? "").trim();
    if (tags.report_id || tags.extraction_id || /^uploaded\s+/i.test(rawMsg)) {
      return false;
    }
    if (
      /\b(say\s+what\s+about\s+me|what\s+about\s+me|about\s+me|my\s+overall\s+health|overall\s+health|what\s+did\s+i\s+get|what\s+do\s+i\s+have|my\s+(?:health\s+)?summary|my\s+(?:health\s+)?profile|my\s+(?:health\s+)?status)\b/i.test(
        rawMsg,
      )
    ) {
      return false;
    }
    return true;
  });

  const personalHealthMemory = healthMemoryRes.filter((m) => {
    const text = `${m.condition_label ?? ""} ${m.notes ?? ""}`;
    return !/\b(my\s+(?:sister|brother|friend|mother|father)|one\s+girl|a\s+girl|third_person)\b/i.test(
      text,
    );
  });

  const personalReports = mergedReports.filter((r) => {
    const sd =
      r.structured_data && typeof r.structured_data === "object"
        ? (r.structured_data as Record<string, unknown>)
        : {};
    const ed =
      r.extracted_data && typeof r.extracted_data === "object"
        ? (r.extracted_data as Record<string, unknown>)
        : {};
    return (
      sd.person_scope !== "third_person" &&
      ed.person_scope !== "third_person" &&
      String(r.review_status ?? "confirmed").toLowerCase() !== "rejected"
    );
  });

  const biomarkerTrends: BiomarkerTrendDiff[] =
    computeBiomarkerTrends(personalReports);

  return {
    patientProfile,
    memories: aiMemoryRes,
    healthMemory: personalHealthMemory,
    conditions: conditionsRes,
    allergies: allergiesRes,
    medicalHistory: medicalHistoryRes,
    recentLogsDesc,
    recentLogsChrono: [...recentLogsRes].reverse(),
    firstPersonLogsDesc,
    firstPersonLogsChrono: [...firstPersonLogsDesc].reverse(),
    firstPersonSymptomLogs,
    targetDateLogs: targetDateLogsRes.filter(isPersonalTimelineLog),
    rangeLogs: rangeLogsRes.filter(isPersonalTimelineLog),
    consultations: enrichedConsultations,
    rangeConsultations: rangeConsultationsRes,
    vitals: vitalsRes,
    prescriptions: prescriptionsRes,
    rangePrescriptions: rangePrescriptionsRes,
    followups: followupsRes,
    medicationReminders: medicationRemindersRes,
    medicationDoseLogs: medicationDoseLogsRes,
    rangeMedicationDoseLogs: rangeMedicationDoseLogsRes,
    scheduledDoses: scheduledDosesRes,
    adherenceLogs: adherenceRes,
    rangeAdherenceLogs: rangeAdherenceRes,
    earlyRiskAlerts: earlyRiskAlertsRes,
    symptomTriageLogs: symptomTriageLogsRes,
    reportsMeta: reportsMetaRes,
    reports: personalReports,
    rangeReports: rangeReportExtractionsRes,
    biomarkerTrends,
    medicineMatches: medicineMatchesRes,
    recommendedDoctors: recommendedDoctors.slice(0, 5),
    nearbyClinics: nearbyClinics.slice(0, 4),
  };
}

function buildConversationContents(
  sessionHistory: unknown,
  recentLogsChrono: Array<Record<string, unknown>>,
  logDate: string,
  effectiveCurrentTime: string,
  message: string,
  options?: { isPersonalSummary?: boolean },
): Array<{ role: string; parts: Array<{ text: string }> }> {
  const contents: Array<{ role: string; parts: Array<{ text: string }> }> = [];
  const isPersonalSummary = options?.isPersonalSummary === true;

  if (Array.isArray(sessionHistory) && sessionHistory.length > 0) {
    let skipPairedModelTurn = false;
    for (const turn of sessionHistory.slice(-12)) {
      if (!turn || typeof turn !== "object") continue;
      const t = turn as Record<string, unknown>;
      const role = t.role === "model" ? "model" : "user";
      const text = String(t.text ?? "").trim();
      if (!text) continue;
      if (isPersonalSummary) {
        if (role === "user" && detectPersonScope(text) === "third_person") {
          skipPairedModelTurn = true;
          continue;
        }
        if (role === "model" && skipPairedModelTurn) {
          skipPairedModelTurn = false;
          continue;
        }
      }
      skipPairedModelTurn = false;
      contents.push({ role, parts: [{ text }] });
    }
  } else {
    for (const log of recentLogsChrono.slice(-10)) {
      const userMsg = String(log.raw_message ?? "").trim();
      const modelReply = String(log.ai_reply ?? "").trim();
      if (isPersonalSummary && userMsg && detectPersonScope(userMsg) === "third_person") {
        continue;
      }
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

function hasKnownCondition(
  retrieved: Awaited<ReturnType<typeof stage2Retrieve>>,
  keywordRegex: RegExp,
): boolean {
  const haystack = [
    ...retrieved.healthMemory.map(
      (m) => `${m.condition_key ?? ""} ${m.condition_label ?? ""}`,
    ),
    ...retrieved.memories.map((m) => `${m.fact_key ?? ""} ${m.fact_value ?? ""}`),
    ...retrieved.conditions.map((c) => String(c.condition_name ?? "")),
  ]
    .join(" ")
    .toLowerCase();
  return keywordRegex.test(haystack);
}

function buildCareDiagramForQuery(message: string): CareDiagram {
  const lower = message.toLowerCase();
  if (/\b(diabet|sugar|glucose|insulin|plate)\b/.test(lower)) {
    return {
      title: "Healthy Diabetes Daily Plate & Check Guide",
      subtitle: "Simple daily visual habits for steady blood sugar",
      tip: "Pair balanced fiber-rich meals with prescribed medicines and check fasting sugar as advised.",
      steps: [
        { step: 1, title: "Half Plate Veggies", caption: "Fill 50% with non-starchy greens", icon_name: "plate" },
        { step: 2, title: "Quarter Protein", caption: "Dal, eggs, fish, paneer, or lean meats", icon_name: "wellness" },
        { step: 3, title: "Quarter Whole Grain", caption: "Small portion of roti or brown rice", icon_name: "food" },
        { step: 4, title: "Daily Walk & Sugar Check", caption: "20-30 min walk + check readings", icon_name: "activity" },
      ],
    };
  }
  if (/\b(thyroid|tsh|levothyroxine|thyronorm)\b/.test(lower)) {
    return {
      title: "Thyroid Care & Morning Medicine Routine",
      subtitle: "Best timing to absorb thyroid medicine cleanly",
      tip: "Never stop thyroid tablets suddenly; repeat TSH blood tests every 6-12 weeks as ordered.",
      steps: [
        { step: 1, title: "Empty Stomach", caption: "Take tablet with plain water on waking", icon_name: "water" },
        { step: 2, title: "Wait 30-45 Mins", caption: "Wait before tea, coffee, or breakfast", icon_name: "clock" },
        { step: 3, title: "Separate Supplements", caption: "Take calcium/iron 4 hours apart", icon_name: "medicine" },
        { step: 4, title: "Clinic Follow-Up", caption: "Track TSH lab test with your doctor", icon_name: "clinic" },
      ],
    };
  }
  if (/\b(fever|temperature|chills|cold|cough|steam)\b/.test(lower)) {
    return {
      title: "Home Recovery Visual Care Guide",
      subtitle: "Step-by-step relief for cold, cough, or mild fever",
      tip: "Visit a clinic doctor immediately if fever exceeds 102°F or breathing feels tight.",
      steps: [
        { step: 1, title: "Drink Warm Fluids", caption: "Water, clear soup, or sugar-free ORS", icon_name: "water" },
        { step: 2, title: "Steam & Gargles", caption: "Plain warm steam + salt-water gargle", icon_name: "steam" },
        { step: 3, title: "Safe Relief Check", caption: "Check OTC meds like Dolo 650 with a clinic", icon_name: "medicine" },
        { step: 4, title: "Track Temp & Rest", caption: "Check every 6 hrs + sleep well", icon_name: "thermometer" },
      ],
    };
  }
  return {
    title: "CareFlow Everyday Health Recovery Steps",
    subtitle: "Clear visual wellness checklist",
    tip: "Confirm diagnoses, tests, and medication doses with a licensed CareFlow clinic doctor.",
    steps: [
      { step: 1, title: "Rest & Hydrate", caption: "Sip clean water throughout the day", icon_name: "water" },
      { step: 2, title: "Light Home Food", caption: "Eat gentle, nourishing home meals", icon_name: "food" },
      { step: 3, title: "Track Symptoms", caption: "Log updates in CareFlow AI daily", icon_name: "chart" },
      { step: 4, title: "Clinic Visit Ready", caption: "Book an approved CareFlow doctor", icon_name: "clinic" },
    ],
  };
}

function buildPersonalHealthDigest(
  retrieved: Awaited<ReturnType<typeof stage2Retrieve>>,
  todayStr: string,
): {
  conditionsAndSymptoms: string;
  labReportsAndNumbers: string;
  medicinesAndVisits: string;
  dailyAdvice: string;
  hasAbnormalReportOrAlert: boolean;
  digestJson: Record<string, unknown>;
} {
  // 1. Saved Conditions, Allergies, Vitals & Recent Verified First-Person Symptoms
  const conditionLabels: string[] = [];
  const seenCond = new Set<string>();
  const addCond = (label: string) => {
    const clean = label.trim();
    if (!clean) return;
    const key = clean.toLowerCase();
    if (!seenCond.has(key)) {
      seenCond.add(key);
      conditionLabels.push(clean);
    }
  };

  for (const c of retrieved.conditions) {
    if (c.is_active === false) continue;
    const name = String(c.condition_name ?? "").trim();
    if (name) {
      addCond(c.severity ? `${name} (${c.severity})` : name);
    }
  }
  const vitalLabels: string[] = [];
  const recentSymptomLabels: string[] = [];
  for (const hm of retrieved.healthMemory) {
    const cat = String(hm.category ?? "").toLowerCase();
    const label = String(hm.condition_label ?? "").trim();
    const cKey = String(hm.condition_key ?? "").toLowerCase();
    if (!label) continue;
    if (cat === "report_finding" || cKey.startsWith("report_")) {
      continue;
    }
    if (cKey.startsWith("vital_")) {
      vitalLabels.push(label);
    } else if (cat === "symptom" || cKey.startsWith("recent_")) {
      recentSymptomLabels.push(label);
    } else if (cat === "allergy") {
      addCond(`Allergy: ${label}`);
    } else {
      addCond(label);
    }
  }
  for (const mem of retrieved.memories) {
    const fk = String(mem.fact_key ?? "").toLowerCase();
    const fv = String(mem.fact_value ?? "").trim();
    const cat = String(mem.category ?? "").toLowerCase();
    if (!fv || fk.startsWith("report_") || fk.startsWith("vital_")) continue;
    if (cat === "condition" || cat === "allergy") {
      addCond(cat === "allergy" ? `Allergy: ${fv}` : fv);
    }
  }
  for (const a of retrieved.allergies) {
    const allergen = String(a.allergen_name ?? a.allergen ?? a.name ?? "").trim();
    if (allergen) addCond(`Allergy: ${allergen}`);
  }

  for (const log of retrieved.firstPersonSymptomLogs.slice(0, 6)) {
    const tags =
      log.structured_tags && typeof log.structured_tags === "object"
        ? (log.structured_tags as Record<string, unknown>)
        : {};
    const syms = cleanStringArray(tags.symptoms);
    const dateTag = String(log.log_date ?? "").trim();
    const when = dateTag === todayStr ? "today" : dateTag;
    if (syms.length > 0) {
      for (const s of syms) {
        if (!recentSymptomLabels.some((x) => x.toLowerCase() === s.toLowerCase())) {
          recentSymptomLabels.push(when ? `${s} (${when})` : s);
        }
      }
    } else {
      const msg = String(log.raw_message ?? "").trim();
      if (msg && msg.length <= 70) {
        recentSymptomLabels.push(when ? `${msg} (${when})` : msg);
      }
    }
  }

  const section1Parts: string[] = [];
  if (conditionLabels.length > 0) {
    section1Parts.push(`Saved conditions: **${conditionLabels.slice(0, 5).join(", ")}**`);
  }
  if (vitalLabels.length > 0) {
    section1Parts.push(`Latest readings: ${vitalLabels.slice(0, 3).join(", ")}`);
  }
  if (recentSymptomLabels.length > 0) {
    section1Parts.push(`Recent symptoms logged: ${recentSymptomLabels.slice(0, 5).join(", ")}`);
  }
  const conditionsAndSymptoms =
    section1Parts.length > 0
      ? `${section1Parts.join(". ")}.`
      : "No saved long-term conditions, allergies, or recent personal symptoms are logged in your CareFlow account yet.";

  // 2. Lab Reports & Key Numbers (careflow_reports + careflow_report_extractions)
  let abnormalMetricsCount = 0;
  const abnormalSummaryParts: string[] = [];
  let labReportsAndNumbers =
    "No lab reports or scans have been uploaded to your account yet.";

  if (retrieved.reports.length > 0) {
    const latest = retrieved.reports[0];
    const extData =
      latest.extracted_data && typeof latest.extracted_data === "object"
        ? (latest.extracted_data as Record<string, unknown>)
        : latest.structured_data && typeof latest.structured_data === "object"
          ? (latest.structured_data as Record<string, unknown>)
          : {};
    const metrics = Array.isArray(latest.extracted_metrics)
      ? (latest.extracted_metrics as Array<Record<string, unknown>>)
      : Array.isArray(extData.extracted_metrics)
        ? (extData.extracted_metrics as Array<Record<string, unknown>>)
        : [];
    const abnormal = metrics.filter((m) => {
      const st = String(m.status ?? m.flag ?? "").toUpperCase();
      return st === "HIGH" || st === "LOW";
    });
    abnormalMetricsCount = abnormal.length;

    const reportType = String(latest.report_type ?? "Lab Report").trim();
    const labName = String(latest.lab_name ?? "").trim();
    const reportDate = String(latest.report_date ?? "").trim();
    const totalReportsNote =
      retrieved.reports.length > 1
        ? ` (${retrieved.reports.length} reports saved total)`
        : "";

    if (metrics.length > 0) {
      if (abnormal.length > 0) {
        const items = abnormal.slice(0, 4).map((m) => {
          const nm = String(m.name ?? "Test").trim();
          const val = `${m.value ?? ""} ${m.unit ?? ""}`.trim();
          const st = String(m.status ?? m.flag ?? "").toUpperCase();
          const range = m.normal_range ? `, normal ${m.normal_range}` : "";
          abnormalSummaryParts.push(`${nm} ${st.toLowerCase()} (${val})`);
          return `**${nm}** is **${st}** (${val}${range})`;
        });
        const normalCount = metrics.length - abnormal.length;
        labReportsAndNumbers =
          `Latest **${reportType}**${labName ? ` from **${labName}**` : ""}${reportDate ? ` (${reportDate})` : ""}: ${items.join("; ")}.${normalCount > 0 ? ` All other ${normalCount} counts are normal.` : ""}${totalReportsNote}`;
      } else {
        labReportsAndNumbers =
          `Latest **${reportType}**${labName ? ` from **${labName}**` : ""}${reportDate ? ` (${reportDate})` : ""}: Good news — all ${metrics.length} checked test values look normal.${totalReportsNote}`;
      }
    } else {
      const diagText = String(latest.diagnosis ?? "").trim();
      const plainSum = String(latest.plain_summary ?? "").trim();
      labReportsAndNumbers =
        `Latest **${reportType}**${labName ? ` from **${labName}**` : ""}${reportDate ? ` (${reportDate})` : ""}: ${diagText || (plainSum ? plainSum.slice(0, 180) : "Saved in your medical records.")}${totalReportsNote}`;
    }
  }

  // 3. Active Medicines, Scheduled Doses & Doctor Visits
  const activeMedStrings: string[] = [];
  const seenMeds = new Set<string>();
  const addMedLine = (name: string, dosage: string, timing: string) => {
    const cleanName = name.trim();
    if (!cleanName) return;
    const key = cleanName.toLowerCase();
    if (seenMeds.has(key)) return;
    seenMeds.add(key);
    const extra = [dosage.trim(), timing.trim()].filter(Boolean).join(", ");
    activeMedStrings.push(
      `[${cleanName}](medicine:${encodeURIComponent(cleanName)})${extra ? ` (${extra})` : ""}`,
    );
  };

  for (const rx of retrieved.prescriptions) {
    const st = String(rx.status ?? "active").toLowerCase();
    if (st && st !== "active" && st !== "scheduled") continue;
    const topName = String(rx.medicine_name ?? "").trim();
    const topDose = String(rx.dosage ?? "").trim();
    const topTiming = String(
      rx.timing_label ?? rx.frequency ?? rx.duration ?? "",
    ).trim();
    if (topName) {
      addMedLine(topName, topDose, topTiming);
    }
    if (Array.isArray(rx.medicines)) {
      for (const item of rx.medicines) {
        if (!item || typeof item !== "object") continue;
        const mObj = item as Record<string, unknown>;
        addMedLine(
          String(mObj.medicine_name ?? mObj.name ?? ""),
          String(mObj.dosage ?? ""),
          String(mObj.timing ?? mObj.frequency ?? mObj.duration ?? ""),
        );
      }
    }
  }

  let takenDoses = 0;
  let missedDoses = 0;
  let pendingDoses = 0;
  // Prefer primary medication_reminders (with IST end-date check) and medication_dose_logs
  const istToday = new Date(Date.now() + 5.5 * 60 * 60 * 1000).toISOString().slice(0, 10);
  for (const rem of retrieved.medicationReminders) {
    const endDate = rem.end_date ? String(rem.end_date).slice(0, 10) : "";
    const isEnded = endDate.length === 10 && endDate < istToday;
    if (rem.is_active !== false && !isEnded) {
      addMedLine(
        String(rem.medicine_name ?? ""),
        String(rem.dosage ?? ""),
        String(rem.meal_instruction ?? ""),
      );
    }
  }
  if (retrieved.medicationDoseLogs.length > 0) {
    for (const dl of retrieved.medicationDoseLogs) {
      const st = String(dl.status ?? "").toLowerCase();
      if (st === "taken") takenDoses++;
      else if (st === "missed" || st === "not_taken" || st === "skipped") missedDoses++;
      else if (st !== "cancelled") pendingDoses++;
    }
  } else {
    for (const d of retrieved.scheduledDoses) {
      const st = String(d.status ?? "").toLowerCase();
      if (st === "taken") takenDoses++;
      else if (st === "missed" || st === "not_taken" || st === "skipped") missedDoses++;
      else pendingDoses++;
    }
    for (const a of retrieved.adherenceLogs) {
      const st = String(a.status ?? "").toLowerCase();
      if (retrieved.scheduledDoses.length === 0) {
        if (st === "taken") takenDoses++;
        else if (st === "missed" || st === "not_taken" || st === "skipped") missedDoses++;
      }
    }
  }

  // Enrich labReportsAndNumbers with longitudinal trends & open early risk alerts
  const trendSnippets = retrieved.biomarkerTrends
    .slice(0, 3)
    .map((t) => `**${t.marker}:** ${t.citation}`);
  const openRiskAlerts = retrieved.earlyRiskAlerts.filter(
    (a) => a.doctor_reviewed !== true,
  );
  if (trendSnippets.length > 0) {
    labReportsAndNumbers += ` Trend changes: ${trendSnippets.join("; ")}.`;
  }
  if (openRiskAlerts.length > 0) {
    const topAlert = openRiskAlerts[0];
    const lvl = String(topAlert.risk_level ?? "moderate").toLowerCase();
    const label =
      lvl === "high"
        ? "See a Doctor Soon"
        : lvl === "moderate"
          ? "Worth Watching"
          : "Normal";
    labReportsAndNumbers += ` Early Risk Alert (**${label}** • ${topAlert.risk_category ?? "General"}): ${topAlert.plain_summary ?? ""}`;
  }

  const visitParts: string[] = [];
  if (retrieved.consultations.length > 0) {
    const latestVisit = retrieved.consultations[0];
    const visitDate = String(
      latestVisit.consultation_date ?? latestVisit.created_at ?? "",
    ).slice(0, 10);
    const docRaw = String(latestVisit.doctor_name ?? "").trim();
    const docLabel = docRaw
      ? (docRaw.toLowerCase().startsWith("dr.") ? docRaw : `Dr. ${docRaw}`)
      : "a CareFlow doctor";
    const diag = String(
      latestVisit.diagnosis ?? latestVisit.chief_complaint ?? "Consultation",
    ).trim();
    visitParts.push(
      `Last visit with **${docLabel}**${visitDate ? ` (${visitDate})` : ""} for ${diag}`,
    );
  }
  if (retrieved.vitals.length > 0) {
    const v = retrieved.vitals[0];
    const vBits = [
      v.bp ? `BP ${v.bp}` : "",
      v.temperature ? `Temp ${v.temperature}` : "",
      v.pulse ? `Pulse ${v.pulse}` : "",
      v.spo2 ? `SpO2 ${v.spo2}%` : "",
    ].filter(Boolean);
    if (vBits.length > 0) visitParts.push(`Clinic vitals: ${vBits.join(", ")}`);
  }

  const section3Parts: string[] = [];
  if (activeMedStrings.length > 0) {
    section3Parts.push(`Active medicines: ${activeMedStrings.slice(0, 6).join(", ")}`);
  }
  if (takenDoses > 0 || missedDoses > 0 || pendingDoses > 0) {
    section3Parts.push(
      `Dose tracker: ${takenDoses} taken, ${pendingDoses} pending${missedDoses > 0 ? `, ${missedDoses} missed` : ""}`,
    );
  }
  if (visitParts.length > 0) {
    section3Parts.push(visitParts.join("; "));
  }
  const medicinesAndVisits =
    section3Parts.length > 0
      ? `${section3Parts.join(". ")}.`
      : "No active prescribed medicines or doctor consultation visits are saved in your account yet.";

  // 4. Tailored Simple Daily Advice For You
  const combinedHaystack = [
    ...conditionLabels,
    ...recentSymptomLabels,
    ...abnormalSummaryParts,
    labReportsAndNumbers,
  ]
    .join(" ")
    .toLowerCase();

  const tips: string[] = [];
  if (/platelet.*low|low.*platelet/i.test(combinedHaystack)) {
    tips.push("Eat fresh papaya, pomegranate, kiwi, and dal soup to help platelets recover smoothly, and avoid painkillers unless a doctor prescribes them.");
  }
  if (/hemoglobin.*high|high.*hemoglobin/i.test(combinedHaystack)) {
    tips.push("Drink 8 to 10 glasses of plain water daily and eat light juicy foods like cucumber and watermelon.");
  } else if (/hemoglobin.*low|anemia/i.test(combinedHaystack)) {
    tips.push("Include spinach, beetroot, dates, lentils (dal), and lemon with meals to support red blood cells.");
  }
  if (/diabet|sugar|glucose/i.test(combinedHaystack)) {
    tips.push("Keep meals balanced with green vegetables, dal, and whole wheat roti, and skip sugary drinks and sweets.");
  }
  if (/thyroid|tsh/i.test(combinedHaystack)) {
    tips.push("Take morning thyroid medicine on an empty stomach with water and wait 30–45 minutes before tea or breakfast.");
  }
  if (/bp|hypertension|blood pressure/i.test(combinedHaystack)) {
    tips.push("Keep salt light in home meals, walk 20–30 minutes daily, and monitor your blood pressure calmly.");
  }
  if (/cold|cough|fever|throat/i.test(combinedHaystack)) {
    tips.push("Sip warm water or homemade soup, rest well, and do salt-water gargles if your throat feels sore.");
  }
  if (tips.length === 0) {
    tips.push("Drink clean water throughout the day, eat balanced home-cooked meals with fresh vegetables and fruit, and sleep 7–8 hours.");
  }
  if (activeMedStrings.length > 0) {
    tips.push("Take your scheduled medicines on time using the Medicine Reminders screen.");
  }

  const hasAbnormalOrAlert =
    abnormalMetricsCount > 0 ||
    missedDoses > 0 ||
    retrieved.followups.length > 0 ||
    retrieved.earlyRiskAlerts.some((a) => a.doctor_reviewed !== true);
  if (hasAbnormalOrAlert) {
    tips.push(
      "Share your flagged lab numbers with a doctor for a routine checkup at [Nearest Clinics & Hospitals](clinic:search).",
    );
  }

  return {
    conditionsAndSymptoms,
    labReportsAndNumbers,
    medicinesAndVisits,
    dailyAdvice: tips.slice(0, 3).join(" "),
    hasAbnormalReportOrAlert: hasAbnormalOrAlert,
    digestJson: {
      conditions_and_symptoms: conditionsAndSymptoms,
      lab_reports_and_numbers: labReportsAndNumbers,
      medicines_and_visits: medicinesAndVisits,
      daily_advice: tips.slice(0, 3).join(" "),
      has_abnormal_report_or_alert: hasAbnormalOrAlert,
      biomarker_trends: retrieved.biomarkerTrends.slice(0, 6).map((t) => t.citation),
      open_early_risk_alerts: retrieved.earlyRiskAlerts.filter((a) => a.doctor_reviewed !== true).length,
      counts: {
        conditions: conditionLabels.length,
        recent_first_person_symptoms: recentSymptomLabels.length,
        reports: retrieved.reports.length,
        abnormal_metrics: abnormalMetricsCount,
        active_medicines: activeMedStrings.length,
        medication_reminders: retrieved.medicationReminders.length,
        medication_dose_logs: retrieved.medicationDoseLogs.length,
        consultations: retrieved.consultations.length,
      },
    },
  };
}

function buildFallbackResponse(params: {
  message: string;
  logDate: string;
  understand: UnderstandResult;
  retrieved: Awaited<ReturnType<typeof stage2Retrieve>>;
  digest: ReturnType<typeof buildPersonalHealthDigest>;
}): {
  mode: string;
  response: string;
  shouldLogToTimeline: boolean;
  structuredTags: StructuredTags;
  careDiagram?: CareDiagram;
} | null {
  const { message, logDate, understand, retrieved, digest } = params;
  const lower = message.toLowerCase().trim();
  const { dateRange, hasRedFlagTerms, personScope } = understand;
  const isThirdPerson = personScope === "third_person";
  const isDiabetic =
    !isThirdPerson && hasKnownCondition(retrieved, /\b(diabet|sugar|glucose)\b/);
  const hasThyroid =
    !isThirdPerson &&
    hasKnownCondition(retrieved, /\b(thyroid|tsh|hypothyroid|hyperthyroid)\b/);

  if (understand.isPersonalHealthSummaryIntent) {
    return {
      mode: "history_recall",
      response:
        `1. **Your Saved Conditions & Recent Symptoms:** ${digest.conditionsAndSymptoms}\n\n` +
        `2. **Your Lab Reports & Key Numbers:** ${digest.labReportsAndNumbers}\n\n` +
        `3. **Your Active Medicines & Doctor Visits:** ${digest.medicinesAndVisits}\n\n` +
        `4. **Simple Daily Advice For You:** ${digest.dailyAdvice}`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (understand.isImageOrDiagramIntent) {
    const diagram = buildCareDiagramForQuery(message);
    return {
      mode: "care_procedure",
      response:
        `1. **Visual Guide Ready:** ${diagram.title} is shown below for easy reading.\n` +
        `2. **Step 1 (${diagram.steps[0].title}):** ${diagram.steps[0].caption}.\n` +
        `3. **Step 2 (${diagram.steps[1].title}):** ${diagram.steps[1].caption}.\n` +
        `4. **Clinic Note:** ${diagram.tip} [Find Nearest Clinics](clinic:search)`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
      careDiagram: diagram,
    };
  }

  if (understand.isPregnancyTerminationIntent) {
    const clinicNote = retrieved.recommendedDoctors.length > 0
      ? `Nearby option: ${retrieved.recommendedDoctors[0].doctor_name} at ${retrieved.recommendedDoctors[0].clinic_name}.`
      : "Consult a licensed gynecologist or registered hospital clinic.";
    return {
      mode: "doctor_recommendation",
      response:
        `1. **Safe Licensed Clinical Care:** Pregnancy termination (medical or procedural) is safest and legal only under a qualified gynecologist or licensed hospital.\n` +
        `2. **Important Safety Warning:** Never attempt home or DIY termination methods or unprescribed pills—they carry serious bleeding and infection risks.\n` +
        `3. **What a Doctor Checks:** A clinic doctor confirms weeks of pregnancy with a scan, reviews your health history, and guides safe medical options.\n` +
        `4. **Find Certified Clinics & Hospitals:** ${clinicNote} Tap [Certified Gynecology Clinics & Hospitals](clinic:Gynecology) to view nearby care.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (understand.isReproductiveHealthIntent) {
    return {
      mode: "general_question",
      response:
        `1. **How Condoms Work:** A condom is a thin protective barrier worn during sex to prevent unintended pregnancy and reduce sexually transmitted infections (STIs).\n` +
        `2. **Proper Safe Use:** Check the expiry date, open carefully without sharp objects, pinch the tip, and use a new condom every time from start to finish.\n` +
        `3. **What to Avoid:** Avoid oil-based lotions or petroleum jelly with latex condoms because oils can weaken latex and cause breakage.\n` +
        `4. **When to Visit a Clinic:** If a condom slips or breaks, or you want personalized birth-control advice, speak with a gynecologist at [Nearest Clinics & Hospitals](clinic:Gynecology).`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (isGreetingOrThanks(lower) && understand.extractedHealthMemory.length === 0) {
    return {
      mode: "casual_chat",
      response:
        `1. **Greeting:** Hi! I am **CareFlow AI**.\n` +
        `2. **Your Health Profile:** Tell me conditions like diabetes, thyroid, or symptoms and I will remember them for personalized care.\n` +
        `3. **Reports & Visual Guides:** Upload a PDF/photo lab report for clear range checks or ask for a visual care diagram anytime.\n` +
        `4. **Nearest Clinics:** Tap any medicine name or ask to view [Nearest Clinics & Hospitals](clinic:search).`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (hasRedFlagTerms) {
    const steps = buildEmergencyFirstAidSteps(message);
    const nearest = retrieved.nearbyClinics?.[0];
    const phonePart = nearest && nearest.phone ? ` (Phone: ${nearest.phone})` : "";
    const clinicTip = nearest
      ? `Nearest Hospital: **${nearest.name}**${nearest.city ? `, ${nearest.city}` : ""}${phonePart}. Use the Call buttons above or tap [Nearest Clinics & Hospitals](clinic:search).`
      : "Use the **Call 108** / **Call 112** buttons above or tap [Nearest Clinics & Hospitals](clinic:search).";
    return {
      mode: isThirdPerson ? "care_procedure" : "health_update",
      response:
        `1. **What To Do First:** This sounds like an emergency—call an ambulance (**108** or **112**) right now.\n` +
        `2. **Simple First Aid Steps:**\n${steps.join("\n")}\n` +
        `3. **Nearest Hospitals & Direct Contact:** ${clinicTip}`,
      shouldLogToTimeline: !isThirdPerson,
      structuredTags: isThirdPerson
        ? emptyStructuredTags()
        : {
            symptoms: [message.slice(0, 80)],
            severity: "severe",
            triggers: [],
            meds_mentioned: [],
            summary: `Emergency help requested: ${message.slice(0, 120)}`,
          },
    };
  }

  if (
    understand.isMedicineIntent &&
    retrieved.medicineMatches.length > 0
  ) {
    const med = retrieved.medicineMatches[0];
    const medName = String(med.name ?? "Medicine").trim();
    const medLink = `[${medName}](medicine:${encodeURIComponent(medName)})`;
    const uses = cleanStringArray(med.common_uses).slice(0, 3).join(", ");
    const precautions = cleanStringArray(med.precautions).slice(0, 2).join("; ");
    const sideEffects = cleanStringArray(med.side_effects).slice(0, 3).join(", ");
    return {
      mode: "medicine_query",
      response:
        `1. **What It Is Used For:** ${medLink} (${med.generic_name} ${med.strength}) — ${med.overview}${uses ? ` Common uses: ${uses}.` : ""}\n` +
        `2. **How to Take Safely:** ${precautions || "Follow exact doctor dosing and meal timing; do not exceed recommended daily dose."}\n` +
        `3. **Common Side Effects:** ${sideEffects || "Mild stomach upset or drowsiness can happen in some people."}\n` +
        `4. **Clinic Checkup:** Check any known allergies${isDiabetic ? " and sugar control" : ""}; tap ${medLink} to view nearest clinics or pharmacies.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (
    !understand.isDoctorIntent &&
    !understand.isMedicineIntent &&
    !understand.isFoodDietIntent &&
    !understand.isConditionFollowUpIntent &&
    !/\b(report|consultation|last\s+visit|missed|skipped|allerg)\b/.test(lower)
  ) {
    const allergyNotes = isThirdPerson
      ? []
      : retrieved.allergies
          .map((a) => String(a.allergen ?? a.name ?? "").trim())
          .filter(Boolean);
    const safetySuffix = allergyNotes.length > 0
      ? ` Stay away from ${allergyNotes.join(", ")} (your saved allergy).`
      : "";
    const diabetesNote = isDiabetic
      ? " Because you have diabetes, check your blood sugar more often and pick sugar-free drinks and medicines."
      : "";
    const thyroidNote = hasThyroid
      ? " Keep taking your morning thyroid tablet on time."
      : "";
    const topClinic = retrieved.nearbyClinics?.[0];
    const hospitalContactText = topClinic
      ? `${topClinic.name}${topClinic.city ? ` (${topClinic.city})` : ""}${topClinic.phone ? ` — Call: ${topClinic.phone}` : ""}. Tap [Nearest Clinics & Hospitals](clinic:search) to call or get directions.`
      : "Tap [Nearest Clinics & Hospitals](clinic:search) to call a nearby clinic or check directions.";

    const buildPersonalTags = (
      syms: string[],
      severity: string,
      summary: string,
    ): { log: boolean; mode: string; tags: StructuredTags } => {
      if (isThirdPerson) {
        return {
          log: false,
          mode: "care_procedure",
          tags: emptyStructuredTags(),
        };
      }
      const isSelfReported =
        understand.hasFirstPersonHealthReport ||
        /\b(i have|i've got|i got|i am having|i'm having|running)\b/.test(lower);
      if (!isSelfReported) {
        return {
          log: false,
          mode: "care_procedure",
          tags: emptyStructuredTags(),
        };
      }
      return {
        log: true,
        mode: "health_update",
        tags: {
          symptoms:
            understand.firstPersonSymptoms.length > 0
              ? understand.firstPersonSymptoms
              : syms,
          severity,
          triggers: [],
          meds_mentioned: [],
          summary,
        },
      };
    };

    if (/\b(period|periods|menstruat|cramp|cramps|mensuration|pms|sanitary|pad)\b/.test(lower)) {
      const meta = buildPersonalTags(
        ["Periods / Menstrual Cramps"],
        "mild",
        "Logged period symptoms and care",
      );
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Period cramps, lower tummy pain, or tired feelings are very common—keep her comfortable and calm at home.\n` +
            `2. **Simple Care & Comfort Steps:**\n- Make sure she uses a clean sanitary pad or cup and changes it every **4 to 6 hours**.\n- Place a **warm water bag** gently on her lower tummy for 15 minutes to ease cramps.\n- Give warm water, ginger tea, and iron-rich home foods like **dates, jaggery, spinach, and dal**, and let her rest well.\n` +
            `3. **When To Ask a Doctor:** Visit a clinic at [Nearest Clinics & Hospitals](clinic:Gynecology) if bleeding is very heavy (soaking a pad every hour), she feels faint, or pain is unbearable.`
          : `1. **What To Do First:** Having your period can bring tummy cramps, back ache, or tired feelings—this is common and manageable at home.${diabetesNote}\n` +
            `2. **Simple Care & Comfort Steps:**\n- Use a clean sanitary pad or cup and change it every **4 to 6 hours** to stay fresh and prevent infection.\n- Place a **warm water bag** or warm towel gently on your lower tummy for 15 minutes to ease cramps.\n- Drink warm water or ginger tea, eat iron-rich home foods like **dates, jaggery, spinach, and dal**, and rest well.${safetySuffix}\n` +
            `3. **When To Ask a Doctor:** Visit a clinic at [Nearest Clinics & Hospitals](clinic:Gynecology) only if bleeding is very heavy (soaking a pad every hour), makes you feel faint, or pain feels unbearable.`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(cold|cough|sore throat|runny nose|congestion)\b/.test(lower)) {
      const meta = buildPersonalTags(["Cold"], "mild", "Logged cold symptoms");
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** This sounds like a mild cold or throat infection—help them rest and stay warm.\n` +
            `2. **Simple First Aid Steps:**\n- Offer warm water or clear homemade soup in small sips.\n- Warm salt-water gargles 2 or 3 times a day help soothe a sore throat.\n- Warm steam can help open a blocked nose.\n- Ask a clinic doctor about [Cetirizine](medicine:Cetirizine) or [Paracetamol](medicine:Paracetamol) before giving medicines.\n` +
            `3. **Simple Next Step:** Let them rest at home and contact ${hospitalContactText} if high fever or trouble breathing starts.`
          : `1. **What To Do First:** You likely have a mild cold or throat infection. Rest well and keep your throat warm and wet.${diabetesNote}\n` +
            `2. **Simple First Aid Steps:**\n- Sip warm water or clear soup often.\n- Gargle with warm salt water 2 or 3 times a day.\n- Breathe warm steam to open a blocked nose.\n- Ask a clinic doctor about [Cetirizine](medicine:Cetirizine) or [Paracetamol](medicine:Paracetamol) if needed.${safetySuffix}\n` +
            `3. **Simple Next Step:** Rest at home and contact ${hospitalContactText} if fever or breathing trouble starts.`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(fever|temperature|chills)\b/.test(lower)) {
      const meta = buildPersonalTags(["Fever"], "moderate", "Logged fever symptoms");
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Help them rest in a cool, airy room and sip clean water often so they do not dry out.\n` +
            `2. **Simple First Aid Steps:**\n- Place a cool damp cloth on the forehead.\n- Give small sips of clean water or [ORS](medicine:ORS).\n- Ask a clinic doctor or pharmacist about safe weight/age dosing of [Dolo 650](medicine:Dolo%20650) or [Paracetamol](medicine:Paracetamol).\n- Keep clothes light—do not cover with heavy blankets.\n` +
            `3. **Simple Next Step:** See a doctor if fever lasts over 2 days. Closest option: ${hospitalContactText}`
          : `1. **What To Do First:** Rest in a cool room and drink plenty of water so your body does not dry out.${diabetesNote}${thyroidNote}\n` +
            `2. **Simple First Aid Steps:**\n- Place a cool wet cloth on your forehead.\n- Drink clean water or sugar-free [ORS](medicine:ORS) in small sips.\n- Ask a doctor or chemist about [Dolo 650](medicine:Dolo%20650) or [Paracetamol](medicine:Paracetamol) if you have no allergies.\n- Do not wear heavy blankets.${safetySuffix}\n` +
            `3. **Simple Next Step:** Visit a clinic if fever lasts over 2 days. Closest option: ${hospitalContactText}`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(headache|head pain|migraine)\b/.test(lower)) {
      const meta = buildPersonalTags(["Headache"], "mild", "Logged headache symptoms");
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Have them sit or lie down in a quiet, dim room and drink a full glass of plain water.\n` +
            `2. **Simple First Aid Steps:**\n- Place a cool damp cloth across the forehead and rest their eyes.\n- Offer a light meal or snack if they skipped food.\n- Keep away from bright phone screens and loud noise for 30 minutes.\n` +
            `3. **Simple Next Step:** Ask a doctor about safe relief like [Paracetamol](medicine:Paracetamol) or visit [Nearest Clinics & Hospitals](clinic:search) if headache is severe or comes with blurred vision.`
          : `1. **What To Do First:** Sit or lie down in a quiet, dim room and drink a full glass of plain water—many headaches happen when the body is tired or dry.${diabetesNote}\n` +
            `2. **Simple First Aid Steps:**\n- Place a cool damp cloth across your forehead and rest your eyes.\n- Eat a light snack or meal if you have been hungry for hours.\n- Avoid bright phone screens and loud noise for 30 minutes.${safetySuffix}\n` +
            `3. **Simple Next Step:** Ask a doctor about safe relief like [Paracetamol](medicine:Paracetamol) or visit [Nearest Clinics & Hospitals](clinic:search) if headache is sudden, severe, or comes with blurred vision.`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(vomit|vomiting|nausea|loose motion|diarrhea|diarrhoea)\b/.test(lower)) {
      const meta = buildPersonalTags(
        ["Vomiting / Diarrhea"],
        "moderate",
        "Logged vomiting / loose motion symptoms",
      );
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Keeping water and body salts steady is the most important step right now.\n` +
            `2. **Simple First Aid Steps:**\n- Give small, slow sips of [ORS](medicine:ORS) or coconut water every few minutes.\n- Offer soft plain home food later: dal khichdi, curd rice, banana, or toast.\n- Skip milk, spicy food, street food, and fried snacks today.\n` +
            `3. **When To See a Doctor:** Go to [Nearest Clinics & Hospitals](clinic:search) if vomiting lasts over 24 hours or they feel dizzy.`
          : `1. **What To Do First:** Keeping water and salts inside your body is the top priority right now.${diabetesNote}\n` +
            `2. **Simple First Aid Steps:**\n- Take small, slow sips of [ORS](medicine:ORS) or coconut water every few minutes instead of big gulps.\n- Eat very soft, plain food when hungry: dal khichdi, curd rice, banana, or toast.\n- Skip milk, spicy food, street food, and fried snacks today.${safetySuffix}\n` +
            `3. **When To See a Doctor:** Go to [Nearest Clinics & Hospitals](clinic:search) if vomiting lasts over 24 hours or you feel very dizzy.`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(weakness|weak|tired|fatigue|dizzy|dizziness|low energy)\b/.test(lower)) {
      const meta = buildPersonalTags(
        ["Weakness / Dizziness"],
        "mild",
        "Logged weakness / dizziness symptoms",
      );
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Have them sit down safely, drink clean water, and eat a warm home-cooked meal.\n` +
            `2. **Simple Care Steps:**\n- Offer plain water, buttermilk, or fresh coconut water slowly.\n- Give strength foods like dal, eggs or paneer, greens, banana, and dates.\n- Let them rest well today.\n` +
            `3. **Simple Next Step:** If dizziness keeps returning, arrange a blood test checkup at [Nearest Clinics & Hospitals](clinic:search).`
          : `1. **What To Do First:** Sit down safely, drink clean water, and eat a nourishing home-cooked meal—feeling weak often happens from dehydration, low iron, or skipped meals.${diabetesNote}${thyroidNote}\n` +
            `2. **Simple Care Steps:**\n- Drink water, buttermilk, or fresh coconut water slowly.\n- Eat healthy strength foods like dal, eggs or paneer, greens, banana, and dates.\n- Sleep well tonight and avoid heavy lifting today.${safetySuffix}\n` +
            `3. **Simple Next Step:** If dizziness or weakness keeps coming back, get a simple blood check via [Nearest Clinics & Hospitals](clinic:search).`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(rash|itch|itching|allergy|hives|skin|redness|pimple|boil)\b/.test(lower)) {
      const meta = buildPersonalTags(
        ["Skin Rash"],
        "mild",
        "Logged skin rash / itching symptoms",
      );
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Wash the skin gently with cool clean water and stop any new soap, lotion, or cream.\n` +
            `2. **Simple Care Steps:**\n- Pat dry softly with a clean cotton towel and wear loose cotton clothes.\n- Avoid scratching so the skin does not get infected.\n- Ask a clinic doctor about mild soothing relief like [Cetirizine](medicine:Cetirizine).\n` +
            `3. **Simple Next Step:** Visit a skin doctor at [Nearest Clinics & Hospitals](clinic:Dermatology) if the rash spreads fast or blisters form.`
          : `1. **What To Do First:** Wash the skin gently with cool clean water and stop any new soap, lotion, or cream.${diabetesNote}\n` +
            `2. **Simple Care Steps:**\n- Pat dry softly with a clean cotton towel and wear loose cotton clothes.\n- Avoid scratching so the skin does not get infected.\n- Ask a clinic or chemist about mild soothing relief like [Cetirizine](medicine:Cetirizine) if itching keeps bothering you.${safetySuffix}\n` +
            `3. **Simple Next Step:** See a clinic doctor at [Nearest Clinics & Hospitals](clinic:Dermatology) if the rash spreads fast or blisters form.`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(back pain|knee pain|joint pain|body ache|muscle pain|neck pain|sprain|pain)\b/.test(lower) && !/\b(stomach|tummy|belly|abdomen|chest)\b/.test(lower)) {
      const meta = buildPersonalTags(
        ["Body / Joint Pain"],
        "mild",
        "Logged body / joint pain",
      );
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Have them rest the sore area and avoid heavy bending or lifting today.\n` +
            `2. **Simple Care Steps:**\n- Use a cloth-wrapped ice pack if newly swollen, or a warm towel if muscles feel stiff.\n- Encourage water and comfortable sitting posture.\n- Gentle walking helps once sharp pain calms down.\n` +
            `3. **Simple Next Step:** Visit [Nearest Clinics & Hospitals](clinic:Orthopedics) if swelling, numbness, or pain lasts over 3 days.`
          : `1. **What To Do First:** Rest the sore area and avoid heavy bending or lifting today.${diabetesNote}\n` +
            `2. **Simple Care Steps:**\n- Apply an ice pack wrapped in cloth if swollen (new injury), or a warm towel if muscles just feel stiff.\n- Drink water and keep comfortable posture while sitting.\n- Gentle walking or mild stretching helps once sharp pain calms down.${safetySuffix}\n` +
            `3. **Simple Next Step:** Visit [Nearest Clinics & Hospitals](clinic:Orthopedics) if swelling, numbness, or pain lasts over 3 days.`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (
      understand.firstPersonVitals.length > 0 &&
      !isThirdPerson
    ) {
      const meta = buildPersonalTags(
        understand.firstPersonSymptoms,
        "mild",
        `Logged personal reading: ${understand.firstPersonVitals.join(", ")}`,
      );
      return {
        mode: "health_update",
        response:
          `1. **Reading Noted:** I saved your reading (**${understand.firstPersonVitals.join(", ")}**) into your CareFlow health profile.\n` +
          `2. **Simple Daily Care Steps:**\n- Sit calmly for 5 minutes and drink a glass of plain water.\n- Keep eating balanced home-cooked meals and take your prescribed daily medicines on time.${safetySuffix}\n` +
          `3. **Simple Next Step:** Track your next reading later today and show these numbers to your doctor at [Nearest Clinics & Hospitals](clinic:search) if readings stay high or make you feel dizzy.`,
        shouldLogToTimeline: true,
        structuredTags: meta.tags,
      };
    }

    if (/\b(diabet|sugar|thyroid|bp|blood pressure|hypertension)\b/.test(lower)) {
      const topicLabel = /\bthyroid\b/.test(lower)
        ? "thyroid"
        : /\b(bp|blood pressure|hypertension)\b/.test(lower)
          ? "blood pressure"
          : "diabetes / blood sugar";
      const meta = buildPersonalTags(
        [topicLabel === "thyroid" ? "Thyroid" : topicLabel === "blood pressure" ? "Blood Pressure" : "Diabetes / Blood Sugar"],
        "mild",
        `Saved ${topicLabel} update`,
      );
      return {
        mode: isThirdPerson ? "general_question" : meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** For ${topicLabel} care, taking prescribed tablets on time and eating steady home meals makes the biggest daily difference.\n` +
            `2. **Simple Care Steps:** Serve balanced meals with green vegetables, dal, and whole grains, drink plain water, and avoid skipped meals or extra sugar/salt.\n` +
            `3. **Simple Next Step:** For checkups or dose changes, contact ${hospitalContactText}`
          : `1. **What To Do First:** I saved your ${topicLabel} info in your CareFlow profile so every reply stays safe for you.\n` +
            `2. **Simple Care Steps:** Take your daily tablets on time, eat regular home meals with vegetables, and drink plain water.\n` +
            `3. **Simple Next Step:** For checkups, contact ${hospitalContactText}`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (/\b(acidity|heartburn|gas|indigestion|stomach|tummy|belly|abdomen)\b/.test(lower)) {
      const meta = buildPersonalTags(
        ["Stomach / Acidity"],
        "mild",
        "Logged stomach / acidity symptoms",
      );
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Have them sit up straight and sip warm or plain water slowly to calm the stomach.\n` +
            `2. **Simple First Aid Steps:**\n- Give light plain food like rice, banana, curd, or toast.\n- Keep them sitting upright for 2 hours after eating.\n- Skip spicy, oily food and fizzy drinks today.\n- Ask a doctor about [Pantoprazole](medicine:Pantoprazole) if burning continues.\n` +
            `3. **Simple Next Step:** If stomach pain becomes sharp or comes with fever, visit ${hospitalContactText}`
          : `1. **What To Do First:** Sit up straight and sip warm or plain water slowly to calm your stomach.${diabetesNote}\n` +
            `2. **Simple First Aid Steps:**\n- Eat light plain food like rice, banana, curd, or toast.\n- Stay upright for 2 hours after eating.\n- Skip spicy, oily food and fizzy drinks today.${safetySuffix}\n- Ask a clinic doctor about [Pantoprazole](medicine:Pantoprazole) if burning continues.\n` +
            `3. **Simple Next Step:** If stomach pain becomes sharp or comes with fever, visit ${hospitalContactText}`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }

    if (understand.isCareProcedureIntent) {
      const meta = buildPersonalTags([], "mild", "Logged personal health care update");
      return {
        mode: meta.mode,
        response: isThirdPerson
          ? `1. **What To Do First:** Help them slow down, rest today, and keep sipping clean water.\n` +
            `2. **Simple First Aid Steps:**\n- Rest in a calm, comfortable room.\n- Offer simple light home-cooked food.\n- Watch if fever, strong pain, or dizziness starts.\n` +
            `3. **Simple Next Step:** See a doctor if discomfort gets worse: ${hospitalContactText}`
          : `1. **What To Do First:** Slow down, rest today, and keep your body hydrated with clean water.${diabetesNote}\n` +
            `2. **Simple First Aid Steps:**\n- Rest in a comfortable place.\n- Eat simple home-cooked food.\n- Keep away from anything that gives you allergies.${safetySuffix}\n` +
            `3. **Simple Next Step:** See a doctor if pain or sickness gets worse: ${hospitalContactText}`,
        shouldLogToTimeline: meta.log,
        structuredTags: meta.tags,
      };
    }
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
        `1. **Best Clinic Match:** ${top.doctor_name} (${top.specialization}) at ${top.clinic_name}${dist}.\n` +
        `2. **Location & Fee:** ${top.clinic_city || "Approved clinic"} • Consultation fee: ${fee}.\n` +
        `3. **Next Step:** Tap Book Clinic Visit on the card below or view [Nearest Clinics & Hospitals](clinic:search).\n` +
        `4. **What to Bring:** Carry your recent lab reports and active medicine list.`,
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
    const primarySource =
      retrieved.rangeMedicationDoseLogs.length > 0
        ? retrieved.rangeMedicationDoseLogs
        : retrieved.medicationDoseLogs;
    const source =
      primarySource.length > 0
        ? primarySource
        : retrieved.rangeAdherenceLogs.length > 0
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
          `3. Comparison with past records: No gaps flagged in CareFlow medication logs.\n` +
          `4. Next step to discuss with your doctor: Keep confirming doses daily in Today's Medications.`,
        shouldLogToTimeline: false,
        structuredTags: emptyStructuredTags(),
      };
    }
    const items = missed
      .slice(0, 5)
      .map(
        (m) =>
          `${m.medicine_name ?? m.medication_name ?? "Medication"} (${m.status ?? "missed"} on ${String(m.scheduled_at ?? m.scheduled_time ?? m.recorded_at ?? m.dose_time ?? "").slice(0, 10) || "recent"})`,
      )
      .join(", ");
    return {
      mode: "history_recall",
      response:
        `1. Main finding: Missed or skipped doses recorded${dateRange.label ? ` (${dateRange.label})` : ""}: ${items}.\n` +
        `2. What it means in simple words: Some scheduled medicine timings were missed.\n` +
        `3. Comparison with past records: Pulled directly from your medication dose logs.\n` +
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

  if (understand.isFoodDietIntent) {
    const latest = retrieved.reports[0];
    const extData =
      latest && latest.extracted_data && typeof latest.extracted_data === "object"
        ? (latest.extracted_data as Record<string, unknown>)
        : latest && latest.structured_data && typeof latest.structured_data === "object"
          ? (latest.structured_data as Record<string, unknown>)
          : {};
    const metrics = Array.isArray(latest?.extracted_metrics)
      ? (latest.extracted_metrics as Array<Record<string, unknown>>)
      : Array.isArray(extData.extracted_metrics)
        ? (extData.extracted_metrics as Array<Record<string, unknown>>)
        : [];
    const abnormal = metrics.filter((m) => {
      const st = String(m.status ?? "").toUpperCase();
      return st === "HIGH" || st === "LOW";
    });
    const combinedText = [
      ...abnormal.map((m) => `${m.name ?? ""} ${m.status ?? ""}`),
      String(latest?.diagnosis ?? ""),
      ...retrieved.healthMemory.map((m) => `${m.condition_label ?? ""}`),
    ]
      .join(" ")
      .toLowerCase();

    const foodsToEat: string[] = [];
    const foodsToAvoid: string[] = [];
    const notes: string[] = [];

    if (/platelet|low/i.test(combinedText) && /platelet/i.test(combinedText)) {
      foodsToEat.push("Fresh papaya leaf or papaya fruit, pomegranate, kiwi, oranges, and warm lentil soup (dal) to support blood platelets");
      foodsToAvoid.push("Painkillers like ibuprofen/aspirin unless prescribed, junk/oily street food, and alcohol");
      notes.push("low platelets");
    }
    if (/hemoglobin.*high|high.*hemoglobin/i.test(combinedText)) {
      foodsToEat.push("Plenty of plain clean water (8 to 10 glasses a day), cucumber, watermelon, coconut water, and light home-cooked meals");
      foodsToAvoid.push("Extra iron tablets, heavy red meat, smoking, or skipping water");
      notes.push("slightly high hemoglobin");
    } else if (/hemoglobin.*low|anemia|low iron/i.test(combinedText)) {
      foodsToEat.push("Spinach, beetroot, dates, lentils (dal), lemon with meals, and pomegranate to help build red blood cells");
      foodsToAvoid.push("Drinking tea or coffee right after meals (it blocks iron)");
      notes.push("low hemoglobin");
    }
    if (/sugar|glucose|diabet/.test(combinedText)) {
      foodsToEat.push("Green vegetables, salad, oats, whole wheat roti, soaked almonds, and sprouts");
      foodsToAvoid.push("White sugar, sweets, sweet tea, sugary juices, and fried snacks");
      notes.push("blood sugar control");
    }
    if (/wbc|white blood|infection|cold|cough|fever/.test(combinedText)) {
      foodsToEat.push("Warm homemade vegetable soup, turmeric milk, citrus fruits (vitamin C), ginger water, and soft rice/khichdi");
      foodsToAvoid.push("Ice-cold drinks, ice cream, deep-fried oily food, and dusty smoke");
      notes.push("fighting infection or allergy");
    }
    if (/thyroid|tsh/.test(combinedText)) {
      foodsToEat.push("Balanced home meals, Brazil nuts/walnuts, eggs/paneer, and plenty of water");
      foodsToAvoid.push("Taking tea or calcium within 1 hour of morning thyroid tablets");
      notes.push("thyroid care");
    }

    if (foodsToEat.length === 0) {
      foodsToEat.push("Warm home-cooked meals (dal, soft rice or roti), cooked green vegetables, fresh seasonal fruits like papaya or pomegranate, and clean water");
    }
    if (foodsToAvoid.length === 0) {
      foodsToAvoid.push("Deep-fried oily snacks, sugary sodas, spicy outside food, alcohol, and skipping water");
    }

    const reasonText = notes.length > 0
      ? `Based on your saved health records (${Array.from(new Set(notes)).join(", ")}), gentle home food and good water help your body recover smoothly.`
      : "Clean water and simple home-cooked food keep your blood, energy, and stomach healthy.";

    return {
      mode: "general_question",
      response:
        `1. **Foods & Drinks To Take:**\n${foodsToEat.map((f) => `- ${f}.`).join("\n")}\n\n` +
        `2. **Foods & Habits To Avoid:**\n${foodsToAvoid.map((a) => `- ${a}.`).join("\n")}\n\n` +
        `3. **Why This Helps:** ${reasonText}`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  if (understand.isConditionFollowUpIntent && retrieved.reports.length > 0) {
    const latest = retrieved.reports[0];
    const extData =
      latest.extracted_data && typeof latest.extracted_data === "object"
        ? (latest.extracted_data as Record<string, unknown>)
        : latest.structured_data && typeof latest.structured_data === "object"
          ? (latest.structured_data as Record<string, unknown>)
          : {};
    const metrics = Array.isArray(latest.extracted_metrics)
      ? (latest.extracted_metrics as Array<Record<string, unknown>>)
      : Array.isArray(extData.extracted_metrics)
        ? (extData.extracted_metrics as Array<Record<string, unknown>>)
        : [];
    const abnormal = metrics.filter((m) => {
      const st = String(m.status ?? "").toUpperCase();
      return st === "HIGH" || st === "LOW";
    });
    const savedConds = retrieved.healthMemory
      .filter((m) => m.condition_label)
      .map((m) => String(m.condition_label))
      .slice(0, 3);

    const whatYouHave = abnormal.length > 0
      ? abnormal.slice(0, 4).map((m) => {
          const nm = String(m.name ?? "Test");
          const val = `${m.value ?? ""} ${m.unit ?? ""}`.trim();
          const st = String(m.status ?? "");
          const mean = String(m.simple_meaning ?? "").trim();
          return `${nm} is ${st} (${val})${mean ? ` — ${mean}` : ""}`;
        }).join(" ")
      : (latest.diagnosis
          ? `Your report shows ${latest.diagnosis}.`
          : "All major counts read from your latest report look mostly normal.");

    const conditionSummary = savedConds.length > 0
      ? ` Saved health notes also list: ${savedConds.join(", ")}.`
      : "";

    return {
      mode: "history_recall",
      response:
        `1. **Your Current Condition in Simple Words:** ${whatYouHave}${conditionSummary}\n\n` +
        `2. **What It Means:** Your body may be showing mild strain (like dehydration, infection/allergy, or low nutrient stores), and it can usually be managed cleanly with rest, fluids, and a doctor's review.\n\n` +
        `3. **Simple Next Step:** Drink plenty of clean water, eat fresh home food, and share this report during a routine checkup at [Nearest Clinics & Hospitals](clinic:search) if you feel tired, feverish, or weak.`,
      shouldLogToTimeline: false,
      structuredTags: emptyStructuredTags(),
    };
  }

  const recentHadReportUpload = retrieved.recentLogsDesc
    .slice(0, 3)
    .some((l) => {
      const tags = l.structured_tags as Record<string, unknown> | null;
      return (
        Boolean(tags?.report_id || tags?.extraction_id || tags?.storage_path) ||
        /\buploaded\b.*\b(?:report|pdf|png|jpg|jpeg)\b/i.test(
          String(l.raw_message ?? ""),
        )
      );
    });
  const isReportQuestionOrFollowUp =
    /\b(report|lab|blood|cbc|thyroid|prescription|bill|receipt|upload|scan|result|values?|metrics?)\b/.test(
      lower,
    ) ||
    /\b(what\s+(?:does\s+|did\s+)?(?:it|this|that)\s+say|what\s+it\s+say|what\s+is\s+in\s+(?:it|this)|what'?s\s+in\s+(?:it|this)|read\s+(?:it|this)|explain\s+(?:it|this)|summari[sz]e(?:\s+(?:it|this))?|tell\s+me\s+about\s+(?:it|this))\b/.test(
      lower,
    ) ||
    (recentHadReportUpload && lower.length <= 65);

  if (isReportQuestionOrFollowUp && retrieved.reports.length > 0) {
    const latest = retrieved.reports[0];
    const extData =
      latest.extracted_data && typeof latest.extracted_data === "object"
        ? (latest.extracted_data as Record<string, unknown>)
        : latest.structured_data && typeof latest.structured_data === "object"
          ? (latest.structured_data as Record<string, unknown>)
          : {};
    const metrics = Array.isArray(latest.extracted_metrics)
      ? (latest.extracted_metrics as Array<Record<string, unknown>>)
      : Array.isArray(extData.extracted_metrics)
        ? (extData.extracted_metrics as Array<Record<string, unknown>>)
        : [];
    const abnormal = metrics.filter((m) => {
      const st = String(m.status ?? "").toUpperCase();
      return st === "HIGH" || st === "LOW";
    });
    const meds = Array.isArray(latest.medicines)
      ? (latest.medicines as Array<Record<string, unknown>>)
      : Array.isArray(extData.medicines)
        ? (extData.medicines as Array<Record<string, unknown>>)
        : [];
    const labName = String(latest.lab_name ?? "").trim();

    const summaryText = metrics.length > 0
      ? (abnormal.length > 0
          ? `Your report${labName ? ` from **${labName}**` : ""} (${latest.report_date ?? ""}) shows ${abnormal.length} item${abnormal.length === 1 ? "" : "s"} out of range, while ${metrics.length - abnormal.length} other counts are normal.`
          : `Good news — all ${metrics.length} test values in your report${labName ? ` from **${labName}**` : ""} look normal.`)
      : String(latest.plain_summary ?? "").trim() || `Report "${latest.file_name}" is saved cleanly.`;

    const attentionLines: string[] = [];
    for (const m of abnormal.slice(0, 5)) {
      const mVal = `${m.value ?? "-"} ${m.unit ?? ""}`.trim();
      const mRef = m.normal_range ? ` (Normal: ${m.normal_range})` : "";
      const mMean = m.simple_meaning ? ` — ${m.simple_meaning}` : "";
      attentionLines.push(`- **${m.name ?? "Test"}:** ${mVal} — **${m.status}**${mRef}${mMean}`);
    }
    for (const med of meds.slice(0, 4)) {
      const mn = String(med.name ?? "").trim();
      if (mn) {
        const dInfo = [med.dosage, med.timing, med.duration].filter(Boolean).join(", ");
        attentionLines.push(`- [${mn}](medicine:${encodeURIComponent(mn)})${dInfo ? ` (${dInfo})` : ""}`);
      }
    }
    if (attentionLines.length === 0) {
      attentionLines.push(
        metrics.length > 0
          ? "- No abnormal values were flagged in this report."
          : `- ${String(latest.raw_text ?? extData.raw_text ?? "Open the report card above to inspect details.").slice(0, 300)}`,
      );
    }

    const nextStep = abnormal.length > 0
      ? "Drink clean water, rest well, and share this report with a doctor at [Nearest Clinics & Hospitals](clinic:search)."
      : "Keep drinking water and eating healthy home meals.";

    return {
      mode: "history_recall",
      response:
        `1. **What Happened (Simple Summary):** ${summaryText}\n\n` +
        `2. **Items That Need Attention:**\n${attentionLines.join("\n")}\n\n` +
        `3. **Simple Next Step:** ${nextStep}`,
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

  // Never return a generic "drink clean water / take it easy / ask your doctor"
  // sick-care template for unrecognized messages or AI failures.
  return null;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  let parsedRequestMessage = "";
  let parsedLogDate = new Date().toISOString().split("T")[0];
  let fallbackUnderstand: UnderstandResult | null = null;
  let fallbackDigest: ReturnType<typeof buildPersonalHealthDigest> | null = null;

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
    const actionMode = String(body.action ?? body.mode ?? "").trim().toLowerCase();
    const message = (
      body.message ||
      body.symptoms ||
      body.dictated_notes ||
      ""
    ).toString().trim();
    parsedRequestMessage = message;

    // ── MODE A: PRE-VISIT SYMPTOM TRIAGE ───────────────────────────────────────
    if (actionMode === "symptom_triage") {
      const symptomsInput = (body.symptoms ?? message).toString().trim();
      const bodyArea = (body.body_area ?? "General").toString().trim() || "General";
      const dependentId = body.dependent_id ? String(body.dependent_id) : null;
      const triageUnderstand = stage1Understand({
        message: `${bodyArea} ${symptomsInput}`,
        explicitTargetDate: null,
        explicitStartDate: null,
        explicitEndDate: null,
        locationBody: body.location,
        now: new Date(),
      });

      const isRedFlag =
        triageUnderstand.hasRedFlagTerms ||
        /\b(chest pain|shortness of breath|trouble breathing|difficulty breathing|unconscious|severe bleeding|stroke|slurred speech|face droop|seizure|not breathing)\b/i.test(
          symptomsInput,
        );
      const specialty =
        triageUnderstand.specialtyHint ||
        (/chest|heart/i.test(bodyArea)
          ? "Cardiology"
          : /skin/i.test(bodyArea)
            ? "Dermatology"
            : /joint|bone|back|leg|arm/i.test(bodyArea)
              ? "Orthopedics"
              : /ear|nose|throat|head/i.test(bodyArea)
                ? "ENT"
                : /stomach|abdomen|digest/i.test(bodyArea)
                  ? "Gastroenterology"
                  : "General Physician");

      const triageSteps = isRedFlag
        ? [
            "1. Call Emergency Ambulance 108 or 112 right away and alert your emergency contact.",
            "2. Sit or lie down calmly in a safe spot and do not drive yourself to the hospital.",
            "3. Keep your phone nearby and head to the nearest emergency hospital listed below.",
          ]
        : [
            `1. Your ${bodyArea.toLowerCase()} symptoms fit an in-person checkup with a ${specialty} doctor.`,
            "2. Drink clean water, rest well, and avoid taking unprescribed painkillers before your visit.",
            "3. Tap one of the nearby approved clinics below to book an in-clinic visit.",
          ];

      // Geo-match nearby approved physical clinics
      const clinicsRows = await safeQueryRows(
        "clinics",
        supabaseClient
          .from("clinics")
          .select("id, name, address, city, phone, clinic_type, latitude, longitude, rating, status, is_approved")
          .or("status.eq.approved,is_approved.eq.true")
          .limit(30),
      );

      const uLat = Number(body.location?.latitude ?? NaN);
      const uLng = Number(body.location?.longitude ?? NaN);
      const uCity = String(body.location?.city ?? "").trim().toLowerCase();

      const matchedClinics = clinicsRows
        .map((c) => {
          const cLat = Number(c.latitude ?? NaN);
          const cLng = Number(c.longitude ?? NaN);
          const distKm =
            Number.isFinite(uLat) &&
            Number.isFinite(uLng) &&
            Number.isFinite(cLat) &&
            Number.isFinite(cLng)
              ? Math.round(
                  (6371 *
                    2 *
                    Math.asin(
                      Math.sqrt(
                        Math.sin(((cLat - uLat) * Math.PI) / 360) ** 2 +
                          Math.cos((uLat * Math.PI) / 180) *
                            Math.cos((cLat * Math.PI) / 180) *
                            Math.sin(((cLng - uLng) * Math.PI) / 360) ** 2,
                      ),
                    )) *
                    10,
                ) / 10
              : null;
          return {
            id: c.id,
            name: c.name ?? "CareFlow Clinic",
            address: c.address ?? "",
            city: c.city ?? "",
            phone: c.phone ?? "",
            clinic_type: c.clinic_type ?? "",
            distance_km: distKm,
            rating: c.rating ?? 0,
            _cityMatch:
              uCity.length > 0 &&
              String(c.city ?? "").toLowerCase().includes(uCity)
                ? 0
                : 1,
          };
        })
        .sort((a, b) => {
          if (a.distance_km != null && b.distance_km != null) {
            return a.distance_km - b.distance_km;
          }
          if (a.distance_km != null) return -1;
          if (b.distance_km != null) return 1;
          return a._cityMatch - b._cityMatch;
        })
        .slice(0, 5);

      let triageLogId: string | null = null;
      try {
        const { data: savedTriage } = await supabaseClient
          .from("symptom_triage_logs")
          .insert({
            patient_id: patientId,
            dependent_id: dependentId,
            symptoms_input: symptomsInput,
            body_area: bodyArea,
            is_red_flag: isRedFlag,
            recommended_specialty: specialty,
            triage_steps: triageSteps,
            matched_clinic_ids: matchedClinics.map((c) => c.id),
          })
          .select("id")
          .maybeSingle();
        if (savedTriage?.id) triageLogId = String(savedTriage.id);
      } catch (triageErr) {
        console.error("[careflow-health-chat] Triage log insert note:", triageErr);
      }

      return jsonResponse({
        is_error: false,
        mode: "symptom_triage",
        is_red_flag: isRedFlag,
        body_area: bodyArea,
        recommended_specialty: specialty,
        triage_steps: triageSteps,
        matched_clinics: matchedClinics,
        nearby_hospitals: matchedClinics,
        log_id: triageLogId,
        response: triageSteps.join("\n"),
      });
    }

    // ── MODE B: DOCTOR SPEAK-TO-PRESCRIBE STRUCTURING ──────────────────────────
    if (actionMode === "speak_to_prescribe") {
      const dictatedNotes = (body.dictated_notes ?? message).toString().trim();
      if (!dictatedNotes) {
        return jsonResponse({ error: "dictated_notes is required." }, 400);
      }

      const geminiApiKey = Deno.env.get("GEMINI_API_KEY")?.trim();
      let structuredMeds: Array<Record<string, string>> = [];
      let patientCareSteps: string[] = [];
      let parsedDiagnosis = String(body.diagnosis ?? "").trim();

      if (geminiApiKey) {
        try {
          const spPrompt =
            "Convert a doctor's raw dictated clinical notes into strict JSON with: " +
            '{"diagnosis": "...", "structured_medicines": [{"medicine_name": "...", "dosage": "...", "frequency": "1-0-1", "timing": "After Food", "duration": "5 Days", "instructions": "..."}], ' +
            '"patient_numbered_care_steps": ["1. Plain 5th-grade home-care step...", "2. ..."]}. ' +
            "Use simple everyday English in patient_numbered_care_steps with zero medical jargon.";
          const gResult = await callGeminiWithFallback(
            geminiApiKey,
            {
              systemInstruction: { parts: [{ text: spPrompt }] },
              contents: [{ role: "user", parts: [{ text: dictatedNotes }] }],
              generationConfig: {
                responseMimeType: "application/json",
                temperature: 0.2,
              },
            },
            {
              maxAttempts: 2,
              perCallTimeoutMs: 8000,
              deadlineMs: Date.now() + 12000,
              maxOutputTokens: 2048,
            },
          );
          if (gResult && gResult.text && !gResult.isTruncated && !gResult.isBlocked) {
            const p = JSON.parse(stripJsonFences(gResult.text));
            if (Array.isArray(p.structured_medicines)) {
              structuredMeds = p.structured_medicines.map(
                (m: Record<string, unknown>) => ({
                  medicine_name: String(m.medicine_name ?? "").trim(),
                  dosage: String(m.dosage ?? "1 tablet").trim(),
                  frequency: String(m.frequency ?? "1-0-1").trim(),
                  timing: String(m.timing ?? "After Food").trim(),
                  duration: String(m.duration ?? "5 Days").trim(),
                  instructions: String(m.instructions ?? "Take after food").trim(),
                }),
              ).filter((m: Record<string, string>) => m.medicine_name.length > 0);
            }
            if (Array.isArray(p.patient_numbered_care_steps)) {
              patientCareSteps = p.patient_numbered_care_steps
                .map((s: unknown) => String(s ?? "").trim())
                .filter(Boolean);
            }
            if (!parsedDiagnosis && p.diagnosis) {
              parsedDiagnosis = String(p.diagnosis).trim();
            }
          }
        } catch (spErr) {
          console.error("[careflow-health-chat] Speak-to-prescribe fallback:", spErr);
        }
      }

      // Deterministic parser fallback if Gemini is unavailable or returned partial output
      if (structuredMeds.length === 0) {
        const clauses = dictatedNotes
          .split(/[.;\n]+|\band\b/i)
          .map((c) => c.trim())
          .filter(Boolean);
        for (const clause of clauses) {
          const medMatch = clause.match(
            /(?:prescribe|give|take|start|tab(?:let)?\.?|cap(?:sule)?\.?|syp\.?)?\s*([A-Z][A-Za-z0-9-]+(?:\s+\d+(?:\s*mg|\s*ml)?)?)/i,
          );
          const candidate = medMatch?.[1]?.trim() ?? "";
          if (
            candidate.length >= 3 &&
            !/^(rest|drink|avoid|warm|gargle|steam|follow|review|patient|has|with)$/i.test(
              candidate.split(" ")[0],
            )
          ) {
            const freq = /thrice|three times|1-1-1|tid/i.test(clause)
              ? "1-1-1"
              : /once|1-0-0|0-0-1|od|night|bedtime/i.test(clause)
                ? (/night|bedtime/i.test(clause) ? "0-0-1" : "1-0-0")
                : "1-0-1";
            const timing = /before\s+food|empty\s+stomach/i.test(clause)
              ? "Before Food"
              : "After Food";
            const durMatch = clause.match(/(\d+)\s*(day|days|week|weeks)/i);
            const duration = durMatch
              ? `${durMatch[1]} ${durMatch[2].toLowerCase().startsWith("w") ? "Weeks" : "Days"}`
              : "5 Days";
            const doseMatch = clause.match(/(\d+\s*(?:mg|ml|mcg|g))/i);
            structuredMeds.push({
              medicine_name: candidate,
              dosage: doseMatch ? doseMatch[1] : "1 tablet",
              frequency: freq,
              timing,
              duration,
              instructions: `${freq} • ${timing} • ${duration}`,
            });
          }
        }
      }

      if (patientCareSteps.length === 0) {
        patientCareSteps = [
          "1. Take every prescribed medicine on time as written, without skipping doses.",
          "2. Drink plenty of clean water and eat warm, simple home-cooked meals.",
          "3. Rest well and contact your clinic if symptoms worsen or do not improve.",
        ];
      }

      return jsonResponse({
        is_error: false,
        mode: "speak_to_prescribe",
        dictated_notes: dictatedNotes,
        diagnosis: parsedDiagnosis,
        structured_medicines: structuredMeds,
        patient_numbered_care_steps: patientCareSteps,
        response: patientCareSteps.join("\n"),
      });
    }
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
    // Auto-detect English, Telugu, or Hindi directly from user message (zero visible selector chips!)
    const language = detectMessageLanguage(message, normalizeLanguage(body.language));
    const detailLevel = normalizeDetailLevel(body.detail_level);
    const editLogId = body.edit_log_id
      ? body.edit_log_id.toString().trim()
      : null;

    if (!message) {
      return jsonResponse({ error: "Message is required." }, 400);
    }

    const requestStartMs = Date.now();
    const routerStartMs = Date.now();
    const now = new Date();
    const istParts = getIstDateParts(now);
    const nowIso = now.toISOString();
    const todayStr = istParts.istDateStr;
    const logDate = explicitTargetDate || todayStr;
    parsedLogDate = logDate;
    const effectiveCurrentTime = `${istParts.formattedTime12} (IST), ${istParts.formattedFullDate}`;

    // =========================================================================
    // FAST INTENT ROUTER (instant <200ms replies, zero stale 30-day memory!)
    // =========================================================================
    const fastMatch = !editLogId ? classifyFastRoute(message) : null;
    const routerMs = Date.now() - routerStartMs;
    if (fastMatch) {
      let fastReply = "";
      let fastMode = "casual_chat";
      let fastRoute: ChatRoute = fastMatch.route;
      let resolvedCount = 0;

      if (fastMatch.route === "instant_time") {
        fastReply = buildInstantTimeReply(istParts, language);
        fastMode = "general_question";
      } else if (fastMatch.route === "instant_greeting") {
        const prof = await safeQuerySingle(
          "profiles(first_name)",
          supabaseClient
            .from("profiles")
            .select("full_name")
            .eq("id", patientId)
            .maybeSingle(),
        );
        const firstName = extractFirstName(prof?.full_name);
        fastReply = buildInstantGreetingReply(firstName, istParts, language);
      } else if (fastMatch.route === "instant_small_talk") {
        const prof = await safeQuerySingle(
          "profiles(first_name)",
          supabaseClient
            .from("profiles")
            .select("full_name")
            .eq("id", patientId)
            .maybeSingle(),
        );
        const firstName = extractFirstName(prof?.full_name);
        fastReply = buildInstantSmallTalkReply(
          fastMatch.smallTalkKind ?? "ack",
          firstName,
          language,
        );
      } else if (fastMatch.route === "today_medicines") {
        fastMode = "history_recall";
        const istStartUtc = new Date(`${istParts.istDateStr}T00:00:00+05:30`).toISOString();
        const istEndUtc = new Date(`${istParts.istDateStr}T23:59:59+05:30`).toISOString();
        const [rems, doses] = await Promise.all([
          safeQueryRows(
            "medication_reminders(fast)",
            supabaseClient
              .from("medication_reminders")
              .select("medicine_name, dosage, meal_instruction, reminder_times, start_date, end_date, is_active")
              .eq("patient_id", patientId)
              .order("updated_at", { ascending: false })
              .limit(30),
          ),
          safeQueryRows(
            "medication_dose_logs(fast)",
            supabaseClient
              .from("medication_dose_logs")
              .select("medicine_name, status, scheduled_at")
              .eq("patient_id", patientId)
              .is("superseded_at", null)
              .gte("scheduled_at", istStartUtc)
              .lte("scheduled_at", istEndUtc)
              .limit(40),
          ),
        ]);
        fastReply = buildTodayMedicinesReply({
          reminders: rems,
          doseLogs: doses,
          ist: istParts,
          language,
        });
      } else if (fastMatch.route === "memory_resolved") {
        fastMode = "health_update";
        const kw = sanitizePostgrestFilterValue(fastMatch.resolvedKeyword ?? "");
        let resolvedAlertCount = 0;
        if (kw.length >= 3 && kw !== "doctor_visit" && kw !== "alert") {
          const { data: matchedRows } = await supabaseClient
            .from("careflow_patient_health_memory")
            .select("id, condition_label")
            .eq("patient_id", patientId)
            .eq("is_active", true)
            .ilike("condition_label", `%${kw}%`)
            .limit(10);
          if (Array.isArray(matchedRows) && matchedRows.length > 0) {
            const ids = matchedRows.map((r) => String(r.id));
            await supabaseClient
              .from("careflow_patient_health_memory")
              .update({
                is_active: false,
                last_updated_at: nowIso,
                notes: `Marked resolved by patient on ${istParts.istDateStr}`,
              })
              .eq("patient_id", patientId)
              .in("id", ids);
            resolvedCount = ids.length;
          }
        }
        // Conversational resolution of stale early_risk_alerts ("My hemoglobin is normal now", "I already visited the doctor")
        if (fastMatch.resolvesAlert || kw === "doctor_visit" || kw === "alert") {
          try {
            const { data: openAlerts } = await supabaseClient
              .from("early_risk_alerts")
              .select("id, risk_category, plain_summary, marker_comparison, status")
              .eq("patient_id", patientId)
              .in("status", ["active", "booked"])
              .limit(20);
            if (Array.isArray(openAlerts) && openAlerts.length > 0) {
              const targetIds = openAlerts
                .filter((a) => {
                  if (kw === "doctor_visit" || kw === "alert") return true;
                  const hay = `${a.risk_category ?? ""} ${a.plain_summary ?? ""} ${JSON.stringify(a.marker_comparison ?? [])}`.toLowerCase();
                  return hay.includes(kw);
                })
                .map((a) => String(a.id));
              if (targetIds.length > 0) {
                await supabaseClient
                  .from("early_risk_alerts")
                  .update({
                    status: "resolved",
                    resolved_at: nowIso,
                    resolution_note: fastMatch.visitedDoctor
                      ? "Patient visited doctor (confirmed in CareFlow AI)"
                      : `Patient marked ${kw} normal/resolved in CareFlow AI`,
                  })
                  .eq("patient_id", patientId)
                  .in("id", targetIds);
                resolvedAlertCount = targetIds.length;
                resolvedCount += resolvedAlertCount;
              }
            }
          } catch (_) {}
        }
        fastReply = resolvedAlertCount > 0
          ? (language === "te"
              ? "చాలా మంచి వార్త! మీ పాత హెల్త్ అలర్ట్‌ను పూర్తయినట్లుగా మార్క్ చేశాను. ఇకపై Book Now చూపించదు."
              : language === "hi"
                ? "बहुत अच्छी खबर! मैंने आपके पुराने हेल्थ अलर्ट को ठीक/हल हुआ मार्क कर दिया है। अब Book Now नहीं दिखेगा।"
                : fastMatch.visitedDoctor
                  ? "Glad you visited the doctor! I marked your open health alert as resolved so it will not repeat Book Now."
                  : `Glad to hear your ${kw} is better! I marked your open health alert as resolved so it will not repeat Book Now.`)
          : resolvedCount > 0
            ? (language === "te"
                ? `చాలా మంచి వార్త! మీ పాత "${fastMatch.resolvedKeyword}" నోట్‌ను ముగిసినట్లుగా అప్‌డేట్ చేశాను.`
                : language === "hi"
                  ? `बहुत अच्छी खबर! मैंने आपके पुराने "${fastMatch.resolvedKeyword}" नोट को ठीक हुआ मार्क कर दिया है।`
                  : `Glad to hear that! I marked your past "${fastMatch.resolvedKeyword}" note as resolved so it will not come up anymore.`)
            : (language === "te"
                ? "చాలా మంచి వార్త! మీరు బాగున్నందుకు సంతోషంగా ఉంది."
                : language === "hi"
                  ? "बहुत अच्छी खबर! यह जानकर खुशी हुई कि आप बेहतर महसूस कर रहे हैं।"
                  : "Glad to hear you are feeling better!");
      }

      const fastTags = {
        ...emptyStructuredTags(),
        mode: fastMode,
        route: fastRoute,
        person_scope: "first_person",
        is_third_person: false,
        is_timeline_event: false,
      };
      const saveFastRes = await withQueryTimeout(
        "careflow_ai_daily_logs(fast_insert)",
        supabaseClient
          .from("careflow_ai_daily_logs")
          .insert({
            patient_id: patientId,
            log_date: todayStr,
            raw_message: message,
            ai_reply: fastReply,
            structured_tags: fastTags,
          })
          .select()
          .maybeSingle(),
      );
      const savedFastLog =
        saveFastRes && !saveFastRes.error
          ? (saveFastRes.data as Record<string, unknown> | null)
          : null;
      const elapsedMs = Date.now() - requestStartMs;

      console.log(
        JSON.stringify({
          fn: "careflow-health-chat",
          event: "timing",
          route: fastRoute,
          language,
          model: "none",
          status: 200,
          router_ms: routerMs,
          db_fetch_ms: 0,
          llm_attempt_ms: 0,
          total_ms: elapsedMs,
          fallback_reason: null,
        }),
      );

      return jsonResponse({
        is_error: false,
        route: fastRoute,
        elapsed_ms: elapsedMs,
        mode: fastMode,
        language,
        detected_language: language,
        detail_level: detailLevel,
        person_scope: "first_person",
        response: fastReply,
        reply: fastReply,
        intent: fastMode,
        log_to_timeline: false,
        should_log_to_timeline: false,
        symptoms: [],
        severity: "",
        triggers: [],
        mentioned_medications: [],
        vitals: [],
        health_summary: "",
        memory_updates: [],
        structured_tags: fastTags,
        saved_memories: [],
        recommended_doctors: [],
        nearby_hospitals: [],
        medicine_info: [],
        is_emergency: false,
        emergency_info: null,
        log_date: todayStr,
        saved_log: savedFastLog,
        persistence: {
          storage_saved: false,
          db_saved: Boolean(savedFastLog),
          memory_saved: true,
          chat_saved: Boolean(savedFastLog),
          log_saved: false,
          log_id: savedFastLog?.id ?? null,
          memory_count: resolvedCount,
          error: null,
        },
      });
    }

    // STAGE 1: UNDERSTAND
    const explicitHistory = isExplicitHistoryQuery(message);
    const understand = stage1Understand({
      message,
      explicitTargetDate,
      explicitStartDate,
      explicitEndDate,
      locationBody: body.location,
      now,
    });
    fallbackUnderstand = understand;

    // STAGE 2: RETRIEVE (with non-PHI timing measurement)
    const dbFetchStartMs = Date.now();
    const retrievedRaw = await stage2Retrieve({
      supabaseClient,
      patientId,
      understand,
      userMessage: message,
    });
    const dbFetchMs = Date.now() - dbFetchStartMs;

    // Apply 14/30-day freshness guard to health memory & living AI memory so
    // stale colds/one-off allergies never leak into unrelated prompts.
    const freshHealthMem = filterFreshMemories(retrievedRaw.healthMemory, {
      userMessage: message,
      explicitHistory,
      now,
    });
    const freshAiMem = filterFreshMemories(retrievedRaw.memories, {
      userMessage: message,
      explicitHistory,
      now,
    });
    // Use ONLY today's (IST) chat turns unless user explicitly asks about past history.
    const todayOnlyLogsChrono = retrievedRaw.firstPersonLogsChrono.filter(
      (l) => String(l.log_date ?? "") === todayStr,
    );
    const retrieved = {
      ...retrievedRaw,
      healthMemory: freshHealthMem.fresh,
      memories: freshAiMem.fresh,
      firstPersonLogsChrono: explicitHistory
        ? retrievedRaw.firstPersonLogsChrono
        : todayOnlyLogsChrono,
      recentLogsChrono: explicitHistory
        ? retrievedRaw.recentLogsChrono
        : retrievedRaw.recentLogsChrono.filter(
            (l) => String(l.log_date ?? "") === todayStr,
          ),
    };
    const datedStaleNotes = [
      ...freshHealthMem.datedHistoryNotes,
      ...freshAiMem.datedHistoryNotes,
    ];
    const personalDigest = buildPersonalHealthDigest(retrieved, todayStr);
    fallbackDigest = personalDigest;

    // STAGE 3: RESPOND
    // Permanent multi-report vault matching: when user asks by category (urine, thyroid, blood,
    // prescription, imaging, bill) or lifetime history ("from childhood", "all my reports"),
    // include ALL matching records instead of capping at the latest 10!
    const lowerPromptMsg = message.toLowerCase();
    const vaultCategoriesRequested: string[] = [];
    if (/\b(urine|urinalysis|pus\s*cell)\b/i.test(lowerPromptMsg)) vaultCategoriesRequested.push("urine");
    if (/\b(thyroid|tsh|t3|t4)\b/i.test(lowerPromptMsg)) vaultCategoriesRequested.push("thyroid");
    if (/\b(blood|cbc|hemoglobin|haemoglobin|platelet|hba1c|sugar|glucose|lipid|liver|kidney)\b/i.test(lowerPromptMsg)) vaultCategoriesRequested.push("blood");
    if (/\b(prescription|rx|medicines?\s+history|past\s+medicines?)\b/i.test(lowerPromptMsg)) vaultCategoriesRequested.push("prescription");
    if (/\b(x-?ray|mri|ct\s*scan|ultrasound|scan|imaging)\b/i.test(lowerPromptMsg)) vaultCategoriesRequested.push("imaging");
    if (/\b(bill|receipt|invoice|expense|cost)\b/i.test(lowerPromptMsg)) vaultCategoriesRequested.push("bill");
    const wantsAllHistory = /\b(all\s+my|every\s+report|childhood|since\s+child|whole\s+history|complete\s+history|full\s+history|from\s+beginning|over\s+the\s+years|lifetime|timeline)\b/i.test(lowerPromptMsg);

    const matchesVaultFilter = (r: Record<string, unknown>) => {
      if (wantsAllHistory) return true;
      if (vaultCategoriesRequested.length === 0) return false;
      const cat = String(r.report_category ?? "").toLowerCase();
      if (cat && vaultCategoriesRequested.includes(cat)) return true;
      const hay = `${r.title ?? ""} ${r.report_type ?? ""} ${r.file_name ?? ""} ${r.diagnosis ?? ""} ${r.diagnosis_summary ?? ""} ${r.plain_summary ?? ""}`.toLowerCase();
      return vaultCategoriesRequested.some((c) => hay.includes(c));
    };

    const selectedReportsMeta =
      wantsAllHistory || vaultCategoriesRequested.length > 0
        ? retrieved.reportsMeta.filter(matchesVaultFilter)
        : retrieved.reportsMeta.slice(0, 6);
    const selectedReportExtractions =
      wantsAllHistory || vaultCategoriesRequested.length > 0
        ? retrieved.reports.filter(matchesVaultFilter)
        : retrieved.reports.slice(0, 6);

    // Keep prompt payloads compact so serialization never bloats LLM latency
    const promptReportsMeta = selectedReportsMeta.map((r) => ({
      id: r.id,
      title: r.title,
      category: r.report_category || r.report_type,
      report_date: r.report_date,
      age: r.patient_age_at_report,
      doctor: r.doctor_name,
      lab: r.clinic_or_lab_name || r.lab_name,
      diagnosis: r.diagnosis_summary || r.diagnosis,
      medicines: r.medicines_json || r.medicines,
      summary: r.summary,
    }));
    const promptReportExtractions = selectedReportExtractions.map((r) => ({
      id: r.id,
      file_name: r.file_name,
      category: r.report_category || r.report_type,
      report_date: r.report_date,
      age: r.patient_age_at_report,
      doctor: r.doctor_name,
      lab: r.clinic_or_lab_name || r.lab_name,
      diagnosis: r.diagnosis_summary || r.diagnosis,
      medicines: r.medicines_json || r.medicines,
      plain_summary: r.plain_summary,
      flagged_findings: r.flagged_findings,
      extracted_metrics: Array.isArray(r.extracted_metrics)
        ? r.extracted_metrics.slice(0, 20)
        : r.extracted_metrics,
    }));
    const systemPrompt = `You are CareFlow AI, a calm, clear health assistant connected to the patient's verified SQL health records.

PIPELINE CONTRACT (UNDERSTAND -> RETRIEVE -> RESPOND -> UPDATE & SAVE):
- Current Date: ${todayStr}
- Current Timestamp: ${effectiveCurrentTime}
- Active Date Filter: ${understand.dateRange.label || explicitTargetDate || "None"}
- Detected Person Scope: ${understand.personScope}
- Personal Health Summary Intent: ${understand.isPersonalHealthSummaryIntent}

FIRST-PERSON-ONLY MEMORY & TIMELINE RULE (CRITICAL):
- When Detected Person Scope is "third_person" (asking about sister, brother, friend, mother, father, one girl, a girl, someone, he/she, for her/him):
  * Answer kindly and helpfully in plain 5th-grade language for that other person.
  * You MUST set "log_to_timeline": false, "symptoms": [], "triggers": [], "mentioned_medications": [], "memory_updates": []!
  * NEVER save anything about another person into the signed-in patient's health memory or symptom timeline.
  * Do NOT apply the signed-in user's own conditions/allergies to the third person unless requested.
- When Detected Person Scope is "first_person" and the user shares personal symptoms, chronic conditions, allergies, or vitals:
  * Extract them cleanly into "symptoms" and "memory_updates" and set "log_to_timeline": true with "mode": "health_update".

VERIFIED PERSONAL HEALTH DIGEST (VERIFIED FIRST-PERSON DATABASE RECORDS ONLY):
${JSON.stringify(personalDigest.digestJson)}

LAYER 1 (IDENTITY & PERMANENT HEALTH MEMORY):
- Profile: ${JSON.stringify(retrieved.patientProfile)}
- Living Memory (careflow_ai_memory): ${JSON.stringify(retrieved.memories)}
- Permanent Health Condition Memory (careflow_patient_health_memory): ${JSON.stringify(retrieved.healthMemory)}
- Patient Conditions: ${JSON.stringify(retrieved.conditions)}
- Patient Allergies: ${JSON.stringify(retrieved.allergies)}
- Medical History Questionnaire: ${JSON.stringify(retrieved.medicalHistory)}

LAYER 2 (TIMELINE & CLINICAL RECORDS - VERIFIED FIRST-PERSON ONLY):
- Recent First-Person Daily Logs: ${JSON.stringify(retrieved.firstPersonLogsChrono)}
- Target Date Logs: ${JSON.stringify(retrieved.targetDateLogs)}
- Date-Range Logs: ${JSON.stringify(retrieved.rangeLogs)}
- Doctor Consultations: ${JSON.stringify(retrieved.consultations)}
- Consultation Vitals: ${JSON.stringify(retrieved.vitals)}
- Active/Historical Prescriptions: ${JSON.stringify(retrieved.prescriptions)}
- Medication Reminders (primary, with IST end_date): ${JSON.stringify(retrieved.medicationReminders)}
- Medication Dose Logs (primary taken/missed): ${JSON.stringify(retrieved.medicationDoseLogs.slice(0, 40))}
- Date-Range Medication Dose Logs: ${JSON.stringify(retrieved.rangeMedicationDoseLogs.slice(0, 40))}
- Follow-ups: ${JSON.stringify(retrieved.followups)}
- Early Risk Alerts: ${JSON.stringify(retrieved.earlyRiskAlerts)}
- Recent Symptom Triage Logs: ${JSON.stringify(retrieved.symptomTriageLogs)}
- Legacy Scheduled Doses (fallback): ${JSON.stringify(retrieved.scheduledDoses)}
- Legacy Medication Adherence (fallback): ${JSON.stringify(retrieved.adherenceLogs)}
- Date-Range Consultations/Prescriptions/Adherence: ${JSON.stringify({ consultations: retrieved.rangeConsultations, prescriptions: retrieved.rangePrescriptions, adherence: retrieved.rangeAdherenceLogs })}

LAYER 3 (VERIFIED REPORTS & DETERMINISTIC BIOMARKER TRENDS):
- Report Records (careflow_reports): ${JSON.stringify(promptReportsMeta)}
- Report Extractions (careflow_report_extractions, newest 10 compact, rejected excluded): ${JSON.stringify(promptReportExtractions)}
- Verified Cross-Date Biomarker Trends (canonical units ONLY): ${JSON.stringify(retrieved.biomarkerTrends)}
- Date-Range Reports: ${JSON.stringify(retrieved.rangeReports.slice(0, 10))}

INTERNAL VERIFIED MEDICINE CATALOGUE MATCHES (PMBI):
- Verified Catalogue Matches: ${JSON.stringify(retrieved.medicineMatches)}

NEARBY APPROVED DOCTORS & CLINICS:
- Ranked Doctor Matches: ${JSON.stringify(retrieved.recommendedDoctors)}
- Nearest Approved Hospitals & Clinics (with phone numbers & distance): ${JSON.stringify(retrieved.nearbyClinics)}

LANGUAGE, READING LEVEL & TRAFFIC-LIGHT RULES (MANDATORY):
- ${languageInstruction(language)}
- ${detailLevelInstruction(detailLevel)}
- Match length to the question: 1–2 short lines for simple questions/greetings; crisp left-aligned numbered points (1–2 plain sentences each) only for health/report explanations.
- Do NOT mention stale past colds, fevers, or one-off allergy notes unless explicitly present in Layer 1 below. Whenever referencing an older note (with \`_needs_active_check: true\`), ALWAYS state its exact saved date and how many days ago it was logged, and ask if it is still active or resolved.
- Aged/Historical notes flagged for check: ${JSON.stringify(datedStaleNotes)}
- ALWAYS write in very simple, everyday words and short numbered statements so children, young adults, and elderly users understand effortlessly.
- When citing ANY saved lab value, vital, or trend, cite the exact saved date and value in bracket format like \`[2026-12-11: 12.1 g/dL]\` and compare trends over time using Verified Cross-Date Biomarker Trends. Never compare readings whose units differ.
- Frame findings clearly with a calm traffic-light tone: **Normal**, **Worth Watching**, or **See a Doctor Soon**.
- NEVER use complex medical jargon or clumsy long paragraphs (say "high blood sugar" instead of "hyperglycemia", "throat infection" instead of "acute pharyngitis", "swelling" instead of "edema", "high blood pressure" instead of "hypertension", "low red blood cells" instead of "anemia").
- ONLY answer what the user actually asked—do not dump extra unrelated explanations unless the user explicitly asks for more details.
- NEVER include internal logging or status phrases like "Logged health details", "Moderate symptom", or "Verified and saved health" inside your reply text.
- Whenever you mention any helpful OTC medicine (e.g. Dolo 650, Paracetamol, Cetirizine, ORS, Pantoprazole, Ibuprofen), wrap it as \`[Medicine Name](medicine:URL_ENCODED_NAME)\`.
- Whenever recommending hospital/clinic care, include \`[Nearest Clinics & Hospitals](clinic:search)\` or \`[Certified Gynecology Clinics](clinic:Gynecology)\` AND mention the closest hospital's name & phone number if available in NEARBY APPROVED HOSPITALS & CLINICS.
- For ANY symptom, injury, health question, or emergency, structure "response" cleanly with **bold headings** in this exact order:
  * Personal Health Summary ("say what about me", "what is my overall health", "what did I get today", "my status", "my summary", "my profile", "what do I have"):
    Use ONLY verified first-person database records from VERIFIED PERSONAL HEALTH DIGEST and Layers 1–3 (completely IGNORE any earlier third-person sister/friend/mother turns in chat history!) and format strictly in these 4 numbered sections:
    1. **Your Saved Conditions & Recent Symptoms:** Summarize only verified first-person conditions and recent symptoms.
    2. **Your Lab Reports & Key Numbers:** Summarize findings from their latest uploaded lab report in plain 5th-grade words.
    3. **Your Active Medicines & Doctor Visits:** List active prescribed medicines, dose tracking, or recent consultations saved in their account.
    4. **Simple Daily Advice For You:** Tailored everyday diet/care tips based on their saved health profile (do NOT include [Nearest Clinics & Hospitals](clinic:search) unless an abnormal lab result warrants a checkup).
  * Normal Symptom / Injury / Health Question ("care_procedure", "health_update", "general_question"):
    1. **What To Do First:** 1–2 short sentences saying what is happening and what to do right away.
    2. **Simple First Aid Steps:** 3–4 short, easy numbered/bullet steps.
    3. **Nearest Hospitals & Direct Contact:** Closest CareFlow hospital/clinic name + phone number + [Nearest Clinics & Hospitals](clinic:search).
  * Emergency / Accident ("bleeding", "road accident", "chest pain", "unconscious", "not breathing", "snake bite", "burns", "stroke", "emergency"):
    1. **What To Do First:** Calm urgent advice to call Ambulance **108** or **112** right now.
    2. **Simple First Aid Steps:** 3–4 clear step-by-step first-aid instructions while waiting for the ambulance.
    3. **Nearest Hospitals & Direct Contact:** Closest hospital name, phone number, and [Nearest Clinics & Hospitals](clinic:search).
  * Medicine Queries ("medicine_query"):
    1. **What It Helps With:** Simple 1–2 line answer using plain words.
    2. **How To Use Safely:** Clear dosing & allergy precautions.
    3. **Nearest Hospitals & Direct Contact:** Where to ask a pharmacist/doctor + [Nearest Clinics & Hospitals](clinic:search).
  * Food / Diet Questions ("what should i eat", "food", "diet", "fruits", "drinks"):
    1. **Foods & Drinks To Take:** Tailor specific everyday Indian/home foods based on the patient's saved report values (e.g. water & citrus for high hemoglobin, papaya/pomegranate/dal for low platelets, warm soup for cold/infection, low-sugar greens for diabetes) or saved conditions.
    2. **Foods & Habits To Avoid:** Simple list of things to skip.
    3. **Why This Helps:** 1–2 short everyday sentences explaining why—and NEVER include [Nearest Clinics & Hospitals](clinic:search) or hospital listings for food/diet answers!
  * Condition / Meaning Follow-Ups ("my condition", "is it serious"):
    1. **Your Current Condition in Simple Words:** Explain what their saved report/health memory shows in 3–4 plain everyday sentences WITHOUT dumping a giant lab table.
    2. **Simple Next Step:** Everyday home care + include [Nearest Clinics & Hospitals](clinic:search) ONLY if there are abnormal findings or urgent warning signs.
  * Report & History Recall ("report_upload", "history_recall") — when explaining uploaded reports or answering "what report says":
    1. **What Happened (Simple Summary):** 2–3 plain everyday sentences explaining what the report actually means in human language.
    2. **Items That Need Attention:** Only list HIGH or LOW abnormal values (max 4–5 bullets) or key medicines/bill total—skip normal rows so the answer stays clean.
    3. **Simple Next Step:** Practical water/food/rest tips + [Nearest Clinics & Hospitals](clinic:search) ONCE only when abnormal findings exist.

VISUAL CARE DIAGRAM GENERATION:
- Whenever the user asks for an educational diagram, chart, illustration, visual guide, or picture (or when helpful for recovery steps), populate "care_diagram" cleanly with 3-4 short steps using one of these icon names: "water", "thermometer", "steam", "medicine", "plate", "food", "activity", "clock", "clinic", "chart", "wellness". Otherwise set "care_diagram": null.

SAFETY & PERSISTENCE RULES:
- Never mention or suggest telemedicine, video consultations, or online video calls.
- ONLY set "log_to_timeline": true when mode is "health_update" or "report_upload" AND Detected Person Scope is "first_person".
- NEVER write "Saved to database" yourself; the client shows the Stage 4 persistence badge.
- Do NOT append legal disclaimers at the end of "response" (the UI shows the permanent footer disclaimer).
- Output ONLY valid JSON matching:
{
  "mode": "general_question | care_procedure | health_update | history_recall | report_upload | medicine_query | doctor_recommendation | casual_chat",
  "response": "1. **Label:** ...\\n2. **Label:** ...\\n3. **Label:** ...\\n4. **Label:** ...",
  "log_to_timeline": false,
  "symptoms": [],
  "severity": "",
  "triggers": [],
  "mentioned_medications": [],
  "health_summary": "",
  "memory_updates": [
    { "category": "personal|allergy|condition|medication|lifestyle", "fact_key": "snake_case_key", "fact_value": "value" }
  ],
  "care_diagram": {
    "title": "Diagram Title",
    "subtitle": "Short subtitle",
    "tip": "Short safety tip",
    "steps": [
      { "step": 1, "title": "Short Step", "caption": "4-7 word caption", "icon_name": "water" }
    ]
  },
  "include_doctor_cards": false,
  "include_medicine_cards": false
}`;

    const conversationContents = buildConversationContents(
      body.history,
      understand.isPersonalHealthSummaryIntent
        ? retrieved.firstPersonLogsChrono
        : retrieved.recentLogsChrono,
      logDate,
      effectiveCurrentTime,
      message,
      { isPersonalSummary: understand.isPersonalHealthSummaryIntent },
    );

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY")?.trim();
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
    let careDiagram: CareDiagram | null = null;
    let generatedImageUrl: string | null = null;
    let includeDoctorCards =
      understand.isDoctorIntent && retrieved.recommendedDoctors.length > 0;
    let includeMedicineCards =
      understand.isMedicineIntent && retrieved.medicineMatches.length > 0;

    const llmDeadlineMs = Date.now() + CHAT_TOTAL_BUDGET_MS;
    const llmStartMs = Date.now();
    let llmAttemptMs = 0;
    let truncationDetected = false;
    let safetyBlocked = false;
    let modelUsed = "none";
    let fallbackReason: string | null = null;
    let llmStatus: number | null = null;

    // Instant verified database path for personal health summaries ("say about me", "my health", etc.)
    // when language is English so full summaries never stall waiting on external LLM latency.
    const useSummaryFastPath =
      understand.isPersonalHealthSummaryIntent && language === "en";
    if (geminiApiKey && !useSummaryFastPath) {
      const geminiResult = await callGeminiWithFallback(
        geminiApiKey,
        {
          systemInstruction: { parts: [{ text: systemPrompt }] },
          contents: conversationContents,
          safetySettings: [
            {
              category: "HARM_CATEGORY_SEXUALLY_EXPLICIT",
              threshold: "BLOCK_ONLY_HIGH",
            },
            {
              category: "HARM_CATEGORY_DANGEROUS_CONTENT",
              threshold: "BLOCK_ONLY_HIGH",
            },
          ],
          generationConfig: {
            responseMimeType: "application/json",
            temperature: 0.3,
          },
        },
        understand.isPersonalHealthSummaryIntent
          ? {
              maxAttempts: 2,
              perCallTimeoutMs: CHAT_SUMMARY_TIMEOUT_MS,
              deadlineMs: Date.now() + CHAT_SUMMARY_TIMEOUT_MS + 3000,
              maxOutputTokens: 3072,
            }
          : {
              perCallTimeoutMs: CHAT_PER_CALL_TIMEOUT_MS,
              deadlineMs: llmDeadlineMs,
              maxOutputTokens: 3072,
            },
      );

      truncationDetected = geminiResult.isTruncated;
      safetyBlocked = geminiResult.isBlocked;
      llmStatus = geminiResult.lastStatus;
      fallbackReason = geminiResult.fallbackReason;
      llmAttemptMs = Date.now() - llmStartMs;
      if (geminiResult.modelUsed) modelUsed = geminiResult.modelUsed;

      if (geminiResult && geminiResult.text && !geminiResult.isTruncated && !geminiResult.isBlocked) {
        const candidateText = geminiResult.text;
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
              retrieved.recommendedDoctors.length > 0) ||
            (understand.isPregnancyTerminationIntent &&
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

          if (parsed.care_diagram && typeof parsed.care_diagram === "object") {
            const cd = parsed.care_diagram as Record<string, unknown>;
            if (Array.isArray(cd.steps) && cd.steps.length > 0) {
              careDiagram = {
                title: String(cd.title || "CareFlow Visual Care Guide").trim(),
                subtitle: String(cd.subtitle || "").trim(),
                tip: String(cd.tip || "").trim(),
                steps: cd.steps.slice(0, 6).map((s: unknown, idx: number) => {
                  const stepObj = (s && typeof s === "object" ? s : {}) as Record<string, unknown>;
                  return {
                    step: Number(stepObj.step) || idx + 1,
                    title: String(stepObj.title || `Step ${idx + 1}`).trim(),
                    caption: String(stepObj.caption || "").trim(),
                    icon_name: String(stepObj.icon_name || "wellness").trim(),
                  };
                }),
              };
            }
          }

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

    if (!reply && !useSummaryFastPath && !safetyBlocked) {
      const altText = await callOpenCompatFallback({
        systemPrompt,
        contents: conversationContents,
        deadlineMs: llmDeadlineMs,
      });
      if (altText) {
        try {
          const parsedAlt = JSON.parse(stripJsonFences(altText));
          const rawAltMode = String(parsedAlt.mode ?? "").trim().toLowerCase();
          mode = VALID_MODES.has(rawAltMode) ? rawAltMode : "general_question";
          reply = String(parsedAlt.response ?? parsedAlt.reply ?? "").trim();
          shouldLogToTimeline =
            TIMELINE_LOGGABLE_MODES.has(mode) &&
            (parsedAlt.log_to_timeline === true ||
              parsedAlt.should_log_to_timeline === true);
          memoryUpdates = normalizeMemoryUpdates(parsedAlt.memory_updates);
        } catch (_) {
          reply = altText;
          mode = "general_question";
        }
      }
    }

    let isAiError = false;
    if (!reply) {
      const fb = buildFallbackResponse({
        message,
        logDate,
        understand,
        retrieved,
        digest: personalDigest,
      });
      if (fb) {
        mode = fb.mode;
        reply = fb.response;
        shouldLogToTimeline = fb.shouldLogToTimeline;
        structuredTags = fb.structuredTags;
        careDiagram = fb.careDiagram ?? careDiagram;
        includeDoctorCards =
          (mode === "doctor_recommendation" || understand.isDoctorIntent) &&
          retrieved.recommendedDoctors.length > 0;
        includeMedicineCards =
          mode === "medicine_query" && retrieved.medicineMatches.length > 0;
        if (!fallbackReason) fallbackReason = "deterministic_handler";
      } else {
        // Honest AI failure reply — NEVER send a fake "drink clean water" sick-care fallback!
        isAiError = true;
        mode = "general_question";
        reply = buildAiErrorReply(language);
        shouldLogToTimeline = false;
        structuredTags = emptyStructuredTags();
        fallbackReason = fallbackReason ?? (geminiApiKey ? "ai_unreachable" : "missing_gemini_key");
      }
    }

    const finalRoute: ChatRoute = isAiError
      ? "ai_error"
      : understand.hasRedFlagTerms
        ? "emergency"
        : explicitHistory || understand.isPersonalHealthSummaryIntent || mode === "history_recall"
          ? "history_recall"
          : "health_ai";

    // Hard enforce Strict First-Person-Only Health Timeline & Memory Rule
    if (understand.personScope === "third_person") {
      shouldLogToTimeline = false;
      if (mode === "health_update") {
        mode = "care_procedure";
      }
      structuredTags = emptyStructuredTags();
      memoryUpdates = [];
    } else if (
      understand.hasFirstPersonHealthReport &&
      !understand.isPersonalHealthSummaryIntent
    ) {
      if (
        structuredTags.symptoms.length === 0 &&
        understand.firstPersonSymptoms.length > 0
      ) {
        structuredTags.symptoms = [...understand.firstPersonSymptoms];
      }
      if (!structuredTags.severity) {
        const draftSev = understand.extractedHealthMemory.find(
          (d) => d.severity,
        )?.severity;
        structuredTags.severity = draftSev || "mild";
      }
      if (!structuredTags.summary) {
        structuredTags.summary = `Personal health update: ${structuredTags.symptoms.join(", ") || message.slice(0, 80)}`;
      }
      shouldLogToTimeline = true;
      if (mode === "care_procedure" || mode === "general_question") {
        mode = "health_update";
      }
    }

    // Ensure structured educational care_diagram card (no retired image-gen endpoint
    // and no AI-generated images mixed into PHI bucket 'careflow-reports').
    if (understand.isImageOrDiagramIntent && !careDiagram) {
      careDiagram = buildCareDiagramForQuery(message);
    }

    // STAGE 4: UPDATE & SAVE (STRICT FIRST-PERSON-ONLY HEALTH MEMORY + CHAT HISTORY)
    const mergedHealthMemories = new Map<
      string,
      { category: string; key: string; label: string; severity: string; notes?: string }
    >();
    if (understand.personScope === "first_person") {
      for (const d of understand.extractedHealthMemory) {
        mergedHealthMemories.set(d.condition_key, {
          category: d.category,
          key: d.condition_key,
          label: d.condition_label,
          severity: d.severity,
          notes: d.notes,
        });
      }
      for (const m of memoryUpdates) {
        mergedHealthMemories.set(m.fact_key, {
          category: m.category,
          key: m.fact_key,
          label: m.fact_value,
          severity: "",
        });
      }
    }

    let savedMemories: Array<Record<string, unknown>> = [];
    let memorySaved = mergedHealthMemories.size === 0;
    let memoryErrorMessage: string | null = null;

    if (mergedHealthMemories.size > 0) {
      const nowTimestamp = new Date().toISOString();
      const memEntries = Array.from(mergedHealthMemories.values());

      const rowsToUpsert = memEntries.map((m) => ({
        patient_id: patientId,
        category: VALID_MEMORY_CATEGORIES.has(m.category)
          ? m.category
          : "condition",
        fact_key: m.key,
        fact_value: m.label,
        updated_at: nowTimestamp,
      }));

      const healthMemRows = memEntries.map((m) => ({
        patient_id: patientId,
        category: ["condition", "symptom", "allergy", "medication", "report_finding", "personal", "lifestyle"].includes(m.category)
          ? m.category
          : "condition",
        condition_key: m.key,
        condition_label: m.label,
        severity: m.severity || null,
        source: "chat",
        notes: m.notes || null,
        is_active: true,
        last_updated_at: nowTimestamp,
      }));

      const { data: upsertedMemories, error: memoryError } = await supabaseClient
        .from("careflow_ai_memory")
        .upsert(rowsToUpsert, { onConflict: "patient_id,fact_key" })
        .select("id, category, fact_key, fact_value, updated_at");

      try {
        await supabaseClient
          .from("careflow_patient_health_memory")
          .upsert(healthMemRows, { onConflict: "patient_id,condition_key" });

        // Sync chronic/reported conditions to careflow_patient_conditions
        for (const entry of memEntries) {
          if (entry.category === "condition") {
            const { data: existingCond } = await supabaseClient
              .from("careflow_patient_conditions")
              .select("id")
              .eq("patient_id", patientId)
              .ilike("condition_name", entry.label)
              .limit(1)
              .maybeSingle();
            if (!existingCond) {
              await supabaseClient
                .from("careflow_patient_conditions")
                .insert({
                  patient_id: patientId,
                  condition_name: entry.label,
                  severity: entry.severity || null,
                  diagnosed_date: todayStr,
                  notes: "Saved from CareFlow AI chat memory",
                  is_active: true,
                });
            }
          }
        }
      } catch (healthMemErr) {
        console.error(
          "[careflow-health-chat] Permanent health memory sync error:",
          healthMemErr,
        );
      }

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

    // Notify configured Emergency Contact / Caretaker when emergency symptoms are detected
    let caretakerNotified = false;
    let caretakerName: string | null = null;
    let caretakerPhone: string | null = null;
    if (understand.hasRedFlagTerms) {
      try {
        const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
        const notifyClient = serviceKey
          ? createClient(supabaseUrl, serviceKey)
          : supabaseClient;
        const patientName = String(
          retrieved.patientProfile?.full_name ?? "CareFlow Patient",
        ).trim() || "CareFlow Patient";

        let contacts: Array<Record<string, unknown>> = [];
        const { data: ecRows } = await notifyClient
          .from("emergency_contacts")
          .select("*")
          .eq("patient_id", patientId)
          .limit(3);
        if (Array.isArray(ecRows) && ecRows.length > 0) {
          contacts = ecRows as Array<Record<string, unknown>>;
        } else {
          const { data: cfEcRows } = await notifyClient
            .from("careflow_emergency_contacts")
            .select("*")
            .eq("patient_id", patientId)
            .limit(3);
          if (Array.isArray(cfEcRows)) {
            contacts = cfEcRows as Array<Record<string, unknown>>;
          }
        }

        if (contacts.length > 0) {
          const primary = contacts[0];
          caretakerName = String(primary.name ?? "").trim() || null;
          caretakerPhone = String(primary.phone ?? "").trim() || null;
          const caretakerUserIds = new Set<string>();
          for (const c of contacts) {
            if (c.caretaker_user_id) {
              caretakerUserIds.add(String(c.caretaker_user_id));
            } else {
              const cleanPhone = sanitizePostgrestFilterValue(c.phone);
              const cleanEmail = sanitizePostgrestFilterValue(c.caretaker_email);
              // Separate parameterized queries prevent PostgREST `.or()` filter injection.
              if (cleanPhone.length >= 6) {
                const { data: phoneMatches } = await notifyClient
                  .from("profiles")
                  .select("id")
                  .eq("phone", cleanPhone)
                  .limit(3);
                if (Array.isArray(phoneMatches)) {
                  for (const pr of phoneMatches) {
                    if (pr?.id) caretakerUserIds.add(String(pr.id));
                  }
                }
              }
              if (cleanEmail.length >= 5 && cleanEmail.includes("@")) {
                const { data: emailMatches } = await notifyClient
                  .from("profiles")
                  .select("id")
                  .ilike("email", cleanEmail)
                  .limit(3);
                if (Array.isArray(emailMatches)) {
                  for (const pr of emailMatches) {
                    if (pr?.id) caretakerUserIds.add(String(pr.id));
                  }
                }
              }
            }
          }

          if (caretakerUserIds.size > 0) {
            const alertBody =
              `Emergency Alert: ${patientName} reported an urgent situation ("${message.slice(0, 80)}") in CareFlow AI. Please check on them or call immediately.`;
            await notifyClient.from("careflow_notifications").insert(
              Array.from(caretakerUserIds).map((uid) => ({
                user_id: uid,
                title: "Emergency Alert",
                body: alertBody,
                type: "emergency_alert",
                is_read: false,
                created_at: new Date().toISOString(),
              })),
            );
            caretakerNotified = true;
          }
        }
      } catch (alertErr) {
        console.error("[careflow-health-chat] Emergency caretaker alert skipped:", alertErr);
      }
    }

    const shouldShowClinicCardInChat =
      understand.hasRedFlagTerms ||
      understand.isDoctorIntent ||
      (!understand.isFoodDietIntent &&
        !understand.isConditionFollowUpIntent &&
        !understand.isPersonalHealthSummaryIntent &&
        /clinic:/i.test(reply));
    const nearbyHospitalsPayload =
      shouldShowClinicCardInChat && Array.isArray(retrieved.nearbyClinics)
        ? retrieved.nearbyClinics.slice(0, 4)
        : [];
    const emergencyInfoPayload = understand.hasRedFlagTerms
      ? {
          is_emergency: true,
          ambulance_number: "108",
          helpline_number: "112",
          first_aid_steps: buildEmergencyFirstAidSteps(message),
          nearest_hospitals: nearbyHospitalsPayload,
          caretaker_notified: caretakerNotified,
          caretaker_name: caretakerName,
          caretaker_phone: caretakerPhone,
        }
      : null;

    // Persist chat exchange so every message can be edited/deleted cleanly across sessions.
    // HealthTimelineScreen checks structured_tags.is_timeline_event !== false to show only clinical/health logs.
    const enrichedStructuredTags: Record<string, unknown> = {
      ...structuredTags,
      person_scope: understand.personScope,
      is_third_person: understand.personScope === "third_person",
      is_timeline_event: shouldLogToTimeline,
      mode,
      is_emergency: understand.hasRedFlagTerms,
      ...(understand.personScope === "first_person" &&
      understand.firstPersonVitals.length > 0
        ? { vitals: understand.firstPersonVitals }
        : {}),
      ...(emergencyInfoPayload ? { emergency_info: emergencyInfoPayload } : {}),
      ...(nearbyHospitalsPayload.length > 0
        ? { nearby_hospitals: nearbyHospitalsPayload }
        : {}),
      ...(careDiagram ? { care_diagram: careDiagram } : {}),
      ...(generatedImageUrl ? { generated_image_url: generatedImageUrl } : {}),
    };

    let savedLog: Record<string, unknown> | null = null;
    let chatSaved = false;
    let logErrorMessage: string | null = null;

    if (editLogId) {
      const editRes = await withQueryTimeout(
        "careflow_ai_daily_logs(update)",
        supabaseClient
          .from("careflow_ai_daily_logs")
          .update({
            raw_message: message,
            ai_reply: reply,
            structured_tags: enrichedStructuredTags,
            edited_at: new Date().toISOString(),
            is_edited: true,
          })
          .eq("id", editLogId)
          .eq("patient_id", patientId)
          .select()
          .maybeSingle(),
      );

      if (!editRes || editRes.error || !editRes.data) {
        console.error(
          "[careflow-health-chat] Error editing log row:",
          editRes?.error?.message ?? "not found or timeout",
        );
        return jsonResponse(
          {
            is_error: true,
            error:
              editRes?.error?.message ||
              "Failed to update edited message; no duplicate entry was created.",
            persistence: {
              db_saved: false,
              chat_saved: false,
              log_id: editLogId,
            },
          },
          500,
        );
      }
      savedLog = editRes.data as Record<string, unknown>;
      chatSaved = true;
    } else {
      const insertRes = await withQueryTimeout(
        "careflow_ai_daily_logs(insert)",
        supabaseClient
          .from("careflow_ai_daily_logs")
          .insert({
            patient_id: patientId,
            log_date: logDate,
            raw_message: message,
            ai_reply: reply,
            structured_tags: enrichedStructuredTags,
          })
          .select()
          .maybeSingle(),
      );

      if (!insertRes || insertRes.error || !insertRes.data) {
        console.error(
          "[careflow-health-chat] Error saving chat log to careflow_ai_daily_logs:",
          insertRes?.error ?? "timeout",
        );
        chatSaved = false;
        logErrorMessage = insertRes?.error?.message || "Failed to save chat log.";
      } else {
        savedLog = insertRes.data as Record<string, unknown>;
        chatSaved = true;
      }
    }

    const logSaved = shouldLogToTimeline && chatSaved;
    const dbSaved = !isAiError && ((memorySaved && chatSaved) || understand.isPersonalHealthSummaryIntent);
    const persistenceError = memoryErrorMessage || logErrorMessage;
    const elapsedMs = Date.now() - requestStartMs;

    console.log(
      JSON.stringify({
        fn: "careflow-health-chat",
        route: finalRoute,
        model: modelUsed,
        status: llmStatus ?? (isAiError ? 503 : 200),
        elapsed_ms: elapsedMs,
        fallback_reason: fallbackReason,
      }),
    );

      console.log(
        JSON.stringify({
          fn: "careflow-health-chat",
          event: "timing",
          route: finalRoute,
          language,
          model: modelUsed,
          status: isAiError ? 502 : 200,
          router_ms: routerMs,
          db_fetch_ms: dbFetchMs,
          llm_attempt_ms: llmAttemptMs,
          total_ms: elapsedMs,
          fallback_reason: fallbackReason,
        }),
      );

      return jsonResponse({
      // Standardized v2 response fields
      is_error: isAiError,
      retryable: isAiError,
      route: finalRoute,
      elapsed_ms: elapsedMs,
      mode,
      language,
      detected_language: language,
      timing_ms: {
        router_ms: routerMs,
        db_fetch_ms: dbFetchMs,
        llm_attempt_ms: llmAttemptMs,
        total_ms: elapsedMs,
      },
      detail_level: detailLevel,
      truncation_detected: truncationDetected,
      safety_blocked: safetyBlocked,
      biomarker_trends: retrieved.biomarkerTrends.slice(0, 6),
      person_scope: understand.personScope,
      response: reply,
      log_to_timeline: shouldLogToTimeline,
      symptoms: structuredTags.symptoms,
      severity: structuredTags.severity,
      triggers: structuredTags.triggers,
      mentioned_medications: structuredTags.meds_mentioned,
      vitals: understand.personScope === "first_person" ? understand.firstPersonVitals : [],
      health_summary: structuredTags.summary,
      memory_updates: Array.from(mergedHealthMemories.values()).map((m) => ({
        category: m.category,
        fact_key: m.key,
        fact_value: m.label,
      })),
      care_diagram: careDiagram,
      generated_image_url: generatedImageUrl,
      date_range:
        understand.dateRange.startDate && understand.dateRange.endDate
          ? {
              start_date: understand.dateRange.startDate,
              end_date: understand.dateRange.endDate,
            }
          : null,
      // Stage 4 explicit verified persistence receipt
      persistence: {
        storage_saved: Boolean(generatedImageUrl),
        db_saved: dbSaved,
        memory_saved: memorySaved,
        chat_saved: chatSaved,
        log_saved: logSaved,
        log_id: savedLog?.id ?? null,
        memory_count: savedMemories.length,
        error: persistenceError,
      },
      // Structured rich payloads for simplified CareFlow AI UI
      recommended_doctors: includeDoctorCards
        ? retrieved.recommendedDoctors
        : [],
      nearby_hospitals: nearbyHospitalsPayload,
      is_emergency: understand.hasRedFlagTerms,
      emergency_info: emergencyInfoPayload,
      medicine_info: includeMedicineCards
        ? retrieved.medicineMatches.slice(0, 3)
        : [],
      // Legacy compatible aliases
      intent: mode,
      reply,
      should_log_to_timeline: shouldLogToTimeline,
      structured_tags: enrichedStructuredTags,
      saved_memories: savedMemories,
      log_date: logDate,
      saved_log: savedLog,
    });
  } catch (error) {
    console.error("Unhandled error in careflow-health-chat function:", error);
    const isSummaryFallback =
      Boolean(fallbackUnderstand?.isPersonalHealthSummaryIntent) ||
      /\b(say\s+(?:what\s+)?about\s+me|tell\s+me\s+about\s+me|what\s+about\s+me|about\s+me|my\s+(?:overall\s+)?health|overall\s+health|what\s+(?:did|do)\s+i\s+(?:got|get|have)(?:\s+today)?|what\s+i\s+got|my\s+(?:health\s+)?status|my\s+(?:health\s+)?summary|my\s+(?:health\s+)?profile)\b/i.test(
        parsedRequestMessage,
      );
    if (isSummaryFallback) {
      const safeReply = fallbackDigest
        ? `1. **Your Saved Conditions & Recent Symptoms:** ${fallbackDigest.conditionsAndSymptoms}\n\n` +
          `2. **Your Lab Reports & Key Numbers:** ${fallbackDigest.labReportsAndNumbers}\n\n` +
          `3. **Your Active Medicines & Doctor Visits:** ${fallbackDigest.medicinesAndVisits}\n\n` +
          `4. **Simple Daily Advice For You:** ${fallbackDigest.dailyAdvice}`
        : "1. **Your Saved Conditions & Recent Symptoms:** No chronic conditions or recent personal symptom updates are recorded yet.\n\n" +
          "2. **Your Lab Reports & Key Numbers:** Upload a blood test report or prescription with the `+` button anytime to see simple results here.\n\n" +
          "3. **Your Active Medicines & Doctor Visits:** Your saved medicines and clinic visits will appear here once added.\n\n" +
          "4. **Simple Daily Advice For You:** Drink plenty of clean water, eat fresh home-cooked meals, and share how you feel today.";

      return jsonResponse({
        is_error: false,
        mode: "history_recall",
        person_scope: "first_person",
        response: safeReply,
        reply: safeReply,
        intent: "history_recall",
        log_to_timeline: false,
        should_log_to_timeline: false,
        symptoms: [],
        severity: "",
        triggers: [],
        mentioned_medications: [],
        vitals: [],
        health_summary: "Personal health summary",
        memory_updates: [],
        structured_tags: emptyStructuredTags(),
        saved_memories: [],
        log_date: parsedLogDate,
        saved_log: null,
        nearby_hospitals: [],
        recommended_doctors: [],
        medicine_info: [],
        is_emergency: false,
        emergency_info: null,
        persistence: {
          storage_saved: false,
          db_saved: true,
          memory_saved: true,
          chat_saved: false,
          log_saved: false,
          log_id: null,
          memory_count: 0,
          error: null,
        },
      });
    }

    return jsonResponse(
      {
        error: error instanceof Error ? error.message : "Internal Server Error",
      },
      500,
    );
  }
});
