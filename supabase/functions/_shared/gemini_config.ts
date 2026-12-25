// Shared Gemini model configuration, timeout-safe fetch, response-integrity
// checks, and PostgREST filter sanitization for CareFlow Edge Functions.
// Uses pinned active GA Gemini 3 model IDs (no 1.5, 2.0, 2.5, or -latest aliases).

export const GEMINI_API_BASE = "https://generativelanguage.googleapis.com/v1beta/models";

export const DEFAULT_ANALYZE_MODELS = [
  "gemini-3.8-flash",
  "gemini-3.6-flash",
  "gemini-3.5-flash-lite",
] as const;

export const DEFAULT_CHAT_MODELS = [
  "gemini-3.5-flash-lite",
  "gemini-3.6-flash",
  "gemini-3.8-flash",
] as const;

export const DEFAULT_DOCTOR_BRIEF_MODELS = [
  "gemini-3.8-flash",
  "gemini-3.6-flash",
] as const;

export type GeminiThinkingLevel = "minimal" | "low" | "medium" | "high";
export type CareFlowLanguage = "en" | "te" | "hi";
export type CareFlowDetailLevel = "simple" | "detailed";
export type GeminiModelScope = "analyze" | "chat" | "doctor_brief";

// Isolate-level model health caches so repeated calls skip dead 404 models
// and jump straight to the last known working Gemini model.
const workingModelByScope = new Map<GeminiModelScope, string>();
const deadModels = new Set<string>();
const noThinkingModels = new Set<string>();

export function recordWorkingModel(scope: GeminiModelScope, model: string): void {
  if (model) {
    workingModelByScope.set(scope, model);
  }
}

export function recordDeadModel(model: string): void {
  if (model) {
    deadModels.add(model);
  }
}

export function recordNoThinkingModel(model: string): void {
  if (model) {
    noThinkingModels.add(model);
  }
}

export function shouldSkipThinking(model: string): boolean {
  return noThinkingModels.has(model);
}

function prioritizeModels(scope: GeminiModelScope, models: string[]): string[] {
  const alive = models.filter((m) => !deadModels.has(m));
  const pool = alive.length > 0 ? alive : models;
  const cached = workingModelByScope.get(scope);
  if (!cached || !pool.includes(cached)) return pool;
  return [cached, ...pool.filter((m) => m !== cached)];
}

export interface IstDateParts {
  istDateStr: string;
  hour24: number;
  minute: number;
  formattedTime12: string;
  formattedFullDate: string;
  timeOfDayGreeting: "Good morning" | "Good afternoon" | "Good evening";
  dayOfWeek: string;
}

const IST_WEEKDAYS = [
  "Sunday",
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
] as const;

const IST_MONTHS = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
] as const;

/**
 * Computes exact Asia/Kolkata (UTC+05:30) date/time without relying on ICU locales.
 */
export function getIstDateParts(now: Date = new Date()): IstDateParts {
  const istMs = now.getTime() + (5 * 60 + 30) * 60 * 1000;
  const d = new Date(istMs);
  const year = d.getUTCFullYear();
  const monthIdx = d.getUTCMonth();
  const day = d.getUTCDate();
  const weekday = IST_WEEKDAYS[d.getUTCDay()];
  const monthName = IST_MONTHS[monthIdx];
  const hour24 = d.getUTCHours();
  const minute = d.getUTCMinutes();
  const hour12 = hour24 % 12 === 0 ? 12 : hour24 % 12;
  const amPm = hour24 >= 12 ? "PM" : "AM";
  const mm = String(minute).padStart(2, "0");
  const istDateStr = `${year}-${String(monthIdx + 1).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
  const timeOfDayGreeting: IstDateParts["timeOfDayGreeting"] =
    hour24 < 12
      ? "Good morning"
      : hour24 < 17
        ? "Good afternoon"
        : "Good evening";

  return {
    istDateStr,
    hour24,
    minute,
    formattedTime12: `${hour12}:${mm} ${amPm}`,
    formattedFullDate: `${weekday}, ${day} ${monthName} ${year}`,
    timeOfDayGreeting,
    dayOfWeek: weekday,
  };
}

const RETIRED_OR_ALIAS_PATTERN = /gemini-(?:1\.5|2\.0|2\.5)|-latest$/i;

function parseModelListFromEnv(
  envVarName: string,
  defaults: readonly string[],
): string[] {
  const raw = Deno.env.get(envVarName)?.trim() ?? "";
  if (!raw) return [...defaults];

  const parsed = raw
    .split(",")
    .map((m) => m.trim())
    .filter(Boolean);

  if (parsed.length === 0) return [...defaults];

  const filtered = parsed.filter((m) => {
    if (RETIRED_OR_ALIAS_PATTERN.test(m)) {
      console.warn(
        `[gemini_config] Ignoring deprecated/unpinned model override in ${envVarName}: ${m}`,
      );
      return false;
    }
    return true;
  });

  if (filtered.length === 0) return [...defaults];

  // Append active defaults after explicit env override(s) as deduped fallbacks.
  return Array.from(new Set([...filtered, ...defaults]));
}

export function getAnalyzeModels(): string[] {
  return prioritizeModels(
    "analyze",
    parseModelListFromEnv("GEMINI_ANALYZE_MODEL", DEFAULT_ANALYZE_MODELS),
  );
}

export function getChatModels(): string[] {
  return prioritizeModels(
    "chat",
    parseModelListFromEnv("GEMINI_CHAT_MODEL", DEFAULT_CHAT_MODELS),
  );
}

export function getDoctorBriefModels(): string[] {
  return prioritizeModels(
    "doctor_brief",
    parseModelListFromEnv(
      "GEMINI_DOCTOR_BRIEF_MODEL",
      DEFAULT_DOCTOR_BRIEF_MODELS,
    ),
  );
}

export function buildGeminiGenerateUrl(model: string): string {
  return `${GEMINI_API_BASE}/${encodeURIComponent(model)}:generateContent`;
}

/**
 * Returns Gemini 3+ `thinkingConfig` using `thinkingLevel` (never deprecated `thinkingBudget`).
 * `gemini-3.8-flash` does not support `"minimal"`, so `"minimal"` maps safely to `"low"`.
 */
export function buildGeminiThinkingConfig(
  model: string,
  preferredLevel: GeminiThinkingLevel,
): { thinkingConfig: { thinkingLevel: GeminiThinkingLevel } } | Record<string, never> {
  if (noThinkingModels.has(model)) {
    return {};
  }
  const lower = model.trim().toLowerCase();
  if (!/^gemini-[34]\b/.test(lower) && !lower.startsWith("gemini-3.")) {
    return {};
  }
  const effectiveLevel: GeminiThinkingLevel =
    lower === "gemini-3.8-flash" && preferredLevel === "minimal"
      ? "low"
      : preferredLevel;
  return { thinkingConfig: { thinkingLevel: effectiveLevel } };
}

export interface GeminiCandidateInfo {
  text: string;
  finishReason: string;
  blockReason: string;
  isTruncated: boolean;
  isBlocked: boolean;
}

const BLOCK_FINISH_REASONS = new Set([
  "SAFETY",
  "RECITATION",
  "PROHIBITED_CONTENT",
  "SPII",
  "BLOCKLIST",
]);

export function extractGeminiCandidateInfo(
  geminiData: Record<string, unknown>,
): GeminiCandidateInfo {
  const promptFeedback =
    geminiData?.promptFeedback && typeof geminiData.promptFeedback === "object"
      ? (geminiData.promptFeedback as Record<string, unknown>)
      : null;
  const blockReason = String(promptFeedback?.blockReason ?? "").trim().toUpperCase();

  const candidates = Array.isArray(geminiData?.candidates)
    ? geminiData.candidates
    : [];
  const firstCandidate =
    candidates[0] && typeof candidates[0] === "object"
      ? (candidates[0] as Record<string, unknown>)
      : null;

  const finishReason = String(firstCandidate?.finishReason ?? "").trim().toUpperCase();
  const isTruncated = finishReason === "MAX_TOKENS";
  const isBlocked = Boolean(blockReason) || BLOCK_FINISH_REASONS.has(finishReason);

  const content =
    firstCandidate?.content && typeof firstCandidate.content === "object"
      ? (firstCandidate.content as Record<string, unknown>)
      : null;
  const parts = Array.isArray(content?.parts) ? content.parts : [];

  const nonThoughtTexts = parts
    .filter(
      (p: unknown) =>
        p &&
        typeof p === "object" &&
        (p as Record<string, unknown>).thought !== true &&
        typeof (p as Record<string, unknown>).text === "string",
    )
    .map((p: unknown) => String((p as Record<string, unknown>).text));

  let text = nonThoughtTexts.join("\n").trim();
  if (!text) {
    const anyTextPart = parts.find(
      (p: unknown) =>
        p &&
        typeof p === "object" &&
        typeof (p as Record<string, unknown>).text === "string",
    ) as Record<string, unknown> | undefined;
    text = anyTextPart?.text ? String(anyTextPart.text).trim() : "";
  }

  return {
    text,
    finishReason,
    blockReason,
    isTruncated,
    isBlocked,
  };
}

/**
 * Keeps AbortController active across BOTH headers fetch AND full response body read
 * so slow or stalled body streams cannot hang an Edge Function indefinitely.
 */
export async function fetchWithTotalTimeout(
  url: string,
  init: RequestInit,
  timeoutMs: number,
): Promise<{
  status: number;
  ok: boolean;
  headers: Headers;
  bodyText: string;
}> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), Math.max(250, timeoutMs));
  try {
    const res = await fetch(url, {
      ...init,
      signal: controller.signal,
    });
    const bodyText = await res.text();
    return {
      status: res.status,
      ok: res.ok,
      headers: res.headers,
      bodyText,
    };
  } finally {
    clearTimeout(timer);
  }
}

export type CareFlowReportCategory =
  | "blood"
  | "thyroid"
  | "urine"
  | "prescription"
  | "imaging"
  | "bill"
  | "other";

export function normalizeLanguage(raw: unknown): CareFlowLanguage {
  const lower = String(raw ?? "en").trim().toLowerCase();
  if (lower === "te" || lower === "telugu" || lower.startsWith("te-")) return "te";
  if (lower === "hi" || lower === "hindi" || lower.startsWith("hi-")) return "hi";
  return "en";
}

const TELUGU_SCRIPT_RE = /[\u0C00-\u0C7F]/;
const DEVANAGARI_SCRIPT_RE = /[\u0900-\u097F]/;

const ROMANIZED_TELUGU_RE =
  /\b(naku|naaku|nen|nenu|enti|emiti|ela|undi|undhi|unna|unnaru|jwaram|daggu|jalubu|thala\s*noppi|kadupu\s*noppi|mandhu|mandulu|goli|golilu|roju|samayam|bagunnara|cheppandi|emaina|thaggali|tinali|tinakudadhu|neellu|noppiga|raktham|test\s*cheyyali|vaaram|nela|ipudu|ippudu)\b/i;

const ROMANIZED_HINDI_RE =
  /\b(mujhe|mera|meri|mere|kya|kaise|kaisa|bukhar|bukhaar|khansi|zukam|jukam|dard|sar\s*dard|pet\s*dard|dawai|dava|davaai|goli|khana|samay|tarikh|aaj|kal|batao|bataiye|theek|thik|nahi|nahin|paani|pani|chahiye|kuch|subah|raat|dopahar|sharir|kamzori|doctor\s*ko)\b/i;

/**
 * Automatically detects English (`en`), Telugu (`te`), or Hindi (`hi`) from
 * Unicode script first and best-effort Romanized Telugu/Hindi tokens second.
 */
export function detectMessageLanguage(
  rawMessage: unknown,
  fallback: CareFlowLanguage = "en",
): CareFlowLanguage {
  const text = String(rawMessage ?? "").trim();
  if (!text) return fallback;
  if (TELUGU_SCRIPT_RE.test(text)) return "te";
  if (DEVANAGARI_SCRIPT_RE.test(text)) return "hi";
  const teHits = (text.match(new RegExp(ROMANIZED_TELUGU_RE.source, "gi")) ?? []).length;
  const hiHits = (text.match(new RegExp(ROMANIZED_HINDI_RE.source, "gi")) ?? []).length;
  if (teHits > 0 && teHits >= hiHits) return "te";
  if (hiHits > 0 && hiHits > teHits) return "hi";
  return fallback;
}

/**
 * Classifies a medical document into CareFlow's permanent vault categories.
 */
export function inferReportCategory(
  reportType: unknown,
  title: unknown,
  fileName: unknown = "",
  rawText: unknown = "",
): CareFlowReportCategory {
  const combined = `${reportType ?? ""} ${title ?? ""} ${fileName ?? ""} ${String(rawText ?? "").slice(0, 400)}`.toLowerCase();
  if (/(urine|urinalysis|pus\s*cells?|microalbumin|dipstick)/i.test(combined)) {
    return "urine";
  }
  if (/(thyroid|\btsh\b|\bt3\b|\bt4\b|\bft3\b|\bft4\b)/i.test(combined)) {
    return "thyroid";
  }
  if (/(prescription|\brx\b|opd\s*slip|medication\s*sheet)/i.test(combined)) {
    return "prescription";
  }
  if (/(x-?ray|\bmri\b|\bct\s*scan\b|ultrasound|\busg\b|\becg\b|\becho\b|imaging|radiolog)/i.test(combined)) {
    return "imaging";
  }
  if (/(bill|receipt|invoice|pharmacy\s*bill|payment)/i.test(combined)) {
    return "bill";
  }
  if (/(blood|\bcbc\b|hemoglobin|haemoglobin|platelet|hba1c|glucose|sugar|lipid|cholesterol|liver|\blft\b|kidney|\bkft\b|creatinine|serum|hematology|haematology|lab\s*report)/i.test(combined)) {
    return "blood";
  }
  return "other";
}

export function normalizeDetailLevel(raw: unknown): CareFlowDetailLevel {
  const lower = String(raw ?? "simple").trim().toLowerCase();
  if (lower === "detailed" || lower === "detail" || lower === "full") {
    return "detailed";
  }
  return "simple";
}

export function languageInstruction(language: CareFlowLanguage): string {
  switch (language) {
    case "te":
      return "Respond in clear, natural, everyday Telugu (తెలుగు) using simple words readable by children, young adults, and elderly users. Keep medicine names, test values, units, and markdown link syntax `[Label](medicine:...)` / `[Label](clinic:...)` intact in English letters where helpful for safety.";
    case "hi":
      return "Respond in clear, natural, everyday Hindi (हिन्दी) using simple words readable by children, young adults, and elderly users. Keep medicine names, test values, units, and markdown link syntax `[Label](medicine:...)` / `[Label](clinic:...)` intact in English letters where helpful for safety.";
    default:
      return "Respond in clear, everyday English (5th-grade reading level) readable by children, young adults, and elderly users.";
  }
}

export function detailLevelInstruction(detailLevel: CareFlowDetailLevel): string {
  if (detailLevel === "detailed") {
    return "Detail Level: DETAILED — keep explanations easy to read with numbered points, include exact saved dates/values/units/reference ranges, explain what each marker does in the body, note limitations/uncertainty, and outline practical questions for an in-person doctor visit.";
  }
  return "Detail Level: SIMPLE — use short numbered sentences, everyday words, zero medical jargon, and highlight only the most important takeaway and next step.";
}

/**
 * Strips PostgREST filter control characters before placing untrusted values
 * into `.or(...)` expressions (prefer separate `.eq()` queries where possible).
 */
export function sanitizePostgrestFilterValue(raw: unknown): string {
  return String(raw ?? "")
    .replace(/[\x00-\x1F\x7F,()"'\\*%]/g, "")
    .trim();
}
