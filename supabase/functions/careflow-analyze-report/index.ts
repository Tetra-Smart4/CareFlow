import { createClient } from "supabase";
import {
  buildGeminiGenerateUrl,
  buildGeminiThinkingConfig,
  detailLevelInstruction,
  detectMessageLanguage,
  extractGeminiCandidateInfo,
  fetchWithTotalTimeout,
  getAnalyzeModels,
  inferReportCategory,
  languageInstruction,
  normalizeDetailLevel,
  normalizeLanguage,
  recordDeadModel,
  recordNoThinkingModel,
  recordWorkingModel,
  type CareFlowDetailLevel,
  type CareFlowLanguage,
} from "../_shared/gemini_config.ts";
import {
  buildCanonicalMetric,
  deriveOverallTrafficLight,
  normalizeConfidence,
  parseNumericMarker,
  resolveBiomarkerSpec,
  type CanonicalMetric,
} from "../_shared/biomarkers.ts";

const RETRY_BACKOFF_MS = [800, 1600];
const IMAGE_CALL_TIMEOUT_MS = 18000;
const PDF_CALL_TIMEOUT_MS = 28000;
const TOTAL_GEMINI_BUDGET_MS = 45000;
const MAX_OUTPUT_TOKENS = 8192;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-region",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

interface ExtractedMetric {
  name: string;
  canonical_test_key: string;
  value: string;
  unit: string;
  normal_range: string;
  status: string;
  confidence: "high" | "medium" | "low";
  simple_meaning: string;
}

interface ExtractedMedicine {
  name: string;
  dosage: string;
  frequency: string;
  food_timing: string;
  duration_days: number | null;
  timing: string;
  duration: string;
  confidence: "high" | "medium" | "low";
  simple_purpose: string;
}

interface BillItem {
  description: string;
  quantity: string;
  amount: string;
  category: string;
}

interface DocumentMeta {
  lab_name: string;
  lab_address: string;
  lab_phone: string;
  lab_number: string;
  patient_name: string;
  patient_age_gender: string;
  referred_by: string;
  pathologist_name: string;
  bill_no: string;
  total_amount: string;
}

interface EarlyRiskComparisonItem {
  marker: string;
  canonical_test_key: string;
  previous_value: string;
  current_value: string;
  unit: string;
  trend: "up" | "down" | "abnormal";
  previous_date: string;
  current_date: string;
}

interface EarlyRiskAlertPayload {
  id?: string;
  risk_category: string;
  risk_level: "low" | "moderate" | "high";
  recommended_specialty: string;
  marker_comparison: EarlyRiskComparisonItem[];
  plain_summary: string;
  numbered_actions: string[];
}

// Strict Gemini Structured Outputs schema enforced on ALL JSON passes.
const REPORT_EXTRACTION_SCHEMA = {
  type: "OBJECT",
  properties: {
    document_category: {
      type: "STRING",
      enum: ["lab_report", "prescription", "bill_receipt", "medical_document"],
    },
    report_type: { type: "STRING" },
    report_date: { type: "STRING" },
    overall_status: {
      type: "STRING",
      enum: ["green", "amber", "red"],
    },
    confidence: {
      type: "STRING",
      enum: ["high", "medium", "low"],
    },
    document_meta: {
      type: "OBJECT",
      properties: {
        lab_name: { type: "STRING" },
        lab_address: { type: "STRING" },
        lab_phone: { type: "STRING" },
        lab_number: { type: "STRING" },
        patient_name: { type: "STRING" },
        patient_age_gender: { type: "STRING" },
        referred_by: { type: "STRING" },
        pathologist_name: { type: "STRING" },
        bill_no: { type: "STRING" },
        total_amount: { type: "STRING" },
      },
      required: [
        "lab_name",
        "lab_address",
        "lab_phone",
        "lab_number",
        "patient_name",
        "patient_age_gender",
        "referred_by",
        "pathologist_name",
        "bill_no",
        "total_amount",
      ],
    },
    diagnosis: { type: "STRING" },
    health_conditions: {
      type: "ARRAY",
      items: { type: "STRING" },
    },
    extracted_metrics: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          name: { type: "STRING" },
          canonical_test_key: { type: "STRING" },
          value: { type: "STRING" },
          unit: { type: "STRING" },
          normal_range: { type: "STRING" },
          status: {
            type: "STRING",
            enum: ["HIGH", "LOW", "Normal"],
          },
          confidence: {
            type: "STRING",
            enum: ["high", "medium", "low"],
          },
          simple_meaning: { type: "STRING" },
        },
        required: [
          "name",
          "canonical_test_key",
          "value",
          "unit",
          "normal_range",
          "status",
          "confidence",
          "simple_meaning",
        ],
      },
    },
    medicines: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          name: { type: "STRING" },
          dosage: { type: "STRING" },
          frequency: { type: "STRING" },
          food_timing: { type: "STRING" },
          duration_days: { type: "INTEGER", nullable: true },
          confidence: {
            type: "STRING",
            enum: ["high", "medium", "low"],
          },
          simple_purpose: { type: "STRING" },
        },
        required: [
          "name",
          "dosage",
          "frequency",
          "food_timing",
          "confidence",
          "simple_purpose",
        ],
      },
    },
    bill_items: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          description: { type: "STRING" },
          quantity: { type: "STRING" },
          amount: { type: "STRING" },
          category: { type: "STRING" },
        },
        required: ["description", "quantity", "amount", "category"],
      },
    },
    flagged_findings: {
      type: "ARRAY",
      items: { type: "STRING" },
    },
    home_care_tips: {
      type: "ARRAY",
      items: { type: "STRING" },
    },
    numbered_steps: {
      type: "ARRAY",
      items: { type: "STRING" },
    },
    raw_text: { type: "STRING" },
    plain_summary: { type: "STRING" },
  },
  required: [
    "document_category",
    "report_type",
    "report_date",
    "overall_status",
    "confidence",
    "document_meta",
    "diagnosis",
    "health_conditions",
    "extracted_metrics",
    "medicines",
    "bill_items",
    "flagged_findings",
    "home_care_tips",
    "numbered_steps",
    "raw_text",
    "plain_summary",
  ],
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

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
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

function cleanBase64Input(raw: string): string {
  const trimmed = raw.trim();
  const dataUrlIdx = trimmed.indexOf(";base64,");
  const stripped = dataUrlIdx >= 0 ? trimmed.slice(dataUrlIdx + 8) : trimmed;
  return stripped.replace(/\s+/g, "");
}

function bytesToBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const chunk = bytes.subarray(i, i + chunkSize);
    binary += String.fromCharCode(...chunk);
  }
  return btoa(binary);
}

function normalizeMimeType(
  rawMime: string,
  fileName: string,
  bytes?: Uint8Array | null,
): string {
  if (bytes && bytes.length >= 4) {
    if (
      bytes[0] === 0x89 &&
      bytes[1] === 0x50 &&
      bytes[2] === 0x4e &&
      bytes[3] === 0x47
    ) {
      return "image/png";
    }
    if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
      return "image/jpeg";
    }
    if (
      bytes[0] === 0x25 &&
      bytes[1] === 0x50 &&
      bytes[2] === 0x44 &&
      bytes[3] === 0x46
    ) {
      return "application/pdf";
    }
    if (
      bytes.length >= 12 &&
      bytes[0] === 0x52 &&
      bytes[1] === 0x49 &&
      bytes[2] === 0x46 &&
      bytes[3] === 0x46 &&
      bytes[8] === 0x57 &&
      bytes[9] === 0x45 &&
      bytes[10] === 0x42 &&
      bytes[11] === 0x50
    ) {
      return "image/webp";
    }
  }

  const lower = rawMime.trim().toLowerCase();
  if (lower === "image/jpg" || lower === "image/pjpeg") return "image/jpeg";
  if (lower === "image/x-png") return "image/png";
  if (
    lower === "image/jpeg" ||
    lower === "image/png" ||
    lower === "image/webp" ||
    lower === "image/heic" ||
    lower === "image/heif" ||
    lower === "application/pdf"
  ) {
    return lower;
  }

  const ext = fileName.includes(".")
    ? fileName.split(".").pop()!.toLowerCase()
    : "";
  if (ext === "png") return "image/png";
  if (ext === "webp") return "image/webp";
  if (ext === "heic") return "image/heic";
  if (ext === "heif") return "image/heif";
  if (ext === "pdf") return "application/pdf";
  if (ext === "jpg" || ext === "jpeg") return "image/jpeg";
  return "application/pdf";
}

function normalizeFlagStatus(rawFlag: unknown): string {
  const s = String(rawFlag ?? "").trim().toUpperCase();
  if (
    s === "HIGH" ||
    s === "H" ||
    s.includes("HIGH") ||
    s.includes("ELEVATED") ||
    s.includes("ABOVE")
  ) {
    return "HIGH";
  }
  if (s === "LOW" || s === "L" || s.includes("LOW") || s.includes("BELOW")) {
    return "LOW";
  }
  return "Normal";
}

function parseGeminiJsonSafe(rawText: string): Record<string, unknown> | null {
  if (!rawText.trim()) return null;
  const cleaned = stripJsonFences(rawText);
  try {
    const parsed = JSON.parse(cleaned);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
  } catch {
    // Attempt fenced object slice recovery only on complete JSON payloads.
  }

  const firstBrace = cleaned.indexOf("{");
  const lastBrace = cleaned.lastIndexOf("}");
  if (firstBrace >= 0 && lastBrace > firstBrace) {
    try {
      const sliced = cleaned.slice(firstBrace, lastBrace + 1);
      const parsed = JSON.parse(sliced);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        return parsed as Record<string, unknown>;
      }
    } catch {
      return null;
    }
  }
  return null;
}

function isTransientStatus(status: number): boolean {
  return (
    status === 429 ||
    status === 500 ||
    status === 502 ||
    status === 503 ||
    status === 504
  );
}

interface VisionPassResult {
  parsed: Record<string, unknown> | null;
  errors: string[];
  hadTransientError: boolean;
  hadPermanentError: boolean;
  hadTruncation: boolean;
  hadSafetyBlock: boolean;
  modelUsed: string;
}

/**
 * Multi-model Gemini 3 Vision caller using `_shared/gemini_config.ts`.
 * Strictly enforces `responseMimeType: "application/json"` + `responseSchema` on
 * every pass, checks `finishReason === "MAX_TOKENS"` and safety blocks, passes
 * API key via header, and keeps AbortController active through body read.
 */
async function callGeminiVisionPass(params: {
  apiKey: string;
  systemPrompt: string;
  userPrompt: string;
  mimeType: string;
  base64Data: string;
  deadlineMs: number;
}): Promise<VisionPassResult> {
  const { apiKey, systemPrompt, userPrompt, mimeType, base64Data, deadlineMs } =
    params;

  const models = getAnalyzeModels();
  const isPdf = mimeType === "application/pdf";
  const perCallTimeoutMs = isPdf ? PDF_CALL_TIMEOUT_MS : IMAGE_CALL_TIMEOUT_MS;
  const errors: string[] = [];
  let hadTransientError = false;
  let hadPermanentError = false;
  let hadTruncation = false;
  let hadSafetyBlock = false;
  let activeModels = [...models];
  const totalRounds = RETRY_BACKOFF_MS.length + 1;

  for (let round = 0; round < totalRounds && activeModels.length > 0; round++) {
    if (Date.now() >= deadlineMs) {
      errors.push("Gemini vision time budget reached.");
      break;
    }

    if (round > 0) {
      const delayMs = RETRY_BACKOFF_MS[round - 1] ?? 1500;
      if (Date.now() + delayMs >= deadlineMs) break;
      await sleep(delayMs);
    }

    const nextRoundModels: string[] = [];
    for (const model of activeModels) {
      const remainingMs = deadlineMs - Date.now();
      if (remainingMs < 1500) break;

      const genConfig: Record<string, unknown> = {
        temperature: 0.1,
        maxOutputTokens: MAX_OUTPUT_TOKENS,
        responseMimeType: "application/json",
        responseSchema: REPORT_EXTRACTION_SCHEMA,
        ...buildGeminiThinkingConfig(model, "low"),
      };

      try {
        const res = await fetchWithTotalTimeout(
          buildGeminiGenerateUrl(model),
          {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              "x-goog-api-key": apiKey,
            },
            body: JSON.stringify({
              systemInstruction: { parts: [{ text: systemPrompt }] },
              contents: [
                {
                  role: "user",
                  parts: [
                    { text: userPrompt },
                    {
                      inlineData: {
                        mimeType,
                        data: base64Data,
                      },
                    },
                  ],
                },
              ],
              generationConfig: genConfig,
            }),
          },
          Math.min(perCallTimeoutMs, remainingMs),
        );

        if (res.status !== 200) {
          const conciseErr = `${model} HTTP ${res.status}: ${res.bodyText.slice(0, 180)}`;
          console.error(`[careflow-analyze-report] ${conciseErr}`);
          errors.push(conciseErr);
          if (res.status === 404) {
            recordDeadModel(model);
          }
          if (res.status === 400 && /thinking/i.test(res.bodyText)) {
            recordNoThinkingModel(model);
          }
          if (isTransientStatus(res.status)) {
            hadTransientError = true;
            nextRoundModels.push(model);
          } else {
            hadPermanentError = true;
          }
          continue;
        }

        const data = JSON.parse(res.bodyText) as Record<string, unknown>;
        recordWorkingModel("analyze", model);
        const info = extractGeminiCandidateInfo(data);

        if (info.isBlocked) {
          const msg = `${model} blocked (${info.blockReason || info.finishReason})`;
          console.error(`[careflow-analyze-report] ${msg}`);
          errors.push(msg);
          hadSafetyBlock = true;
          hadPermanentError = true;
          continue;
        }

        if (info.isTruncated) {
          const msg = `${model} output truncated (MAX_TOKENS); refusing partial JSON`;
          console.error(`[careflow-analyze-report] ${msg}`);
          errors.push(msg);
          hadTruncation = true;
          // Try next model without saving truncated JSON.
          continue;
        }

        if (!info.text) {
          const msg = `${model} returned empty candidate text`;
          console.error(`[careflow-analyze-report] ${msg}`);
          errors.push(msg);
          hadTransientError = true;
          nextRoundModels.push(model);
          continue;
        }

        const parsed = parseGeminiJsonSafe(info.text);
        if (parsed) {
          return {
            parsed,
            errors,
            hadTransientError,
            hadPermanentError,
            hadTruncation,
            hadSafetyBlock,
            modelUsed: model,
          };
        }

        const parseMsg = `${model} returned invalid JSON despite responseSchema`;
        console.error(`[careflow-analyze-report] ${parseMsg}`);
        errors.push(parseMsg);
        hadTransientError = true;
        nextRoundModels.push(model);
      } catch (err) {
        const msg = `${model} error: ${err instanceof Error ? err.message : String(err)}`;
        console.error(`[careflow-analyze-report] ${msg}`);
        errors.push(msg);
        hadTransientError = true;
        nextRoundModels.push(model);
      }
    }

    activeModels = Array.from(new Set(nextRoundModels));
    if (!hadTransientError) break;
  }

  return {
    parsed: null,
    errors,
    hadTransientError,
    hadPermanentError,
    hadTruncation,
    hadSafetyBlock,
    modelUsed: "",
  };
}

/**
 * Compares current canonicalized biomarkers strictly against earlier saved
 * reports (`report_date < currentDate`, skipping `'rejected'` extractions)
 * using compatible canonical units ONLY.
 */
function buildEarlyRiskAlertFromHistory(params: {
  currentCanonical: CanonicalMetric[];
  currentDate: string;
  priorExtractions: Array<Record<string, unknown>>;
}): EarlyRiskAlertPayload | null {
  const { currentCanonical, currentDate, priorExtractions } = params;
  if (!Array.isArray(currentCanonical) || currentCanonical.length === 0) {
    return null;
  }

  const priorByKey = new Map<
    string,
    { canonicalValue: number; canonicalUnit: string; rawDisplay: string; date: string }
  >();

  for (const prev of priorExtractions) {
    if (String(prev.review_status ?? "confirmed").toLowerCase() === "rejected") {
      continue;
    }
    const prevDate = String(prev.report_date ?? prev.created_at ?? "").slice(0, 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(prevDate) || prevDate >= currentDate) {
      continue;
    }

    const prevCanonicalList = Array.isArray(prev.canonical_metrics)
      ? (prev.canonical_metrics as Array<Record<string, unknown>>)
      : [];

    if (prevCanonicalList.length > 0) {
      for (const item of prevCanonicalList) {
        const key = String(item.canonical_test_key ?? "").trim();
        if (!key || key === "glucose_unspecified" || priorByKey.has(key)) continue;
        if (item.unit_compatible !== true) continue;
        const val = typeof item.canonical_value === "number"
          ? item.canonical_value
          : parseNumericMarker(item.canonical_value);
        const unit = String(item.canonical_unit ?? "").trim();
        if (val === null || !unit) continue;
        priorByKey.set(key, {
          canonicalValue: val,
          canonicalUnit: unit,
          rawDisplay: `${val}`,
          date: prevDate,
        });
      }
    } else {
      const prevRawList = Array.isArray(prev.extracted_metrics)
        ? (prev.extracted_metrics as Array<Record<string, unknown>>)
        : [];
      for (const item of prevRawList) {
        const cm = buildCanonicalMetric({
          name: String(item.name ?? item.test_name ?? ""),
          value: String(item.value ?? item.result ?? ""),
          unit: String(item.unit ?? ""),
          normal_range: String(item.normal_range ?? item.reference_range ?? ""),
          status: String(item.status ?? item.flag ?? "Normal"),
          confidence: String(item.confidence ?? "medium"),
        });
        if (
          cm.canonical_test_key === "glucose_unspecified" ||
          !cm.unit_compatible ||
          cm.canonical_value === null ||
          !cm.canonical_unit ||
          priorByKey.has(cm.canonical_test_key)
        ) {
          continue;
        }
        priorByKey.set(cm.canonical_test_key, {
          canonicalValue: cm.canonical_value,
          canonicalUnit: cm.canonical_unit,
          rawDisplay: `${cm.canonical_value}`,
          date: prevDate,
        });
      }
    }
  }

  const comparisons: EarlyRiskComparisonItem[] = [];
  let primaryCategory = "General";
  let primarySpecialty = "General Physician";
  let trendWorsenedCount = 0;
  let highFlagCount = 0;

  for (const m of currentCanonical) {
    const spec = resolveBiomarkerSpec(m.raw_name) ??
      resolveBiomarkerSpec(m.canonical_test_key.replace(/_/g, " "));
    const statusUpper = String(m.status ?? "").toUpperCase();
    const isAbnormal = statusUpper === "HIGH" || statusUpper === "LOW";

    if (
      spec &&
      m.canonical_test_key !== "glucose_unspecified" &&
      m.unit_compatible &&
      m.canonical_value !== null &&
      m.canonical_unit
    ) {
      const prior = priorByKey.get(m.canonical_test_key);
      // Refuse cross-unit comparisons strictly.
      if (prior && prior.canonicalUnit === m.canonical_unit && prior.canonicalValue > 0) {
        const pctChange = (m.canonical_value - prior.canonicalValue) / prior.canonicalValue;
        const worsenedUp =
          (spec.direction === "up_bad" && pctChange >= 0.08) ||
          (spec.direction === "both_bad" && pctChange >= 0.12);
        const worsenedDown =
          (spec.direction === "down_bad" && pctChange <= -0.08) ||
          (spec.direction === "both_bad" && pctChange <= -0.12);

        if (worsenedUp || worsenedDown) {
          trendWorsenedCount++;
          if (primaryCategory === "General") {
            primaryCategory = spec.category;
            primarySpecialty = spec.specialty;
          }
          comparisons.push({
            marker: spec.label,
            canonical_test_key: m.canonical_test_key,
            previous_value: prior.rawDisplay,
            current_value: String(m.canonical_value),
            unit: m.canonical_unit,
            trend: worsenedUp ? "up" : "down",
            previous_date: prior.date,
            current_date: currentDate,
          });
          continue;
        }
      }

      if (isAbnormal) {
        highFlagCount++;
        if (primaryCategory === "General") {
          primaryCategory = spec.category;
          primarySpecialty = spec.specialty;
        }
        comparisons.push({
          marker: spec.label,
          canonical_test_key: m.canonical_test_key,
          previous_value: prior && prior.canonicalUnit === m.canonical_unit ? prior.rawDisplay : "Normal",
          current_value: String(m.canonical_value),
          unit: m.canonical_unit,
          trend: "abnormal",
          previous_date: prior && prior.canonicalUnit === m.canonical_unit ? prior.date : "",
          current_date: currentDate,
        });
      }
    } else if (isAbnormal) {
      highFlagCount++;
      comparisons.push({
        marker: m.raw_name,
        canonical_test_key: m.canonical_test_key,
        previous_value: "Normal",
        current_value: m.raw_value,
        unit: m.raw_unit,
        trend: "abnormal",
        previous_date: "",
        current_date: currentDate,
      });
    }
  }

  if (comparisons.length === 0) return null;

  const riskLevel: "low" | "moderate" | "high" =
    trendWorsenedCount >= 2 ||
    (trendWorsenedCount >= 1 && highFlagCount >= 1) ||
    highFlagCount >= 3
      ? "high"
      : "moderate";

  const top = comparisons[0];
  const unitSuffix = top.unit ? ` ${top.unit}` : "";
  const datePart = top.previous_date ? ` since ${top.previous_date}` : "";
  const headline =
    top.trend === "up"
      ? `${top.marker} rose from ${top.previous_value} to ${top.current_value}${unitSuffix}${datePart}.`
      : top.trend === "down"
        ? `${top.marker} dropped from ${top.previous_value} to ${top.current_value}${unitSuffix}${datePart}.`
        : `${top.marker} is outside normal range (${top.current_value}${unitSuffix}).`;

  const numberedActions = [
    `1. What changed: ${headline}`,
    "2. Simple daily care: Drink 8 glasses of clean water, eat fresh home-cooked meals, and avoid excess sugar, fried snacks, or extra salt.",
    `3. Next step: Book an in-person checkup with a nearby ${primarySpecialty} doctor to catch this early before it becomes serious.`,
  ];

  return {
    risk_category: primaryCategory,
    risk_level: riskLevel,
    recommended_specialty: primarySpecialty,
    marker_comparison: comparisons.slice(0, 5),
    plain_summary: headline,
    numbered_actions: numberedActions,
  };
}

function describeMetricPlainWord(name: string, status: string, val: string): string {
  const lower = name.toLowerCase();
  const dir = status === "HIGH" ? "slightly high" : status === "LOW" ? "slightly low" : "normal";
  if (/hemoglobin|haemoglobin|\bhb\b/.test(lower)) {
    return `your blood oxygen protein (Hemoglobin ${val}) is ${dir}`;
  }
  if (/platelet|plt/.test(lower)) {
    return `your clotting cells that stop bleeding (Platelets ${val}) are ${dir}`;
  }
  if (/wbc|white blood|leucocyte|tlc|neutrophil|lymphocyte|eosinophil/.test(lower)) {
    return status === "Normal"
      ? `your infection-fighting white blood cells (${name} ${val}) look normal`
      : `your white blood cells (${name} ${val}) are ${dir}, which often points to a mild infection or allergy`;
  }
  if (/sugar|glucose|hba1c/.test(lower)) {
    return `your blood sugar (${name} ${val}) is ${dir}`;
  }
  if (/tsh|thyroid/.test(lower)) {
    return `your thyroid control hormone (${name} ${val}) is ${dir}`;
  }
  if (/cholesterol|ldl|hdl|triglyceride/.test(lower)) {
    return `your blood fat level (${name} ${val}) is ${dir}`;
  }
  return `your ${name} (${val}) is ${dir}`;
}

function buildStructuredPlainSummary(params: {
  fileName: string;
  reportType: string;
  reportDate: string;
  meta: DocumentMeta;
  metrics: ExtractedMetric[];
  medicines: ExtractedMedicine[];
  billItems: BillItem[];
  diagnosis: string;
  homeCareTips: string[];
  rawText: string;
  aiSummary?: string;
  language: CareFlowLanguage;
}): string {
  const {
    fileName,
    reportType,
    reportDate,
    meta,
    metrics,
    medicines,
    billItems,
    diagnosis,
    homeCareTips,
    rawText,
    aiSummary,
    language,
  } = params;

  // Preserve Gemini-generated localized / well-structured 3-point summary cleanly.
  if (
    aiSummary &&
    aiSummary.trim().length >= 20 &&
    (language !== "en" || (/what happened/i.test(aiSummary) && aiSummary.split("\n").length <= 14))
  ) {
    return aiSummary.trim();
  }

  const abnormal = metrics.filter((m) => m.status === "HIGH" || m.status === "LOW");
  const normalCount = metrics.length - abnormal.length;
  const sourceLabel = meta.lab_name ? `from **${meta.lab_name}**` : `("${fileName}")`;

  let point1 = "";
  if (metrics.length > 0) {
    if (abnormal.length > 0) {
      const topPhrases = abnormal
        .slice(0, 3)
        .map((m) => describeMetricPlainWord(m.name, m.status, m.value));
      const joined = topPhrases.length === 1
        ? topPhrases[0]
        : `${topPhrases.slice(0, -1).join(", ")}, and ${topPhrases[topPhrases.length - 1]}`;
      const restNote = normalCount > 0 ? " Most of your other counts are normal." : "";
      point1 = `Your ${reportType.toLowerCase()} ${sourceLabel}${reportDate ? ` (${reportDate})` : ""} shows ${joined}.${restNote}`;
    } else {
      point1 = `Good news — all ${metrics.length} test values read from your ${reportType.toLowerCase()} ${sourceLabel} look normal.`;
    }
  } else if (medicines.length > 0) {
    point1 = `Your prescription ${sourceLabel}${reportDate ? ` (${reportDate})` : ""} lists ${medicines.length} medicine${medicines.length === 1 ? "" : "s"}${diagnosis ? ` for ${diagnosis}` : ""}. Please confirm these medicine drafts before adding any reminders.`;
  } else if (billItems.length > 0 || meta.total_amount) {
    point1 = `Your bill ${sourceLabel}${reportDate ? ` (${reportDate})` : ""}${meta.total_amount ? ` shows a total of **${meta.total_amount}**` : " was read cleanly"}.`;
  } else {
    point1 = `Your uploaded file "${fileName}" ${sourceLabel} was read and saved safely.`;
  }

  const attentionLines: string[] = [];
  if (diagnosis && abnormal.length === 0) {
    attentionLines.push(`- **Problem Noted:** ${diagnosis}`);
  }
  if (metrics.length > 0) {
    if (abnormal.length > 0) {
      for (const m of abnormal.slice(0, 5)) {
        const rangePart = m.normal_range ? ` (Normal: ${m.normal_range})` : "";
        const valPart = `${m.value}${m.unit ? ` ${m.unit}` : ""}`.trim();
        const meanPart = m.simple_meaning ? ` — ${m.simple_meaning}` : "";
        attentionLines.push(
          `- **${m.name}:** ${valPart} — **${m.status}**${rangePart}${meanPart}`,
        );
      }
    } else {
      attentionLines.push(
        `- **Everything Checked Is Normal:** You can tap **View Full Lab Report Details** below anytime to see all ${metrics.length} numbers.`,
      );
    }
  } else if (medicines.length > 0) {
    for (const med of medicines.slice(0, 5)) {
      const medLink = `[${med.name}](medicine:${encodeURIComponent(med.name)})`;
      const doseInfo = [med.dosage, med.timing, med.duration].filter(Boolean).join(", ");
      const purposePart = med.simple_purpose ? ` — ${med.simple_purpose}` : "";
      attentionLines.push(`- ${medLink}${doseInfo ? ` (${doseInfo})` : ""}${purposePart}`);
    }
  } else if (billItems.length > 0 || meta.total_amount) {
    for (const b of billItems.slice(0, 5)) {
      attentionLines.push(`- **${b.description}:** ${b.amount}`);
    }
    if (meta.total_amount) {
      attentionLines.push(`- **Total Paid:** ${meta.total_amount}`);
    }
  } else if (rawText.trim().length > 0) {
    const cleanExcerpt = rawText
      .split(/\r?\n/)
      .map((l) => l.trim())
      .filter(Boolean)
      .slice(0, 5)
      .join(" • ");
    attentionLines.push(`- **Key Text Found:** ${cleanExcerpt}`);
  }

  const baseCare = homeCareTips.length > 0
    ? homeCareTips[0]
    : "Drink plenty of clean water, eat fresh home-cooked food, and get good rest.";
  const needsDoctorAttention = abnormal.length > 0 || Boolean(diagnosis);
  const cleanCare = baseCare.replace(/\[Nearest Clinics[^\]]*\]\([^)]+\)/gi, "").trim();
  const nextStepLine = needsDoctorAttention
    ? `${cleanCare} Show this report to a doctor at [Nearest Clinics & Hospitals](clinic:search).`
    : `${cleanCare} Keep eating healthy meals and ask a doctor anytime if you do not feel well.`;

  return [
    `1. **What Happened (Simple Summary):** ${point1}`,
    `2. **Items That Need Attention:**\n${attentionLines.join("\n")}`,
    `3. **Simple Next Step:** ${nextStepLine}`,
  ].join("\n\n");
}

function isThirdPersonReportNote(userNote: string): boolean {
  const lower = String(userNote ?? "").toLowerCase().trim();
  if (!lower) return false;
  return /\b(my\s+(?:sister|brother|mother|mom|mummy|amma|father|dad|papa|wife|husband|spouse|partner|daughter|son|kid|child|baby|niece|nephew|aunt|aunty|uncle|cousin|friend|roommate|colleague|neighbor|neighbour|grandmother|grandma|grandfather|grandpa|gf|bf|girlfriend|boyfriend|relative)|(?:one|a|an|that|this|the|other|another)\s+(?:girl|boy|woman|man|lady|gentleman|person|friend|kid|child|baby)|someone|somebody|for\s+(?:her|him|them))\b/i.test(
    lower,
  );
}

function buildSystemPrompt(language: CareFlowLanguage, detailLevel: CareFlowDetailLevel): string {
  return `You are CareFlow AI Vision Medical Document Reader. Read EVERY visible word, number, table row, medicine, and bill item from the uploaded medical image or PDF, and explain it clearly for children, young adults, and elderly users.

${languageInstruction(language)}
${detailLevelInstruction(detailLevel)}

SAFETY & ACCURACY RULES (MANDATORY):
- NEVER invent numbers, units, medicines, or diagnoses that are not visibly printed.
- NEVER mention telemedicine, video consultations, or online video calls.
- Report honest confidence ("high", "medium", or "low") for the whole document and for every individual metric and medicine. Mark blurry, handwritten, or partially cut-off values as "low" confidence.
- For canonical_test_key use distinct standard snake_case keys (especially: hba1c, glucose_fasting, glucose_post_meal, glucose_random, glucose_unspecified, ldl, hdl, cholesterol_total, triglycerides, creatinine, urea, bun, hemoglobin, platelets, wbc, tsh, alt, ast, bilirubin_total, vitamin_d, vitamin_b12). NEVER collapse ALT and AST into one key, and NEVER label random/post-meal sugar as fasting.
- Extract ALL rows completely—never skip normal tests or lower rows.
- Set overall_status as traffic light: "green" (all normal/routine), "amber" (1-2 abnormal values or mild finding to watch), "red" (3+ abnormal values or urgent/critical value needing prompt in-person doctor review).
- Flag every test result clearly as "HIGH", "LOW", or "Normal" by comparing value vs printed reference range.
- Populate numbered_steps with 3 to 4 short, easy action steps.
- NEVER create instructions implying CareFlow auto-saved medicines to reminders; medicines are returned as drafts for user confirmation.

DOCUMENT TYPES:
1. LAB / BLOOD REPORTS: lab_name, lab_address, lab_phone, report_date (YYYY-MM-DD), lab_number, patient_name, patient_age_gender, referred_by, pathologist_name, AND every row in extracted_metrics.
2. PRESCRIPTIONS & MEDICINE STRIPS: clinic/doctor name, report_date, diagnosis, AND every medicine in medicines (name, dosage, frequency, food_timing, duration_days or null, confidence, simple_purpose).
3. HOSPITAL / PHARMACY BILLS: lab_name, bill_no, report_date, every bill_items row, and total_amount.

plain_summary FORMAT:
1. **What Happened (Simple Summary):** Short overview without dumping a giant table.
2. **Items That Need Attention:** Only HIGH/LOW items (max 5 concise bullets), key medicines, or bill total.
3. **Simple Next Step:** Practical daily care + [Nearest Clinics & Hospitals](clinic:search) ONCE only when abnormal findings or diagnosis exist.`;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    // 1. Verify caller JWT
    const authHeader =
      req.headers.get("Authorization") || req.headers.get("authorization");
    if (!authHeader) {
      console.error("[careflow-analyze-report] 401: Missing Authorization header");
      return jsonResponse({ error: "Missing Authorization header" }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
    if (!supabaseUrl || !supabaseAnonKey) {
      console.error("[careflow-analyze-report] 500: Missing Supabase configuration");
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
      console.error("[careflow-analyze-report] 401: Invalid or expired token");
      return jsonResponse({ error: "Unauthorized: Invalid or expired token" }, 401);
    }

    // 2. Parse payload & enforce caller authorization in code (never rely solely on RLS)
    const body = await req.json().catch(() => ({}));
    const fileName = (body.file_name || "report.pdf").toString().trim();
    const title = (body.title || fileName).toString().trim();
    const storagePath = (body.storage_path || body.file_path || "").toString().trim();
    const rawMime = (body.mime_type || "application/pdf").toString().trim();
    const explicitPatientId = body.patient_id ? String(body.patient_id).trim() : null;
    const patientId = explicitPatientId || user.id;
    const isSelfUpload = patientId === user.id;
    const userNote = body.user_note ? String(body.user_note).trim() : "";
    const language = userNote
      ? detectMessageLanguage(userNote, normalizeLanguage(body.language))
      : normalizeLanguage(body.language);
    const detailLevel = normalizeDetailLevel(body.detail_level);
    const personScope = isThirdPersonReportNote(userNote) ? "third_person" : "first_person";
    const isThirdPerson = personScope === "third_person";
    const retryReportId = body.retry_report_id ? String(body.retry_report_id).trim() : "";
    const retryExtractionId = body.retry_extraction_id ? String(body.retry_extraction_id).trim() : "";
    const retryLogId = body.retry_log_id ? String(body.retry_log_id).trim() : "";
    let fileBase64 = cleanBase64Input((body.file_base64 || "").toString());

    if (!isSelfUpload) {
      const [docAccessRes, clinicAccessRes, adminRes] = await Promise.all([
        supabaseClient.rpc("careflow_has_active_access", {
          p_patient_id: patientId,
          p_doctor_id: user.id,
        }),
        supabaseClient.rpc("careflow_clinic_has_recent_or_active_access", {
          p_patient_id: patientId,
          p_clinic_id: user.id,
        }),
        supabaseClient.rpc("careflow_is_platform_admin", {
          p_user_id: user.id,
        }),
      ]);

      const authorized =
        docAccessRes.data === true ||
        clinicAccessRes.data === true ||
        adminRes.data === true;

      if (!authorized) {
        console.error("[careflow-analyze-report] 403: Caller not authorized for patient_id");
        return jsonResponse(
          {
            success: false,
            error: "Forbidden: caller is not authorized to analyze reports for this patient.",
            persistence: { storage_saved: false, db_saved: false },
          },
          403,
        );
      }
    }

    if (!storagePath) {
      return jsonResponse(
        {
          success: false,
          error: "storage_path (or file_path) is required to verify persistence in careflow-reports.",
          persistence: { storage_saved: false, db_saved: false },
        },
        400,
      );
    }

    if (!storagePath.startsWith(`${patientId}/`) || storagePath.includes("..")) {
      return jsonResponse(
        {
          success: false,
          error: "Forbidden: storage_path must reside inside the patient folder.",
          persistence: { storage_saved: false, db_saved: false },
        },
        403,
      );
    }

    // Download verified bytes from private bucket 'careflow-reports'
    let storageSaved = false;
    let fileSizeKb = body.file_size ? String(body.file_size) : "";
    let storageBuf: Uint8Array = new Uint8Array(0);
    try {
      const { data: blob, error: dlError } = await supabaseClient.storage
        .from("careflow-reports")
        .download(storagePath);

      if (dlError || !blob) {
        console.error("[careflow-analyze-report] Storage download failed:", dlError?.message);
        return jsonResponse(
          {
            success: false,
            error:
              dlError?.message ||
              "Storage verification failed: file could not be retrieved from careflow-reports.",
            persistence: { storage_saved: false, db_saved: false },
          },
          500,
        );
      }

      storageBuf = new Uint8Array(await blob.arrayBuffer());
      if (storageBuf.byteLength === 0) {
        return jsonResponse(
          {
            success: false,
            error: "Uploaded report file in Storage is empty (0 bytes).",
            persistence: { storage_saved: false, db_saved: false },
          },
          500,
        );
      }

      storageSaved = true;
      if (!fileSizeKb) {
        fileSizeKb = `${(storageBuf.byteLength / 1024).toFixed(1)} KB`;
      }
      if (!fileBase64) {
        fileBase64 = bytesToBase64(storageBuf);
      }
    } catch (storageErr) {
      console.error(
        "[careflow-analyze-report] Storage download exception:",
        storageErr instanceof Error ? storageErr.message : String(storageErr),
      );
      return jsonResponse(
        {
          success: false,
          error:
            storageErr instanceof Error
              ? `Storage verification exception: ${storageErr.message}`
              : "Storage verification failed.",
          persistence: { storage_saved: false, db_saved: false },
        },
        500,
      );
    }

    const mimeType = normalizeMimeType(rawMime, fileName, storageBuf);
    const isImageMime = mimeType.startsWith("image/");

    // Live signed URL is returned in the HTTP response ONLY (NOT persisted as permanent DB file_url).
    let liveSignedUrl = "";
    const { data: signedData, error: signedErr } = await supabaseClient.storage
      .from("careflow-reports")
      .createSignedUrl(storagePath, 3600);
    if (signedErr) {
      console.error("[careflow-analyze-report] Signed URL generation warning:", signedErr.message);
    } else if (signedData?.signedUrl) {
      liveSignedUrl = signedData.signedUrl;
    }

    // 3. Gemini 3 Vision Structured Extraction ONLY (no third-party OCR.space PHI transfer)
    const systemPrompt = buildSystemPrompt(language, detailLevel);
    const userPrompt = userNote
      ? `Read EVERY visible line carefully from "${fileName}" and answer the user's question: "${userNote}". Populate every field in the JSON schema accurately.`
      : `Read EVERY visible line carefully from "${fileName}" (whether lab report, prescription, medicine strip, or bill) and populate every field in the JSON schema accurately.`;

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY")?.trim();
    const visionErrors: string[] = [];
    const partialWarnings: string[] = [];
    let visionParsed: Record<string, unknown> | null = null;
    let visionModelUsed = "";
    let truncationDetected = false;
    let safetyBlocked = false;
    const deadlineMs = Date.now() + TOTAL_GEMINI_BUDGET_MS;

    if (!geminiApiKey) {
      const msg = "GEMINI_API_KEY secret is not configured in Supabase.";
      visionErrors.push(msg);
      console.error("[careflow-analyze-report]", msg);
    } else {
      const pass1 = await callGeminiVisionPass({
        apiKey: geminiApiKey,
        systemPrompt,
        userPrompt,
        mimeType,
        base64Data: fileBase64,
        deadlineMs,
      });
      visionParsed = pass1.parsed;
      visionErrors.push(...pass1.errors);
      truncationDetected = pass1.hadTruncation;
      safetyBlocked = pass1.hadSafetyBlock;
      if (visionParsed) {
        visionModelUsed = pass1.modelUsed;
      }

      // Pass 2: if caller sent a separate base64 payload that failed, retry strictly from verified Storage bytes
      // while keeping responseMimeType + responseSchema ENFORCED.
      const hadClientInlineBase64 = Boolean(body.file_base64);
      if (
        !visionParsed &&
        hadClientInlineBase64 &&
        !safetyBlocked &&
        deadlineMs - Date.now() >= 4000
      ) {
        const freshBase64 = bytesToBase64(storageBuf);
        if (freshBase64 !== fileBase64) {
          const pass2 = await callGeminiVisionPass({
            apiKey: geminiApiKey,
            systemPrompt,
            userPrompt,
            mimeType,
            base64Data: freshBase64,
            deadlineMs,
          });
          visionParsed = pass2.parsed;
          visionErrors.push(...pass2.errors);
          truncationDetected = truncationDetected || pass2.hadTruncation;
          safetyBlocked = safetyBlocked || pass2.hadSafetyBlock;
          if (visionParsed) {
            visionModelUsed = pass2.modelUsed;
          }
        }
      }
    }

    const todayStr = new Date().toISOString().split("T")[0];
    let reportDate: string =
      body.report_date && /^\d{4}-\d{2}-\d{2}$/.test(String(body.report_date).trim())
        ? String(body.report_date).trim()
        : todayStr;
    let reportType = body.report_type
      ? String(body.report_type).trim()
      : "Medical Report";
    let documentCategory = "medical_document";
    let diagnosis = "";
    let rawTextOut = "";
    let extractionConfidence: "high" | "medium" | "low" = visionParsed ? "medium" : "low";
    let healthConditions: string[] = [];
    let homeCareTips: string[] = [];
    let numberedSteps: string[] = [];
    let flaggedFindings: string[] = [];
    let extractedMetrics: ExtractedMetric[] = [];
    let canonicalMetrics: CanonicalMetric[] = [];
    let medicines: ExtractedMedicine[] = [];
    let billItems: BillItem[] = [];
    const docMeta: DocumentMeta = {
      lab_name: "",
      lab_address: "",
      lab_phone: "",
      lab_number: "",
      patient_name: "",
      patient_age_gender: "",
      referred_by: "",
      pathologist_name: "",
      bill_no: "",
      total_amount: "",
    };

    if (visionParsed) {
      if (
        visionParsed.report_date &&
        /^\d{4}-\d{2}-\d{2}$/.test(String(visionParsed.report_date).trim())
      ) {
        reportDate = String(visionParsed.report_date).trim();
      }
      if (visionParsed.report_type) {
        reportType = String(visionParsed.report_type).trim();
      }
      if (visionParsed.document_category) {
        documentCategory = String(visionParsed.document_category).trim();
      }
      if (visionParsed.diagnosis) {
        diagnosis = String(visionParsed.diagnosis).trim();
      }
      if (visionParsed.raw_text) {
        rawTextOut = String(visionParsed.raw_text).trim();
      }
      extractionConfidence = normalizeConfidence(visionParsed.confidence, "medium");

      const rawMeta =
        visionParsed.document_meta && typeof visionParsed.document_meta === "object"
          ? (visionParsed.document_meta as Record<string, unknown>)
          : visionParsed;
      docMeta.lab_name = String(rawMeta.lab_name ?? visionParsed.lab_name ?? "").trim();
      docMeta.lab_address = String(rawMeta.lab_address ?? "").trim();
      docMeta.lab_phone = String(rawMeta.lab_phone ?? "").trim();
      docMeta.lab_number = String(rawMeta.lab_number ?? rawMeta.lab_no ?? "").trim();
      docMeta.patient_name = String(rawMeta.patient_name ?? "").trim();
      docMeta.patient_age_gender = String(rawMeta.patient_age_gender ?? rawMeta.age_gender ?? "").trim();
      docMeta.referred_by = String(rawMeta.referred_by ?? "").trim();
      docMeta.pathologist_name = String(rawMeta.pathologist_name ?? "").trim();
      docMeta.bill_no = String(rawMeta.bill_no ?? "").trim();
      docMeta.total_amount = String(rawMeta.total_amount ?? "").trim();

      if (Array.isArray(visionParsed.extracted_metrics)) {
        for (const m of visionParsed.extracted_metrics) {
          if (!m || typeof m !== "object") continue;
          const row = m as Record<string, unknown>;
          const name = String(row.name ?? row.test_name ?? "").trim();
          if (!name) continue;
          const value = String(row.value ?? row.result ?? "-").trim();
          const unit = String(row.unit ?? "").trim();
          const normalRange = String(row.normal_range ?? row.reference_range ?? "").trim();
          const status = normalizeFlagStatus(row.status ?? row.flag);
          const conf = normalizeConfidence(row.confidence, extractionConfidence);
          const simpleMeaning = String(row.simple_meaning ?? "").trim();

          const cm = buildCanonicalMetric({
            name,
            canonical_test_key: row.canonical_test_key ? String(row.canonical_test_key) : undefined,
            value,
            unit,
            normal_range: normalRange,
            status,
            confidence: conf,
            simple_meaning: simpleMeaning,
          });
          canonicalMetrics.push(cm);
          extractedMetrics.push({
            name,
            canonical_test_key: cm.canonical_test_key,
            value,
            unit,
            normal_range: normalRange,
            status,
            confidence: conf,
            simple_meaning: simpleMeaning,
          });
        }
      }

      if (Array.isArray(visionParsed.medicines)) {
        medicines = visionParsed.medicines
          .filter((m: unknown) => m && typeof m === "object")
          .map((m: unknown) => {
            const med = m as Record<string, unknown>;
            const frequency = String(med.frequency ?? med.timing ?? "").trim();
            const foodTiming = String(med.food_timing ?? "").trim();
            const durationDaysRaw = med.duration_days;
            const durationDays =
              typeof durationDaysRaw === "number" && Number.isFinite(durationDaysRaw)
                ? Math.round(durationDaysRaw)
                : null;
            const combinedTiming = [frequency, foodTiming].filter(Boolean).join(" • ");
            const durationStr = durationDays
              ? `${durationDays} day${durationDays === 1 ? "" : "s"}`
              : String(med.duration ?? "").trim();
            return {
              name: String(med.name || "").trim(),
              dosage: String(med.dosage || "").trim(),
              frequency,
              food_timing: foodTiming,
              duration_days: durationDays,
              timing: combinedTiming || String(med.timing || "").trim(),
              duration: durationStr,
              confidence: normalizeConfidence(med.confidence, extractionConfidence),
              simple_purpose: String(med.simple_purpose ?? "").trim(),
            };
          })
          .filter((m) => m.name.length > 0);
      }

      if (Array.isArray(visionParsed.bill_items)) {
        billItems = visionParsed.bill_items
          .filter((b: unknown) => b && typeof b === "object")
          .map((b: unknown) => {
            const item = b as Record<string, unknown>;
            return {
              description: String(item.description ?? item.name ?? item.item ?? "Charge").trim(),
              quantity: String(item.quantity ?? item.qty ?? "").trim(),
              amount: String(item.amount ?? item.price ?? "").trim(),
              category: String(item.category ?? "").trim(),
            };
          })
          .filter((b) => b.description.length > 0);
      }

      if (Array.isArray(visionParsed.health_conditions)) {
        healthConditions = visionParsed.health_conditions
          .map((c: unknown) => String(c || "").trim())
          .filter(Boolean);
      }
      if (Array.isArray(visionParsed.home_care_tips)) {
        homeCareTips = visionParsed.home_care_tips
          .map((t: unknown) => String(t || "").trim())
          .filter(Boolean);
      }
      if (Array.isArray(visionParsed.numbered_steps)) {
        numberedSteps = visionParsed.numbered_steps
          .map((s: unknown) => String(s || "").trim())
          .filter(Boolean);
      }
      if (Array.isArray(visionParsed.flagged_findings)) {
        flaggedFindings = visionParsed.flagged_findings
          .map((f: unknown) => String(f || "").trim())
          .filter(Boolean);
      }
    }

    const abnormalMetricHighlights = extractedMetrics
      .filter((m) => m.status === "HIGH" || m.status === "LOW")
      .map(
        (m) =>
          `${m.name}: ${m.value}${m.unit ? ` ${m.unit}` : ""} (${m.status}${m.normal_range ? `, Normal: ${m.normal_range}` : ""})`,
      );
    if (abnormalMetricHighlights.length > 0) {
      flaggedFindings = Array.from(
        new Set<string>([...abnormalMetricHighlights, ...flaggedFindings]),
      );
    }

    const hasUsefulExtraction = Boolean(
      visionParsed &&
        (extractedMetrics.length > 0 ||
          medicines.length > 0 ||
          billItems.length > 0 ||
          rawTextOut.length >= 12 ||
          (visionParsed.plain_summary &&
            String(visionParsed.plain_summary).trim().length >= 20)),
    );
    const retryable = !hasUsefulExtraction;

    if (truncationDetected) {
      partialWarnings.push("AI output hit MAX_TOKENS limit; truncated response was rejected.");
    }
    if (safetyBlocked) {
      partialWarnings.push("AI refused this document due to content safety filters.");
    }

    let plainSummary = "";
    if (hasUsefulExtraction) {
      plainSummary = buildStructuredPlainSummary({
        fileName,
        reportType,
        reportDate,
        meta: docMeta,
        metrics: extractedMetrics,
        medicines,
        billItems,
        diagnosis,
        homeCareTips,
        rawText: rawTextOut,
        aiSummary: visionParsed?.plain_summary ? String(visionParsed.plain_summary).trim() : "",
        language,
      });
    } else {
      const reasonText = truncationDetected
        ? "This document was too long to finish reading in one pass."
        : safetyBlocked
          ? "CareFlow AI could not safely read this file."
          : "CareFlow AI could not read text from this file right now.";
      plainSummary =
        `1. **Document & Lab / Clinic Details:** "${fileName}" (${reportDate}) was saved safely in your CareFlow Storage.\n\n` +
        `2. **Items That Need Attention:** ${reasonText}\n\n` +
        `3. **Simple Next Step:** Tap **Retry Reading Report** below with a clearer photo or show this saved file to a doctor at [Nearest Clinics & Hospitals](clinic:search).`;
    }

    if (numberedSteps.length === 0) {
      numberedSteps = [
        hasUsefulExtraction
          ? "Review every extracted number and medicine draft before confirming."
          : "Upload a clearer, well-lit photo or PDF and tap Retry Reading Report.",
        "Drink clean water, eat fresh home-cooked meals, and rest well.",
        "Show this saved report to your doctor during an in-person visit if anything is flagged.",
      ];
    }

    // 4. Compute Early Risk Alert Candidate BEFORE DB writes so saved summaries include Section 4!
    let earlyRiskCandidate: EarlyRiskAlertPayload | null = null;
    if (!isThirdPerson && canonicalMetrics.length > 0) {
      const { data: priorRows, error: priorErr } = await supabaseClient
        .from("careflow_report_extractions")
        .select("id, report_date, created_at, review_status, canonical_metrics, extracted_metrics")
        .eq("patient_id", patientId)
        .lt("report_date", reportDate)
        .neq("review_status", "rejected")
        .order("report_date", { ascending: false })
        .limit(12);

      if (priorErr) {
        console.error("[careflow-analyze-report] Prior extraction lookup error:", priorErr.code, priorErr.message);
        partialWarnings.push(`Prior report comparison skipped: ${priorErr.message}`);
      } else if (Array.isArray(priorRows)) {
        earlyRiskCandidate = buildEarlyRiskAlertFromHistory({
          currentCanonical: canonicalMetrics,
          currentDate: reportDate,
          priorExtractions: priorRows as Array<Record<string, unknown>>,
        });
      }
    }

    if (earlyRiskCandidate) {
      plainSummary =
        `${plainSummary}\n\n` +
        `4. **Early Risk Alert (${earlyRiskCandidate.risk_level.toUpperCase()} • ${earlyRiskCandidate.risk_category}):**\n` +
        earlyRiskCandidate.numbered_actions.join("\n");
    }

    const overallStatus = deriveOverallTrafficLight({
      metrics: extractedMetrics,
      hasDiagnosis: Boolean(diagnosis),
      riskLevel: earlyRiskCandidate?.risk_level ?? null,
    });
    const modelOverallStatus =
      visionParsed?.overall_status === "red" ||
      visionParsed?.overall_status === "amber" ||
      visionParsed?.overall_status === "green"
        ? (visionParsed.overall_status as "green" | "amber" | "red")
        : overallStatus;
    const statusRank = { green: 0, amber: 1, red: 2 };
    const finalOverallStatus =
      statusRank[modelOverallStatus] > statusRank[overallStatus]
        ? modelOverallStatus
        : overallStatus;

    // 5. Persist report & draft extraction (no expiring signed URL stored in DB file_url!)
    const reportCategory = inferReportCategory(reportType, title, fileName, rawTextOut);
    const clinicOrLabName = docMeta.lab_name || "";
    const doctorNameMeta = (docMeta.referred_by || docMeta.pathologist_name || "").trim();
    const patientAgeAtReport = (docMeta.patient_age_gender || "").trim();
    const reportTimeMatch = String(rawTextOut ?? "").match(/\b(\d{1,2}:\d{2}\s*(?:AM|PM)?)\b/i);
    const reportTime = reportTimeMatch ? reportTimeMatch[1].trim() : "";
    const diagnosisSummary = diagnosis || (flaggedFindings.length > 0 ? flaggedFindings.join("; ") : plainSummary.slice(0, 280));
    const doctorNotesVerbatim = (userNote || diagnosis || "").trim();

    const structuredData = {
      document_category: documentCategory,
      report_category: reportCategory,
      report_date: reportDate,
      report_time: reportTime,
      report_type: reportType,
      lab_name: docMeta.lab_name,
      clinic_or_lab_name: clinicOrLabName,
      doctor_name: doctorNameMeta,
      patient_age_at_report: patientAgeAtReport,
      document_meta: docMeta,
      diagnosis,
      diagnosis_summary: diagnosisSummary,
      doctor_notes_verbatim: doctorNotesVerbatim,
      overall_status: finalOverallStatus,
      confidence: extractionConfidence,
      review_status: "draft",
      language,
      detail_level: detailLevel,
      medicines,
      medicines_json: medicines,
      medicine_drafts: medicines,
      health_conditions: healthConditions,
      extracted_metrics: extractedMetrics,
      canonical_metrics: canonicalMetrics,
      bill_items: billItems,
      total_amount: docMeta.total_amount,
      flagged_findings: flaggedFindings,
      home_care_tips: homeCareTips,
      numbered_steps: numberedSteps,
      raw_text: rawTextOut,
      plain_summary: plainSummary,
      summary: plainSummary,
      retryable,
      truncation_detected: truncationDetected,
      safety_blocked: safetyBlocked,
      storage_path: storagePath,
      mime_type: mimeType,
      file_name: fileName,
      person_scope: personScope,
      is_third_person: isThirdPerson,
      is_timeline_event: !isThirdPerson,
      ...(visionErrors.length > 0 && retryable
        ? { vision_errors: visionErrors.slice(-4) }
        : {}),
      ...(visionModelUsed ? { vision_pass: visionModelUsed } : {}),
    };

    const reportWritePayload: Record<string, unknown> = {
      patient_id: patientId,
      title,
      report_type: reportType,
      report_date: reportDate,
      lab_name: docMeta.lab_name || null,
      description: plainSummary,
      summary: plainSummary,
      // Persist durable storage_path instead of a 1-hour expiring signed URL.
      file_url: storagePath,
      storage_path: storagePath,
      file_name: fileName,
      mime_type: mimeType,
      file_size: fileSizeKb || null,
      diagnosis: diagnosis || null,
      medicines,
      structured_data: structuredData,
      extracted_data: structuredData,
    };
    const reportVaultExtras: Record<string, unknown> = {
      report_category: reportCategory,
      patient_age_at_report: patientAgeAtReport || null,
      report_time: reportTime || null,
      doctor_name: doctorNameMeta || null,
      clinic_or_lab_name: clinicOrLabName || null,
      diagnosis_summary: diagnosisSummary || null,
      doctor_notes_verbatim: doctorNotesVerbatim || null,
      medicines_json: medicines,
      raw_extracted_text: rawTextOut || null,
    };
    const reportWritePayloadWithVault: Record<string, unknown> = {
      ...reportWritePayload,
      ...reportVaultExtras,
    };
    if (body.clinic_id) {
      reportWritePayload.clinic_id = body.clinic_id;
      reportWritePayloadWithVault.clinic_id = body.clinic_id;
    }
    if (body.doctor_id) {
      reportWritePayload.doctor_id = body.doctor_id;
      reportWritePayloadWithVault.doctor_id = body.doctor_id;
    }
    if (body.appointment_id) {
      reportWritePayload.appointment_id = body.appointment_id;
      reportWritePayloadWithVault.appointment_id = body.appointment_id;
    }
    if (body.consultation_id) {
      reportWritePayload.consultation_id = body.consultation_id;
      reportWritePayloadWithVault.consultation_id = body.consultation_id;
    }

    let savedReport: Record<string, unknown> | null = null;
    let reportError: { message?: string; code?: string } | null = null;
    const attemptReportWrite = async (payload: Record<string, unknown>) => {
      if (retryReportId) {
        return await supabaseClient
          .from("careflow_reports")
          .update(payload)
          .eq("id", retryReportId)
          .eq("patient_id", patientId)
          .select()
          .maybeSingle();
      }
      return await supabaseClient
        .from("careflow_reports")
        .insert(payload)
        .select()
        .maybeSingle();
    };
    let repRes = await attemptReportWrite(reportWritePayloadWithVault);
    if (repRes.error && /column .* does not exist|PGRST204/i.test(`${repRes.error.code ?? ""} ${repRes.error.message ?? ""}`)) {
      repRes = await attemptReportWrite(reportWritePayload);
    }
    savedReport = repRes.data as Record<string, unknown> | null;
    reportError = repRes.error;

    if (reportError || !savedReport) {
      console.error("[careflow-analyze-report] careflow_reports write failed:", reportError?.code, reportError?.message);
      return jsonResponse(
        {
          success: false,
          error: reportError?.message || "Database persistence failed while saving report metadata.",
          persistence: {
            storage_saved: storageSaved,
            db_saved: false,
            report_id: null,
            extraction_id: null,
          },
        },
        500,
      );
    }

    // New AI extractions start as `review_status: 'draft'` until confirmed in UI.
    const extractionWritePayload = {
      patient_id: patientId,
      report_id: savedReport.id,
      file_name: fileName,
      storage_path: storagePath,
      mime_type: mimeType,
      report_date: reportDate,
      report_type: reportType,
      lab_name: docMeta.lab_name || null,
      plain_summary: plainSummary,
      extracted_metrics: extractedMetrics,
      canonical_metrics: canonicalMetrics,
      review_status: "draft",
      extraction_confidence: extractionConfidence,
      flagged_findings: flaggedFindings,
      diagnosis: diagnosis || null,
      medicines,
      raw_text: rawTextOut || null,
      structured_data: structuredData,
      extracted_data: structuredData,
    };

    const extractionWritePayloadWithVault: Record<string, unknown> = {
      ...extractionWritePayload,
      ...reportVaultExtras,
    };
    let savedExtraction: Record<string, unknown> | null = null;
    let extractionError: { message?: string; code?: string } | null = null;
    const attemptExtractionWrite = async (payload: Record<string, unknown>) => {
      if (retryExtractionId) {
        return await supabaseClient
          .from("careflow_report_extractions")
          .update(payload)
          .eq("id", retryExtractionId)
          .eq("patient_id", patientId)
          .select()
          .maybeSingle();
      }
      return await supabaseClient
        .from("careflow_report_extractions")
        .insert(payload)
        .select()
        .maybeSingle();
    };
    let extRes = await attemptExtractionWrite(extractionWritePayloadWithVault);
    if (extRes.error && /column .* does not exist|PGRST204/i.test(`${extRes.error.code ?? ""} ${extRes.error.message ?? ""}`)) {
      extRes = await attemptExtractionWrite(extractionWritePayload);
    }
    savedExtraction = extRes.data as Record<string, unknown> | null;
    extractionError = extRes.error;

    if (extractionError || !savedExtraction) {
      console.error("[careflow-analyze-report] careflow_report_extractions write failed:", extractionError?.code, extractionError?.message);
      return jsonResponse(
        {
          success: false,
          error: extractionError?.message || "Database persistence failed while saving extracted report metrics.",
          persistence: {
            storage_saved: storageSaved,
            db_saved: false,
            report_id: savedReport.id,
            extraction_id: null,
          },
        },
        500,
      );
    }

    const { error: linkErr } = await supabaseClient
      .from("careflow_reports")
      .update({ extraction_id: savedExtraction.id })
      .eq("id", savedReport.id);
    if (linkErr) {
      console.error("[careflow-analyze-report] careflow_reports.extraction_id link failed:", linkErr.code, linkErr.message);
      partialWarnings.push(`Report extraction link update failed: ${linkErr.message}`);
    }

    // Persist normalized permanent test rows (triggers auto-resolution of older alerts on Normal values)
    const normalCanonicalKeys: string[] = [];
    if (extractedMetrics.length > 0) {
      const testRowsPayload = extractedMetrics.map((m, idx) => {
        const cm = canonicalMetrics[idx];
        const statusNorm = String(m.status ?? "Normal").trim();
        const cKey = String(cm?.canonical_test_key || m.canonical_test_key || "").trim().toLowerCase();
        if (statusNorm.toLowerCase() === "normal" && cKey) {
          normalCanonicalKeys.push(cKey);
        }
        return {
          patient_id: patientId,
          report_id: savedReport.id,
          extraction_id: savedExtraction.id,
          report_category: reportCategory,
          report_date: reportDate,
          canonical_test_key: cKey,
          raw_name: m.name,
          raw_value: m.value,
          raw_unit: m.unit,
          canonical_value: cm?.canonical_value ?? parseNumericMarker(m.value),
          canonical_unit: cm?.canonical_unit ?? m.unit,
          ref_range: m.normal_range,
          status: statusNorm,
          simple_meaning: m.simple_meaning,
        };
      });
      const { error: trErr } = await supabaseClient
        .from("careflow_report_test_rows")
        .insert(testRowsPayload);
      if (trErr && !/does not exist|PGRST205/i.test(`${trErr.code ?? ""} ${trErr.message ?? ""}`)) {
        console.error("[careflow-analyze-report] careflow_report_test_rows insert warning:", trErr.code, trErr.message);
        partialWarnings.push(`Normalized test row save skipped: ${trErr.message}`);
      }
    }

    // Auto-resolve stale early_risk_alerts when a newer Normal value for the same canonical_test_key arrives
    if (!isThirdPerson && normalCanonicalKeys.length > 0) {
      try {
        await supabaseClient.rpc("careflow_resolve_alerts_for_normal_markers", {
          p_patient_id: patientId,
          p_normal_keys: Array.from(new Set(normalCanonicalKeys)),
          p_note: `Newer normal result recorded in ${reportType} (${reportDate})`,
        });
      } catch (_) {}
    }

    // Insert Early Risk Alert record (now that report_id exists for the FK).
    let earlyRiskAlert: EarlyRiskAlertPayload | null = null;
    if (earlyRiskCandidate) {
      const alertKeys = Array.from(
        new Set(
          earlyRiskCandidate.marker_comparison
            .map((mc) => String(mc.canonical_test_key ?? "").trim().toLowerCase())
            .filter(Boolean),
        ),
      );
      const alertInsertBase = {
        patient_id: patientId,
        dependent_id: body.dependent_id ?? null,
        report_id: savedReport.id,
        risk_category: earlyRiskCandidate.risk_category,
        risk_level: earlyRiskCandidate.risk_level,
        marker_comparison: earlyRiskCandidate.marker_comparison,
        plain_summary: earlyRiskCandidate.plain_summary,
        numbered_actions: earlyRiskCandidate.numbered_actions,
        recommended_specialty: earlyRiskCandidate.recommended_specialty,
      };
      let savedAlertRes = await supabaseClient
        .from("early_risk_alerts")
        .insert({
          ...alertInsertBase,
          status: "active",
          canonical_test_keys: alertKeys,
        })
        .select("id")
        .maybeSingle();
      if (savedAlertRes.error && /column .* does not exist|PGRST204/i.test(`${savedAlertRes.error.code ?? ""} ${savedAlertRes.error.message ?? ""}`)) {
        savedAlertRes = await supabaseClient
          .from("early_risk_alerts")
          .insert(alertInsertBase)
          .select("id")
          .maybeSingle();
      }
      const savedAlert = savedAlertRes.data;
      const alertErr = savedAlertRes.error;

      if (alertErr) {
        console.error("[careflow-analyze-report] early_risk_alerts insert failed:", alertErr.code, alertErr.message);
        partialWarnings.push(`Early risk alert save failed: ${alertErr.message}`);
      } else {
        earlyRiskAlert = {
          ...earlyRiskCandidate,
          ...(savedAlert?.id ? { id: String(savedAlert.id) } : {}),
        };
      }
    }

    // Sync first-person memory ONLY when extraction is self-uploaded and NOT low-confidence/retryable.
    // Transient abnormal lab findings use category 'report_finding' (never pollute 'condition').
    if (!isThirdPerson && isSelfUpload && hasUsefulExtraction && extractionConfidence !== "low") {
      const memoryEntries = new Map<
        string,
        { category: string; aiMemCategory: string; key: string; label: string; severity: string; notes: string }
      >();

      for (const cond of healthConditions) {
        const k = cond.toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "");
        if (k) {
          memoryEntries.set(k, {
            category: "condition",
            aiMemCategory: "condition",
            key: k,
            label: cond,
            severity: "",
            notes: `Draft from ${reportType}${docMeta.lab_name ? ` at ${docMeta.lab_name}` : ""} (${reportDate})`,
          });
        }
      }

      if (diagnosis && diagnosis.length >= 3) {
        const k = diagnosis.toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "");
        if (k) {
          memoryEntries.set(k, {
            category: "condition",
            aiMemCategory: "condition",
            key: k,
            label: diagnosis,
            severity: "moderate",
            notes: `Draft from ${reportType} (${reportDate})`,
          });
        }
      }

      for (const m of extractedMetrics) {
        if ((m.status === "HIGH" || m.status === "LOW") && m.confidence !== "low") {
          const k = `report_${m.canonical_test_key || m.name.toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "")}`;
          if (k.length > 7) {
            memoryEntries.set(k, {
              category: "report_finding",
              aiMemCategory: "report_finding",
              key: k,
              label: `${m.status} ${m.name}: ${m.value}${m.unit ? ` ${m.unit}` : ""}`,
              severity: "moderate",
              notes: `${m.normal_range ? `Normal: ${m.normal_range}. ` : ""}Recorded on ${reportDate}`,
            });
          }
        }
      }

      for (const mem of memoryEntries.values()) {
        const { error: hmErr } = await supabaseClient
          .from("careflow_patient_health_memory")
          .upsert(
            {
              patient_id: patientId,
              category: mem.category,
              condition_key: mem.key,
              condition_label: mem.label,
              severity: mem.severity || null,
              source: "report_upload",
              notes: mem.notes,
              is_active: true,
              last_updated_at: new Date().toISOString(),
            },
            { onConflict: "patient_id,condition_key" },
          );
        if (hmErr) {
          console.error("[careflow-analyze-report] careflow_patient_health_memory upsert failed:", hmErr.code, hmErr.message);
          partialWarnings.push(`Health memory sync failed: ${hmErr.message}`);
        }

        const { error: amErr } = await supabaseClient
          .from("careflow_ai_memory")
          .upsert(
            {
              patient_id: patientId,
              category: mem.aiMemCategory,
              fact_key: mem.key,
              fact_value: mem.label,
              updated_at: new Date().toISOString(),
            },
            { onConflict: "patient_id,fact_key" },
          );
        if (amErr) {
          console.error("[careflow-analyze-report] careflow_ai_memory upsert failed:", amErr.code, amErr.message);
          partialWarnings.push(`AI memory sync failed: ${amErr.message}`);
        }
      }
    }

    // Record summary & durable storage_path metadata into careflow_ai_daily_logs
    let logId: string | null = retryLogId || null;
    if (isSelfUpload) {
      const userBubble = userNote
        ? `Uploaded ${fileName}: ${userNote}`
        : `Uploaded medical report: ${fileName}`;
      const logStructuredTags = {
        symptoms: [],
        severity: "",
        triggers: [],
        meds_mentioned: isThirdPerson ? [] : medicines.map((m) => m.name),
        summary: plainSummary,
        person_scope: personScope,
        is_third_person: isThirdPerson,
        is_timeline_event: !isThirdPerson,
        overall_status: finalOverallStatus,
        confidence: extractionConfidence,
        review_status: "draft",
        lab_name: docMeta.lab_name,
        document_meta: docMeta,
        diagnosis,
        medicines,
        medicine_drafts: medicines,
        extracted_metrics: extractedMetrics,
        canonical_metrics: canonicalMetrics,
        bill_items: billItems,
        total_amount: docMeta.total_amount,
        numbered_steps: numberedSteps,
        report_id: savedReport.id,
        extraction_id: savedExtraction.id,
        storage_path: storagePath,
        file_name: fileName,
        mime_type: mimeType,
        retryable,
      };

      if (retryLogId) {
        const { data: updatedLog, error: updLogErr } = await supabaseClient
          .from("careflow_ai_daily_logs")
          .update({
            ai_reply: plainSummary,
            structured_tags: logStructuredTags,
            edited_at: new Date().toISOString(),
          })
          .eq("id", retryLogId)
          .eq("patient_id", patientId)
          .select("id")
          .maybeSingle();
        if (updLogErr) {
          console.error("[careflow-analyze-report] Timeline log update failed:", updLogErr.code, updLogErr.message);
          partialWarnings.push(`Timeline log update failed: ${updLogErr.message}`);
        } else if (updatedLog?.id) {
          logId = String(updatedLog.id);
        }
      }

      if (!logId) {
        const { data: savedLog, error: logErr } = await supabaseClient
          .from("careflow_ai_daily_logs")
          .insert({
            patient_id: patientId,
            log_date: reportDate || todayStr,
            raw_message: userBubble,
            ai_reply: plainSummary,
            structured_tags: logStructuredTags,
          })
          .select("id")
          .maybeSingle();

        if (logErr) {
          console.error("[careflow-analyze-report] Timeline log insert failed:", logErr.code, logErr.message);
          partialWarnings.push(`Timeline log save failed: ${logErr.message}`);
        } else {
          logId = savedLog?.id ? String(savedLog.id) : null;
        }
      }
    }

    const { error: auditErr } = await supabaseClient.from("careflow_audit_logs").insert({
      actor_id: user.id,
      action: retryReportId ? "report_reanalyzed" : "report_uploaded",
      resource_type: "careflow_reports",
      resource_id: String(savedReport.id),
      metadata: {
        extraction_id: savedExtraction.id,
        report_type: reportType,
        report_date: reportDate,
        overall_status: finalOverallStatus,
        confidence: extractionConfidence,
        review_status: "draft",
        metrics_count: extractedMetrics.length,
        medicines_count: medicines.length,
        bill_items_count: billItems.length,
        vision_pass: visionModelUsed || null,
        retryable,
        truncation_detected: truncationDetected,
        safety_blocked: safetyBlocked,
        warnings_count: partialWarnings.length,
      },
    });
    if (auditErr) {
      console.error("[careflow-analyze-report] Audit log insert failed:", auditErr.code, auditErr.message);
      partialWarnings.push(`Audit log failed: ${auditErr.message}`);
    }

    // Type 9: Enqueue privacy-safe ai_summary_ready notification (non-blocking)
    try {
      const svcKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
      if (svcKey) {
        const adminClient = createClient(supabaseUrl, svcKey);
        const { data: notifId, error: notifRpcErr } = await adminClient.rpc(
          "careflow_enqueue_notification",
          {
            p_user_id: patientId,
            p_type: "ai_summary_ready",
            p_category: "reports_records",
            p_title: "Report Summary Ready",
            p_body: "CareFlow AI finished explaining your report in simple steps.",
            p_target_screen: "ai_report_summary",
            p_target_id: String(savedReport.id),
            p_data_payload: {
              report_id: savedReport.id,
              extraction_id: savedExtraction.id,
            },
            p_dedupe_key: `ai_summary:${savedReport.id}:${savedExtraction.id}`,
          },
        );
        if (notifRpcErr) {
          console.error("[careflow-analyze-report] Notification RPC failed:", notifRpcErr.code, notifRpcErr.message);
        } else if (notifId) {
          const edgeUrl = `${supabaseUrl}/functions/v1/send-notification`;
          const cronSecret = Deno.env.get("CRON_SECRET") ?? "";
          const dispatchHeaders: Record<string, string> = {
            "Content-Type": "application/json",
            Authorization: `Bearer ${svcKey}`,
            apikey: svcKey,
          };
          if (cronSecret) dispatchHeaders["x-cron-secret"] = cronSecret;
          fetch(edgeUrl, {
            method: "POST",
            headers: dispatchHeaders,
            body: JSON.stringify({ notification_id: String(notifId) }),
          }).catch((dispErr) => {
            console.error("[careflow-analyze-report] Notification dispatch error:", dispErr instanceof Error ? dispErr.message : String(dispErr));
          });
        }
      }
    } catch (notifErr) {
      console.error("[careflow-analyze-report] Notification enqueue exception:", notifErr instanceof Error ? notifErr.message : String(notifErr));
    }

    const responseFileUrl = liveSignedUrl || storagePath;
    return jsonResponse({
      success: true,
      retryable,
      overall_status: finalOverallStatus,
      confidence: extractionConfidence,
      review_status: "draft",
      numbered_steps: numberedSteps,
      medicine_drafts: medicines,
      canonical_metrics: canonicalMetrics,
      person_scope: personScope,
      storage_path: storagePath,
      file_name: fileName,
      mime_type: mimeType,
      file_url: responseFileUrl,
      image_url: isImageMime ? responseFileUrl : null,
      report: {
        ...savedReport,
        extraction_id: savedExtraction.id,
        file_url: responseFileUrl,
      },
      extraction: {
        ...savedExtraction,
        lab_name: docMeta.lab_name,
        document_meta: docMeta,
        diagnosis,
        overall_status: finalOverallStatus,
        confidence: extractionConfidence,
        review_status: "draft",
        numbered_steps: numberedSteps,
        medicines,
        medicine_drafts: medicines,
        canonical_metrics: canonicalMetrics,
        bill_items: billItems,
        total_amount: docMeta.total_amount,
        raw_text: rawTextOut,
        structured_data: structuredData,
        extracted_data: structuredData,
        file_url: responseFileUrl,
        image_url: isImageMime ? responseFileUrl : null,
        storage_path: storagePath,
        mime_type: mimeType,
        retryable,
      },
      structured_data: structuredData,
      extracted_data: structuredData,
      early_risk_alert: earlyRiskAlert,
      vision_diagnostics: {
        vision_ok: !retryable,
        vision_pass: visionModelUsed || null,
        retryable,
        truncation_detected: truncationDetected,
        safety_blocked: safetyBlocked,
        errors: visionErrors.slice(-6),
      },
      persistence: {
        storage_saved: true,
        db_saved: true,
        partial_save: partialWarnings.length > 0,
        warnings: partialWarnings,
        report_id: savedReport.id,
        extraction_id: savedExtraction.id,
        log_id: logId,
        retryable,
      },
    });
  } catch (error) {
    console.error("Unhandled error in careflow-analyze-report:", error instanceof Error ? error.message : String(error));
    return jsonResponse(
      {
        success: false,
        error: error instanceof Error ? error.message : "Internal Server Error",
        persistence: { storage_saved: false, db_saved: false },
      },
      500,
    );
  }
});
