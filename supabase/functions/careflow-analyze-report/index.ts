import { createClient } from "supabase";

const VISION_MODELS = [
  "gemini-2.5-flash",
  "gemini-2.0-flash",
  "gemini-1.5-flash-latest",
  "gemini-2.5-pro",
];

const RETRY_BACKOFF_MS = [800, 1500];
const PER_CALL_TIMEOUT_MS = 8500;
const TOTAL_GEMINI_BUDGET_MS = 21000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-region",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

interface ExtractedMetric {
  name: string;
  value: string;
  unit: string;
  normal_range: string;
  status: string;
  simple_meaning: string;
}

interface ExtractedMedicine {
  name: string;
  dosage: string;
  timing: string;
  duration: string;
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

function parseNumericMarker(raw: string): number | null {
  const cleaned = String(raw ?? "").replace(/,/g, "");
  const m = cleaned.match(/-?\d+(?:\.\d+)?/);
  if (!m) return null;
  const val = Number(m[0]);
  return Number.isFinite(val) ? val : null;
}

function normalizeMarkerCategory(name: string): {
  key: string;
  label: string;
  category: string;
  specialty: string;
  direction: "up_bad" | "down_bad";
} | null {
  const n = name.toLowerCase();
  if (/hba1c|a1c/i.test(n)) {
    return {
      key: "hba1c",
      label: "HbA1c",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
    };
  }
  if (/fasting.*(sugar|glucose)|fbs|blood sugar|glucose/i.test(n)) {
    return {
      key: "blood_glucose",
      label: /fasting/i.test(n) ? "Fasting Blood Sugar" : "Blood Sugar",
      category: "Metabolic/Diabetes",
      specialty: "Endocrinology",
      direction: "up_bad",
    };
  }
  if (/ldl|triglyceride|total cholesterol|cholesterol/i.test(n)) {
    return {
      key: /ldl/i.test(n) ? "ldl" : /triglyceride/i.test(n) ? "triglycerides" : "cholesterol",
      label: /ldl/i.test(n) ? "LDL Cholesterol" : /triglyceride/i.test(n) ? "Triglycerides" : "Total Cholesterol",
      category: "Cardiac",
      specialty: "Cardiology",
      direction: "up_bad",
    };
  }
  if (/creatinine|urea|bun/i.test(n)) {
    return {
      key: /urea|bun/i.test(n) ? "urea" : "creatinine",
      label: /urea|bun/i.test(n) ? "Blood Urea" : "Serum Creatinine",
      category: "Renal",
      specialty: "Nephrology",
      direction: "up_bad",
    };
  }
  if (/hemoglobin|hb\b/i.test(n)) {
    return {
      key: "hemoglobin",
      label: "Hemoglobin",
      category: "Hematology",
      specialty: "General Physician",
      direction: "down_bad",
    };
  }
  if (/platelet/i.test(n)) {
    return {
      key: "platelets",
      label: "Platelets",
      category: "Hematology",
      specialty: "General Physician",
      direction: "down_bad",
    };
  }
  if (/tsh|thyroid/i.test(n)) {
    return {
      key: "tsh",
      label: "TSH (Thyroid)",
      category: "Thyroid",
      specialty: "Endocrinology",
      direction: "up_bad",
    };
  }
  if (/sgpt|alt|sgot|ast/i.test(n)) {
    return {
      key: "liver_enzyme",
      label: name.trim(),
      category: "Liver",
      specialty: "Gastroenterology",
      direction: "up_bad",
    };
  }
  return null;
}

function buildEarlyRiskAlertFromHistory(params: {
  currentMetrics: ExtractedMetric[];
  currentDate: string;
  priorExtractions: Array<Record<string, unknown>>;
}): EarlyRiskAlertPayload | null {
  const { currentMetrics, currentDate, priorExtractions } = params;
  if (!Array.isArray(currentMetrics) || currentMetrics.length === 0) return null;

  const priorByKey = new Map<
    string,
    { value: number; rawValue: string; unit: string; date: string }
  >();

  for (const prev of priorExtractions) {
    const prevDate = String(prev.report_date ?? prev.created_at ?? "").slice(0, 10);
    const prevList = Array.isArray(prev.extracted_metrics)
      ? prev.extracted_metrics
      : [];
    for (const item of prevList) {
      if (!item || typeof item !== "object") continue;
      const m = item as Record<string, unknown>;
      const rawName = String(m.name ?? m.test_name ?? "").trim();
      const rawVal = String(m.value ?? m.result ?? "").trim();
      const spec = normalizeMarkerCategory(rawName);
      const numVal = parseNumericMarker(rawVal);
      if (!spec || numVal == null || priorByKey.has(spec.key)) continue;
      priorByKey.set(spec.key, {
        value: numVal,
        rawValue: rawVal,
        unit: String(m.unit ?? "").trim(),
        date: prevDate,
      });
    }
  }

  const comparisons: EarlyRiskComparisonItem[] = [];
  let primaryCategory = "General";
  let primarySpecialty = "General Physician";
  let trendWorsenedCount = 0;
  let highFlagCount = 0;

  for (const m of currentMetrics) {
    const spec = normalizeMarkerCategory(m.name);
    const currNum = parseNumericMarker(m.value);
    const statusUpper = String(m.status ?? "").toUpperCase();
    const isAbnormal = statusUpper === "HIGH" || statusUpper === "LOW";

    if (spec && currNum != null) {
      const prior = priorByKey.get(spec.key);
      if (prior && prior.value > 0) {
        const pctChange = (currNum - prior.value) / prior.value;
        const worsenedUp = spec.direction === "up_bad" && pctChange >= 0.08;
        const worsenedDown = spec.direction === "down_bad" && pctChange <= -0.08;
        if (worsenedUp || worsenedDown) {
          trendWorsenedCount++;
          if (primaryCategory === "General") {
            primaryCategory = spec.category;
            primarySpecialty = spec.specialty;
          }
          comparisons.push({
            marker: spec.label,
            previous_value: prior.rawValue,
            current_value: m.value,
            unit: m.unit || prior.unit,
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
          previous_value: prior?.rawValue ?? "Normal",
          current_value: m.value,
          unit: m.unit,
          trend: "abnormal",
          previous_date: prior?.date ?? "",
          current_date: currentDate,
        });
      }
    } else if (isAbnormal) {
      highFlagCount++;
      comparisons.push({
        marker: m.name,
        previous_value: "Normal",
        current_value: m.value,
        unit: m.unit,
        trend: "abnormal",
        previous_date: "",
        current_date: currentDate,
      });
    }
  }

  if (comparisons.length === 0) return null;

  const riskLevel: "low" | "moderate" | "high" =
    trendWorsenedCount >= 2 || (trendWorsenedCount >= 1 && highFlagCount >= 1) || highFlagCount >= 3
      ? "high"
      : "moderate";

  const top = comparisons[0];
  const unitSuffix = top.unit ? ` ${top.unit}` : "";
  const headline =
    top.trend === "up"
      ? `${top.marker} rose from ${top.previous_value} to ${top.current_value}${unitSuffix}.`
      : top.trend === "down"
        ? `${top.marker} dropped from ${top.previous_value} to ${top.current_value}${unitSuffix}.`
        : `${top.marker} is outside normal range (${top.current_value}${unitSuffix}).`;

  const numberedActions = [
    `1. What changed: ${headline}`,
    `2. Simple daily care: Drink 8 glasses of clean water, eat fresh home-cooked meals, and avoid excess sugar, fried snacks, or extra salt.`,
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
  const stripped = dataUrlIdx >= 0
    ? trimmed.slice(dataUrlIdx + 8)
    : trimmed;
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
  if (ext === "pdf") return "application/pdf";
  if (ext === "jpg" || ext === "jpeg") return "image/jpeg";
  return "application/pdf";
}

function extractGeminiText(geminiData: Record<string, unknown>): string {
  const candidates = Array.isArray(geminiData?.candidates)
    ? geminiData.candidates
    : [];
  const firstCandidate =
    candidates[0] && typeof candidates[0] === "object"
      ? (candidates[0] as Record<string, unknown>)
      : null;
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

  if (nonThoughtTexts.length > 0) {
    return nonThoughtTexts.join("\n").trim();
  }

  const anyTextPart = parts.find(
    (p: unknown) =>
      p &&
      typeof p === "object" &&
      typeof (p as Record<string, unknown>).text === "string",
  ) as Record<string, unknown> | undefined;

  return anyTextPart?.text ? String(anyTextPart.text).trim() : "";
}

function parseGeminiJsonSafe(rawText: string): Record<string, unknown> | null {
  if (!rawText.trim()) return null;
  const cleaned = stripJsonFences(rawText);
  try {
    const parsed = JSON.parse(cleaned);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
  } catch (_) {}

  const firstBrace = cleaned.indexOf("{");
  const lastBrace = cleaned.lastIndexOf("}");
  if (firstBrace >= 0 && lastBrace > firstBrace) {
    try {
      const sliced = cleaned.slice(firstBrace, lastBrace + 1);
      const parsed = JSON.parse(sliced);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        return parsed as Record<string, unknown>;
      }
    } catch (_) {}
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

/**
 * Fast multi-model Gemini Vision caller (`gemini-2.5-flash` -> `gemini-2.0-flash`
 * -> `gemini-1.5-flash-latest` -> `gemini-2.5-pro`) bounded by per-call 8.5s
 * timeouts and 21s total budget so OCR fallback still runs quickly if Google
 * experiences a 503/429 outage.
 */
async function callGeminiVisionPass(params: {
  apiKey: string;
  systemPrompt: string;
  userPrompt: string;
  mimeType: string;
  base64Data: string;
  useJsonMode: boolean;
}): Promise<{
  parsed: Record<string, unknown> | null;
  rawText: string;
  errors: string[];
  hadTransientError: boolean;
  hadPermanentError: boolean;
  modelUsed: string;
}> {
  const { apiKey, systemPrompt, userPrompt, mimeType, base64Data, useJsonMode } =
    params;

  const errors: string[] = [];
  let hadTransientError = false;
  let hadPermanentError = false;
  const startMs = Date.now();
  let activeModels = [...VISION_MODELS];
  const totalRounds = RETRY_BACKOFF_MS.length + 1;

  for (let round = 0; round < totalRounds && activeModels.length > 0; round++) {
    if (Date.now() - startMs >= TOTAL_GEMINI_BUDGET_MS) {
      errors.push("Gemini vision budget reached; proceeding to OCR fallback.");
      break;
    }

    if (round > 0) {
      const delayMs = RETRY_BACKOFF_MS[round - 1] ?? 1500;
      if (Date.now() - startMs + delayMs >= TOTAL_GEMINI_BUDGET_MS) {
        break;
      }
      await sleep(delayMs);
    }

    const nextRoundModels: string[] = [];
    for (const model of activeModels) {
      if (Date.now() - startMs >= TOTAL_GEMINI_BUDGET_MS) break;

      const baseGenConfig: Record<string, unknown> = {
        temperature: 0.1,
        maxOutputTokens: 8192,
        ...(useJsonMode ? { responseMimeType: "application/json" } : {}),
        ...(model === "gemini-2.5-flash"
          ? { thinkingConfig: { thinkingBudget: 0 } }
          : {}),
      };

      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), PER_CALL_TIMEOUT_MS);

      try {
        const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;
        const res = await fetch(url, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          signal: controller.signal,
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
            generationConfig: baseGenConfig,
          }),
        });
        clearTimeout(timer);

        if (res.status !== 200) {
          const errText = await res.text().catch(() => "");
          const conciseErr = `${model} HTTP ${res.status}: ${errText.slice(0, 180)}`;
          console.error(`[careflow-analyze-report] ${conciseErr}`);
          errors.push(conciseErr);

          if (isTransientStatus(res.status)) {
            hadTransientError = true;
            nextRoundModels.push(model);
          } else {
            hadPermanentError = true;
          }
          continue;
        }

        const data = (await res.json()) as Record<string, unknown>;
        const candidateText = extractGeminiText(data);
        if (!candidateText) {
          const msg = `${model} returned empty candidate text`;
          console.error(`[careflow-analyze-report] ${msg}`);
          errors.push(msg);
          nextRoundModels.push(model);
          continue;
        }

        const parsed = parseGeminiJsonSafe(candidateText);
        if (parsed) {
          return {
            parsed,
            rawText: candidateText,
            errors,
            hadTransientError,
            hadPermanentError,
            modelUsed: model,
          };
        }

        const parseMsg = `${model} non-JSON output`;
        console.error(`[careflow-analyze-report] ${parseMsg}`);
        errors.push(parseMsg);
        if (!useJsonMode) {
          return {
            parsed: null,
            rawText: candidateText,
            errors,
            hadTransientError,
            hadPermanentError,
            modelUsed: model,
          };
        }
        nextRoundModels.push(model);
      } catch (err) {
        clearTimeout(timer);
        const msg = `${model} error: ${err instanceof Error ? err.message : String(err)}`;
        console.error(`[careflow-analyze-report] ${msg}`);
        errors.push(msg);
        hadTransientError = true;
        nextRoundModels.push(model);
      }
    }

    activeModels = Array.from(new Set(nextRoundModels));
    if (!hadTransientError) {
      break;
    }
  }

  return {
    parsed: null,
    rawText: "",
    errors,
    hadTransientError,
    hadPermanentError,
    modelUsed: "",
  };
}

/**
 * Automatic OCR fallback via OCR.space (`OCREngine=2`, `isTable=true`, `scale=true`,
 * falling back to URL mode for >980KB files and OCREngine=1 if needed) so medical
 * reports, prescriptions, and bills still extract completely during Gemini 503 spikes.
 */
async function callOcrSpaceFallback(params: {
  storageBuf: Uint8Array;
  fileName: string;
  mimeType: string;
  signedUrl: string;
}): Promise<{ text: string; errors: string[] }> {
  const { storageBuf, fileName, mimeType, signedUrl } = params;
  const ocrKey = Deno.env.get("OCR_SPACE_API_KEY") || "helloworld";
  const errors: string[] = [];

  const fileExt = (() => {
    if (mimeType === "image/png") return "PNG";
    if (mimeType === "image/jpeg") return "JPG";
    if (mimeType === "image/webp") return "PNG";
    if (mimeType === "application/pdf") return "PDF";
    const ext = fileName.includes(".") ? fileName.split(".").pop()!.toUpperCase() : "JPG";
    return ["PNG", "JPG", "JPEG", "PDF", "GIF", "TIF", "TIFF", "BMP"].includes(ext)
      ? ext
      : "JPG";
  })();

  const runOcrRequest = async (opts: {
    useUrl: boolean;
    engine: "1" | "2";
  }): Promise<string> => {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 14000);
    try {
      const form = new FormData();
      form.append("apikey", ocrKey);
      form.append("language", "eng");
      form.append("isOverlayRequired", "false");
      form.append("scale", "true");
      form.append("isTable", "true");
      form.append("OCREngine", opts.engine);
      if (opts.useUrl && signedUrl.startsWith("http")) {
        form.append("url", signedUrl);
        form.append("filetype", fileExt);
      } else {
        const safeName = fileName.includes(".")
          ? fileName
          : `upload.${fileExt.toLowerCase()}`;
        const blob = new Blob([storageBuf], { type: mimeType });
        form.append("file", blob, safeName);
      }

      const res = await fetch("https://api.ocr.space/parse/image", {
        method: "POST",
        signal: controller.signal,
        body: form,
      });
      clearTimeout(timer);

      if (!res.ok) {
        const body = await res.text().catch(() => "");
        errors.push(`OCR.space engine=${opts.engine} HTTP ${res.status}: ${body.slice(0, 140)}`);
        return "";
      }

      const data = (await res.json()) as Record<string, unknown>;
      if (data?.IsErroredOnProcessing === true) {
        const msgArr = Array.isArray(data.ErrorMessage)
          ? data.ErrorMessage
          : [data.ErrorMessage];
        errors.push(
          `OCR.space engine=${opts.engine} err: ${msgArr.filter(Boolean).join("; ")}`,
        );
        return "";
      }

      const results = Array.isArray(data?.ParsedResults)
        ? (data.ParsedResults as Array<Record<string, unknown>>)
        : [];
      const parsedText = results
        .map((r) => String(r?.ParsedText ?? "").trim())
        .filter(Boolean)
        .join("\n")
        .trim();
      if (!parsedText) {
        errors.push(`OCR.space engine=${opts.engine} returned empty text`);
      }
      return parsedText;
    } catch (err) {
      clearTimeout(timer);
      errors.push(
        `OCR.space engine=${opts.engine} exception: ${err instanceof Error ? err.message : String(err)}`,
      );
      return "";
    }
  };

  // Prefer multipart upload under 980KB; use signedUrl if larger (>1MB limit on free OCR tier)
  const preferUrl = storageBuf.byteLength > 980000 && signedUrl.startsWith("http");
  let text = await runOcrRequest({ useUrl: preferUrl, engine: "2" });
  if (!text && !preferUrl && signedUrl.startsWith("http")) {
    text = await runOcrRequest({ useUrl: true, engine: "2" });
  }
  if (!text) {
    text = await runOcrRequest({ useUrl: preferUrl, engine: "1" });
  }
  return { text, errors };
}

const KNOWN_TEST_EXPLANATIONS: Array<[RegExp, string]> = [
  [/hemoglobin|haemoglobin|\bhb\b/i, "Shows the protein in red blood cells that carries oxygen through your body."],
  [/\bwbc\b|white blood|total leucocyte|tlc/i, "Measures white blood cells that help fight germs and infections."],
  [/\brbc\b|red blood/i, "Counts red blood cells that deliver oxygen to your organs."],
  [/platelet|plt/i, "Counts tiny blood cells that help stop bleeding when you get a cut."],
  [/fasting.*sugar|fasting.*glucose|\bfbs\b/i, "Shows blood sugar level after fasting (not eating) overnight."],
  [/post.*prandial|ppbs|random.*sugar|random.*glucose|blood sugar|blood glucose/i, "Measures the amount of sugar moving in your blood."],
  [/hba1c|glycated/i, "Shows your average blood sugar level over the past 2 to 3 months."],
  [/\btsh\b/i, "Measures thyroid gland control hormone that keeps energy and body weight balanced."],
  [/\bt3\b|\bt4\b|thyroxine|triiodothyronine/i, "Measures thyroid hormones that control energy, heartbeat, and body heat."],
  [/cholesterol/i, "Measures fat levels carried in the blood vessels."],
  [/\bldl\b/i, "So-called 'bad' cholesterol that can build up in blood vessels if high."],
  [/\bhdl\b/i, "So-called 'good' cholesterol that helps clean fat out of your blood."],
  [/triglyceride/i, "A type of fat in the blood from extra calories or sweet/oily food."],
  [/creatinine|egfr/i, "Checks how well your kidneys are cleaning waste out of your blood."],
  [/urea|\bbun\b/i, "Checks kidney waste filtering and body protein balance."],
  [/bilirubin/i, "A yellow pigment checked to see how well your liver is working."],
  [/sgot|ast\b|sgpt|alt\b/i, "Liver enzymes checked to look for liver stress or swelling."],
  [/vitamin\s*d|vit\s*d/i, "Checks vitamin D that keeps bones and muscles strong."],
  [/vitamin\s*b12|b12/i, "Checks vitamin B12 needed for healthy nerves and blood cells."],
  [/calcium/i, "Checks calcium needed for strong bones, teeth, and muscles."],
  [/sodium|potassium|electrolyte/i, "Checks body salts needed for water balance and heartbeat."],
  [/uric acid/i, "Measures waste that can cause joint pain if too high."],
  [/esr|crp/i, "Checks for swelling or infection inside the body."],
];

const KNOWN_MEDICINE_PURPOSES: Array<[RegExp, string]> = [
  [/dolo|paracetamol|crocin|calpol/i, "Helps lower fever and ease body pain or headache."],
  [/metformin|glycomet/i, "Helps keep daily blood sugar levels steady."],
  [/thyronorm|levothyroxine|eltroxin/i, "Replaces thyroid hormone to keep energy steady."],
  [/azithromycin|azee/i, "Antibiotic medicine used to clear bacterial infections."],
  [/amoxicillin|augmentin|mox/i, "Antibiotic medicine prescribed by doctors for bacterial infection."],
  [/pantoprazole|pan|omeprazole|rabeprazole/i, "Calms stomach acid and eases gas or heartburn."],
  [/cetirizine|levocet|montair|montelukast/i, "Eases sneezing, runny nose, allergies, and itching."],
  [/ibuprofen|combiflam|diclofenac|aceclofenac/i, "Helps relieve pain and swelling."],
  [/atorvastatin|rosuvastatin/i, "Helps lower high blood fat (cholesterol)."],
  [/amlodipine|telmisartan|losartan|metoprolol/i, "Helps keep blood pressure within a healthy range."],
];

function lookupSimpleTestMeaning(testName: string, status: string): string {
  for (const [pattern, explanation] of KNOWN_TEST_EXPLANATIONS) {
    if (pattern.test(testName)) {
      if (status === "HIGH") {
        return `${explanation} This number is above normal.`;
      }
      if (status === "LOW") {
        return `${explanation} This number is below normal.`;
      }
      return explanation;
    }
  }
  if (status === "HIGH") return "This measured value is above the normal range printed on the report.";
  if (status === "LOW") return "This measured value is below the normal range printed on the report.";
  return "This measured value falls inside the normal reference range.";
}

function normalizeOcrDate(rawDate: string): string {
  const mIso = rawDate.match(/^(\d{4})[\/\-](\d{1,2})[\/\-](\d{1,2})$/);
  if (mIso) {
    return `${mIso[1]}-${mIso[2].padStart(2, "0")}-${mIso[3].padStart(2, "0")}`;
  }
  const mDmy = rawDate.match(/^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{2,4})$/);
  if (mDmy) {
    const yr = mDmy[3].length === 2 ? `20${mDmy[3]}` : mDmy[3];
    const mon = Number(mDmy[2]);
    const day = Number(mDmy[1]);
    if (mon >= 1 && mon <= 12 && day >= 1 && day <= 31) {
      return `${yr}-${String(mon).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
    }
  }
  return "";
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

function compareMetricAgainstRange(
  valStr: string,
  rangeStr: string,
  printedFlag: string,
): string {
  if (printedFlag) {
    const norm = normalizeFlagStatus(printedFlag);
    if (norm === "HIGH" || norm === "LOW") return norm;
  }
  const numVal = parseFloat(valStr.replace(/,/g, ""));
  if (!Number.isFinite(numVal) || !rangeStr) return "Normal";

  const dashMatch = rangeStr.match(
    /(-?\d[\d,]*(?:\.\d+)?)\s*(?:-|to|–)\s*(-?\d[\d,]*(?:\.\d+)?)/i,
  );
  if (dashMatch) {
    const lo = parseFloat(dashMatch[1].replace(/,/g, ""));
    const hi = parseFloat(dashMatch[2].replace(/,/g, ""));
    if (Number.isFinite(lo) && Number.isFinite(hi)) {
      if (numVal < lo) return "LOW";
      if (numVal > hi) return "HIGH";
      return "Normal";
    }
  }
  const ltMatch = rangeStr.match(
    /^(?:<|up\s*to|below)\s*(-?\d[\d,]*(?:\.\d+)?)/i,
  );
  if (ltMatch) {
    const hi = parseFloat(ltMatch[1].replace(/,/g, ""));
    if (Number.isFinite(hi)) return numVal > hi ? "HIGH" : "Normal";
  }
  const gtMatch = rangeStr.match(
    /^(?:>|above)\s*(-?\d[\d,]*(?:\.\d+)?)/i,
  );
  if (gtMatch) {
    const lo = parseFloat(gtMatch[1].replace(/,/g, ""));
    if (Number.isFinite(lo)) return numVal < lo ? "LOW" : "Normal";
  }
  return "Normal";
}

/**
 * Deterministic zero-dependency medical parser transforming raw OCR text into
 * structured JSON (`document_meta`, `extracted_metrics`, `medicines`, `bill_items`,
 * `diagnosis`, `health_conditions`, `home_care_tips`) when LLM endpoints return 503.
 */
function parseOcrTextToMedicalReport(
  ocrText: string,
  fileName: string,
  todayStr: string,
): Record<string, unknown> {
  const lines = ocrText
    .split(/\r?\n/)
    .map((l) => l.replace(/\s+/g, " ").trim())
    .filter(Boolean);
  const fullLower = ocrText.toLowerCase();

  const meta: DocumentMeta = {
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

  let extractedDate = todayStr;
  for (const line of lines.slice(0, 14)) {
    if (
      !meta.lab_name &&
      /(diagnostic|pathology|laboratory|\blab\b|hospital|clinic|pharmacy|health\s*care|medical\s*cent|apollo|lal\s*path|thyrocare|metropolis|vijaya|medplus|kims|yashoda)/i.test(
        line,
      )
    ) {
      meta.lab_name = line.slice(0, 90);
    }
    if (!meta.lab_phone) {
      const ph = line.match(/(?:\+?91[\s-]?)?[6-9]\d{9}|0\d{2,4}[\s-]?\d{6,8}/);
      if (ph) meta.lab_phone = ph[0].trim();
    }
  }
  if (!meta.lab_name && lines.length > 0 && lines[0].length >= 3) {
    meta.lab_name = lines[0].slice(0, 80);
  }

  for (const line of lines) {
    if (extractedDate === todayStr) {
      const dm = line.match(/\b(\d{1,4}[\/\-]\d{1,2}[\/\-]\d{2,4})\b/);
      if (dm) {
        const norm = normalizeOcrDate(dm[1]);
        if (norm) extractedDate = norm;
      }
    }
    if (!meta.patient_name) {
      const pm = line.match(
        /(?:patient\s*name|name\s*of\s*patient)\s*[:\-]\s*([A-Za-z.\s]{2,40})/i,
      );
      if (pm) {
        meta.patient_name = pm[1]
          .split(/\b(?:age|sex|gender|date|lab|id|ref)\b/i)[0]
          .trim();
      }
    }
    if (!meta.patient_age_gender) {
      const ag = line.match(
        /(?:age\s*[\/&]?\s*(?:sex|gender)?\s*[:\-]\s*)?(\d{1,3}\s*(?:yrs?|years?)?\s*[\/,\s]*(?:male|female|m|f))\b/i,
      );
      if (ag) meta.patient_age_gender = ag[1].trim();
    }
    if (!meta.lab_number) {
      const ln = line.match(
        /(?:lab\s*(?:no|id)|sample\s*(?:no|id)|reg(?:n)?\.?\s*no)\s*[:\.#\-\s]*([A-Za-z0-9\/-]{3,24})/i,
      );
      if (ln) meta.lab_number = ln[1].trim();
    }
    if (!meta.bill_no) {
      const bn = line.match(
        /(?:bill\s*(?:no|#)|invoice\s*(?:no|#)|receipt\s*(?:no|#))\s*[:\.#\-\s]*([A-Za-z0-9\/-]{2,24})/i,
      );
      if (bn) meta.bill_no = bn[1].trim();
    }
    if (!meta.referred_by) {
      const rf = line.match(
        /(?:ref(?:erred)?\.?\s*(?:by|doctor)|consultant)\s*[:\-]\s*([A-Za-z.\s]{2,45})/i,
      );
      if (rf) {
        meta.referred_by = rf[1]
          .split(/\b(?:date|sample|lab|age)\b/i)[0]
          .trim();
      }
    }
    if (!meta.pathologist_name) {
      const pt = line.match(
        /(?:pathologist|verified\s*by)\s*[:\-]\s*([A-Za-z.\s]{2,45})/i,
      );
      if (pt) meta.pathologist_name = pt[1].trim();
    }
  }

  // Extract lab metric rows (supports Indian comma numbers 1,32,000 and ignores addresses/pincodes/headers)
  const metrics: ExtractedMetric[] = [];
  const seenMetricNames = new Set<string>();
  const unitRegexStr =
    "(?:g\\/dl|g%|mg\\/dl|miu\\/l|uiu\\/ml|ng\\/dl|pg\\/ml|mmol\\/l|iu\\/l|u\\/l|%|(?:[x*]\\s*)?10\\^?[36]\\/[uµ]l|cells\\/cu\\.?mm|cells\\/cumm|\\/cu\\.?mm|\\/cumm|mill(?:ion)?\\/(?:cu\\.?mm|mm3)|lakhs\\/cumm|fl|pg|mm\\/hr|sec|grams\\/dl)";
  const numRegexStr = "(?:-?\\d{1,3}(?:,\\d{2,3})+(?:\\.\\d+)?|-?\\d+(?:\\.\\d+)?)";
  const rangeRegexStr =
    "(?:\\d[\\d,]*(?:\\.\\d+)?\\s*(?:-|to|–)\\s*\\d[\\d,]*(?:\\.\\d+)?|[<>]\\s*\\d[\\d,]*(?:\\.\\d+)?)";

  for (const line of lines) {
    if (
      /^(?:test\s*name|investigation|parameter|patient|report\s*date|sample|ref|biological|method|page\s+\d|end\s+of)/i.test(
        line,
      ) ||
      /\b(new\s+delhi|delhi|mumbai|bengaluru|bangalore|hyderabad|chennai|kolkata|pune|ahmedabad|jaipur|lucknow|india|road|street|lane|nagar|colony|sector|phase|block|floor|plot|pincode|pin\s*code|bar\s*code|barcode|reg\s*date|collection|collected\s*on|printed\s*on|registered|verified|bill\s*no|invoice|sample\s*id|phone|mob)\b/i.test(
        line,
      )
    ) {
      continue;
    }

    const metricMatch = line.match(
      new RegExp(
        `^([A-Za-z][A-Za-z0-9\\s\\/().-]{2,42}?)\\s+(${numRegexStr})\\s*(?:(${unitRegexStr}))?\\s*(HIGH|LOW|NORMAL|H|L)?\\s*(?:(?:Ref\\.?\\s*:?\\s*)?(${rangeRegexStr}))?`,
        "i",
      ),
    );
    if (metricMatch) {
      const name = metricMatch[1].replace(/[:\-]+$/, "").trim();
      const val = metricMatch[2].trim();
      const unit = (metricMatch[3] || "").trim();
      const flagRaw = metricMatch[4] || "";
      const rangeRaw = (metricMatch[5] || "").trim();
      const lowerName = name.toLowerCase();

      if (
        name.length < 3 ||
        /\b(date|age|phone|bill|invoice|total|page|pin|code|room|ward|delhi|india|street|road|city|state)\b/i.test(
          lowerName,
        ) ||
        seenMetricNames.has(lowerName)
      ) {
        continue;
      }

      const isKnownTest = KNOWN_TEST_EXPLANATIONS.some(([re]) => re.test(name)) ||
        /\b(pcv|hematocrit|packed\s*cell|mcv|mch|mchc|rdw|neutrophil|lymphocyte|monocyte|eosinophil|basophil)\b/i.test(
          lowerName,
        );
      // Guard against non-test numbers (e.g. 6-digit PIN codes like 110001, barcodes, phone numbers)
      if (!unit && !rangeRaw && !isKnownTest) {
        continue;
      }
      if (!unit && !rangeRaw && /^[1-8]\d{5}$/.test(val.replace(/,/g, ""))) {
        continue;
      }

      const status = compareMetricAgainstRange(val, rangeRaw, flagRaw);

      seenMetricNames.add(lowerName);
      metrics.push({
        name,
        value: val,
        unit,
        normal_range: rangeRaw,
        status,
        simple_meaning: lookupSimpleTestMeaning(name, status),
      });
    }
  }

  // Extract medicines if Rx / strip
  const medicines: ExtractedMedicine[] = [];
  const seenMeds = new Set<string>();
  for (const line of lines) {
    const rxLineMatch = line.match(
      /(?:^|\b)(?:tab|cap|syp|syrup|inj|drop|gel|cream)\.?\s+([A-Za-z0-9\s-]{2,32}?)(?:\s+(\d+\s*(?:mg|mcg|ml|gm)))?(?:\s+(1-0-1|1-1-1|0-0-1|1-0-0|OD|BD|TDS|QID|SOS|HS))?(?:\s+(after\s+food|before\s+food))?(?:\s+(\d+\s*days?))?/i,
    );
    const knownMedHit = KNOWN_MEDICINE_PURPOSES.find(([re]) => re.test(line));
    if (rxLineMatch || knownMedHit) {
      let medName = rxLineMatch ? rxLineMatch[1].trim() : "";
      if (!medName && knownMedHit) {
        const hit = line.match(knownMedHit[0]);
        if (hit) medName = hit[0].trim();
      }
      if (medName.length >= 3 && !seenMeds.has(medName.toLowerCase())) {
        seenMeds.add(medName.toLowerCase());
        const doseMatch = line.match(/\b(\d+(?:\.\d+)?\s*(?:mg|mcg|ml|gm))\b/i);
        const timingMatch = line.match(
          /\b(1-0-1|1-1-1|0-0-1|1-0-0|OD|BD|TDS|after\s+food|before\s+food)\b/i,
        );
        const durMatch = line.match(/\b(\d+\s*days?)\b/i);
        const purp = knownMedHit
          ? knownMedHit[1]
          : "Prescribed medicine; check exact use with a doctor.";
        medicines.push({
          name: medName,
          dosage: doseMatch ? doseMatch[1] : "",
          timing: timingMatch ? timingMatch[1] : "",
          duration: durMatch ? durMatch[1] : "",
          simple_purpose: purp,
        });
      }
    }
  }

  // Extract bill items / total if bill receipt
  const billItems: BillItem[] = [];
  const isBillLikely =
    /\b(invoice|bill\s*no|receipt|grand\s*total|net\s*amount|amount\s*paid|gst)\b/i.test(
      fullLower,
    );
  if (isBillLikely) {
    for (const line of lines) {
      if (/\b(?:grand\s*total|net\s*payable|total\s*amount|amount\s*paid|^total)\b/i.test(line)) {
        const tm = line.match(/(?:rs\.?|₹|inr)?\s*(\d[\d,]*(?:\.\d{1,2})?)\s*$/i);
        if (tm && !meta.total_amount) {
          meta.total_amount = `₹${tm[1]}`;
        }
        continue;
      }
      const itemMatch = line.match(
        /^([A-Za-z][A-Za-z0-9\s\/().,-]{2,45}?)\s+(?:rs\.?|₹|inr)?\s*(\d[\d,]*(?:\.\d{1,2})?)\s*$/i,
      );
      if (
        itemMatch &&
        !/\b(phone|mob|date|bill|invoice|pin|gst|no\.?)\b/i.test(itemMatch[1])
      ) {
        billItems.push({
          description: itemMatch[1].trim(),
          quantity: "",
          amount: `₹${itemMatch[2]}`,
          category: "Other",
        });
      }
    }
  }

  // Infer simple conditions & diagnosis
  const healthConditions: string[] = [];
  if (/\b(diabet|fasting.*1[3-9]\d|hba1c)\b/i.test(fullLower)) {
    healthConditions.push("Diabetes (High Blood Sugar)");
  }
  if (/\b(thyroid|tsh|hypothyroid|hyperthyroid)\b/i.test(fullLower)) {
    healthConditions.push("Thyroid Check");
  }
  if (/\b(anemia|anaemia)\b/i.test(fullLower) ||
    metrics.some((m) => /hemoglobin|\bhb\b/i.test(m.name) && m.status === "LOW")) {
    healthConditions.push("Low Hemoglobin / Iron");
  }

  let diagnosis = "";
  for (const line of lines) {
    const diagM = line.match(/\b(?:diagnosis|impression|remarks)\s*[:\-]\s*(.{3,80})/i);
    if (diagM) {
      diagnosis = diagM[1].trim();
      break;
    }
  }

  const reportType = metrics.length > 0
    ? (/thyroid|tsh/i.test(fullLower)
        ? "Thyroid Test"
        : /cbc|hemoglobin|platelet/i.test(fullLower)
          ? "Blood Test"
          : "Lab Report")
    : medicines.length > 0
      ? "Prescription"
      : isBillLikely
        ? "Hospital / Pharmacy Bill"
        : "Medical Document";

  return {
    document_category: metrics.length > 0
      ? "lab_report"
      : medicines.length > 0
        ? "prescription"
        : isBillLikely
          ? "bill_receipt"
          : "medical_document",
    report_type: reportType,
    report_date: extractedDate,
    document_meta: meta,
    diagnosis,
    health_conditions: healthConditions,
    extracted_metrics: metrics,
    medicines,
    bill_items: billItems,
    home_care_tips: [
      "Drink plenty of clean water, eat simple healthy home meals, and rest well.",
    ],
    raw_text: ocrText,
  };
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
  if (
    s === "LOW" ||
    s === "L" ||
    s.includes("LOW") ||
    s.includes("BELOW")
  ) {
    return "LOW";
  }
  if (s === "NORMAL" || s === "N" || s.includes("WITHIN")) {
    return "Normal";
  }
  if (!s || s === "INFO" || s === "UNKNOWN") return "Normal";
  return String(rawFlag ?? "Normal").trim();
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
  } = params;

  const abnormal = metrics.filter(
    (m) => m.status === "HIGH" || m.status === "LOW",
  );
  const normalCount = metrics.length - abnormal.length;
  const sourceLabel = meta.lab_name
    ? `from **${meta.lab_name}**`
    : `("${fileName}")`;

  // 1. What Happened (Simple Summary) — 2-3 clean everyday sentences, NEVER a raw 15-row dump
  let point1 = "";
  if (metrics.length > 0) {
    if (abnormal.length > 0) {
      const topPhrases = abnormal
        .slice(0, 3)
        .map((m) => describeMetricPlainWord(m.name, m.status, m.value));
      const joined = topPhrases.length === 1
        ? topPhrases[0]
        : `${topPhrases.slice(0, -1).join(", ")}, and ${topPhrases[topPhrases.length - 1]}`;
      const restNote = normalCount > 0
        ? " Most of your other counts are normal."
        : "";
      point1 = `Your ${reportType.toLowerCase()} ${sourceLabel}${reportDate ? ` (${reportDate})` : ""} shows ${joined}.${restNote}`;
    } else {
      point1 = `Good news — all ${metrics.length} test values read from your ${reportType.toLowerCase()} ${sourceLabel} look normal.`;
    }
  } else if (medicines.length > 0) {
    point1 = `Your prescription ${sourceLabel}${reportDate ? ` (${reportDate})` : ""} lists ${medicines.length} medicine${medicines.length === 1 ? "" : "s"}${diagnosis ? ` for ${diagnosis}` : ""}.`;
  } else if (billItems.length > 0 || meta.total_amount) {
    point1 = `Your bill ${sourceLabel}${reportDate ? ` (${reportDate})` : ""}${meta.total_amount ? ` shows a total of **${meta.total_amount}**` : " was read cleanly"}.`;
  } else {
    point1 = `Your uploaded file "${fileName}" ${sourceLabel} was read and saved safely.`;
  }

  // 2. Items That Need Attention — ONLY abnormal (HIGH/LOW) items (max 5 bullets), skipping normal rows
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
      const doseInfo = [med.dosage, med.timing, med.duration]
        .filter(Boolean)
        .join(", ");
      const purposePart = med.simple_purpose ? ` — ${med.simple_purpose}` : "";
      attentionLines.push(
        `- ${medLink}${doseInfo ? ` (${doseInfo})` : ""}${purposePart}`,
      );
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

  // 3. Simple Next Step — short home care tips + [Nearest Clinics & Hospitals](clinic:search) ONCE only when abnormal
  const baseCare = homeCareTips.length > 0
    ? homeCareTips[0]
    : "Drink plenty of clean water, eat fresh home-cooked food, and get good rest.";
  const needsDoctorAttention = abnormal.length > 0 || Boolean(diagnosis);
  const cleanCare = baseCare.replace(/\[Nearest Clinics[^\]]*\]\([^)]+\)/gi, "").trim();
  const nextStepLine = needsDoctorAttention
    ? `${cleanCare} Show this report to a doctor at [Nearest Clinics & Hospitals](clinic:search).`
    : `${cleanCare} Keep eating healthy meals and ask a doctor anytime if you do not feel well.`;

  // If Gemini Vision already wrote a short, human 3-point summary with What Happened / Need Attention, respect it
  if (
    aiSummary &&
    /what happened/i.test(aiSummary) &&
    aiSummary.split("\n").length <= 12
  ) {
    return aiSummary;
  }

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
      console.error("[careflow-analyze-report] 401: Invalid or expired token", userError);
      return jsonResponse(
        { error: "Unauthorized: Invalid or expired token" },
        401,
      );
    }

    // 2. Parse payload & verify Storage file in careflow-reports
    const body = await req.json().catch(() => ({}));
    const fileName = (body.file_name || "report.pdf").toString().trim();
    const title = (body.title || fileName).toString().trim();
    const storagePath = (body.storage_path || body.file_path || "").toString().trim();
    const rawMime = (body.mime_type || "application/pdf").toString().trim();
    const explicitPatientId = body.patient_id ? String(body.patient_id).trim() : null;
    const patientId = explicitPatientId || user.id;
    const userNote = body.user_note ? String(body.user_note).trim() : "";
    const personScope = isThirdPersonReportNote(userNote)
      ? "third_person"
      : "first_person";
    const isThirdPerson = personScope === "third_person";
    const retryReportId = body.retry_report_id ? String(body.retry_report_id).trim() : "";
    const retryExtractionId = body.retry_extraction_id ? String(body.retry_extraction_id).trim() : "";
    const retryLogId = body.retry_log_id ? String(body.retry_log_id).trim() : "";
    let fileBase64 = cleanBase64Input((body.file_base64 || "").toString());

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

    if (!storagePath.startsWith(`${patientId}/`)) {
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
        console.error(
          "[careflow-analyze-report] Storage verification failed:",
          dlError,
        );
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
        storageErr,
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

    // Prepare signed URL upfront for signed-URL retries, OCR fallback, and chat bubble image preview
    let signedUrl = body.signed_url ? String(body.signed_url).trim() : "";
    try {
      const { data: signedData } = await supabaseClient.storage
        .from("careflow-reports")
        .createSignedUrl(storagePath, 3600);
      if (signedData?.signedUrl) {
        signedUrl = signedData.signedUrl;
      }
    } catch (_) {}
    if (!signedUrl) {
      signedUrl = body.file_url ? String(body.file_url).trim() : storagePath;
    }

    // 3. Multi-Layer Vision + Guaranteed OCR Fallback
    const systemPrompt = `You are CareFlow AI Vision Medical Document Reader. Read EVERY visible word, number, table row, medicine, and bill item from the uploaded medical image or PDF, and explain it in warm, plain 5th-grade English.

5TH-GRADE PLAIN LANGUAGE RULES (MANDATORY):
- NEVER use hard medical jargon without plain words (say "high blood sugar" instead of "hyperglycemia", "throat infection" instead of "acute pharyngitis", "swelling" instead of "edema", "high blood pressure" instead of "hypertension", "low iron / low red blood cells" instead of "anemia", "fat in blood" instead of "lipids/triglycerides").
- Extract ALL rows completely—never skip normal tests or lower rows on a blood report, never skip medicines on a prescription or strip, and never skip line items on a hospital/pharmacy bill.
- Flag every test result clearly as "HIGH", "LOW", or "Normal" by comparing value vs printed reference_range.

HANDLE ALL 3 DOCUMENT TYPES COMPLETELY:
1. LAB / BLOOD REPORTS (CBC, Thyroid, Sugar, Lipid, Liver, Kidney, etc.):
   - Extract lab_name, lab_address, lab_phone, report_date (YYYY-MM-DD), lab_number, patient_name, patient_age_gender, referred_by (Clinic/Doctor), pathologist_name, AND every single test row in extracted_metrics (name, value, unit, normal_range, status: "HIGH" | "LOW" | "Normal", and simple_meaning in 1 everyday sentence).
2. DOCTOR PRESCRIPTIONS & MEDICINE STRIPS / SLIPS:
   - Extract clinic/doctor name in lab_name and referred_by, report_date, diagnosis (in plain words + printed name), AND every medicine in medicines (name, dosage, timing, duration, simple_purpose).
3. HOSPITAL / PHARMACY BILLS & RECEIPTS:
   - Extract hospital/pharmacy name in lab_name, bill_no, report_date, every itemized charge in bill_items (description, quantity, amount, category), and total_amount.

OUTPUT STRICTLY VALID JSON MATCHING THIS SCHEMA:
{
  "document_category": "lab_report | prescription | bill_receipt | medical_document",
  "report_type": "Blood Test | Lab Report | Prescription | Medicine Strip | Hospital Bill | Pharmacy Receipt | X-Ray | Discharge Summary | Medical Report",
  "report_date": "YYYY-MM-DD or empty string",
  "document_meta": {
    "lab_name": "Lab / Hospital / Clinic / Pharmacy Name",
    "lab_address": "Printed address if visible",
    "lab_phone": "Printed phone number if visible",
    "lab_number": "Lab No / Sample ID if printed",
    "patient_name": "Patient name if printed",
    "patient_age_gender": "e.g. 34 Years / Male",
    "referred_by": "Doctor or Clinic name if printed",
    "pathologist_name": "Doctor / Pathologist signing report",
    "bill_no": "Bill or Receipt No if bill",
    "total_amount": "Total paid amount with currency if bill"
  },
  "diagnosis": "Diagnosis or main health concern in plain 5th-grade words (empty if none)",
  "health_conditions": ["Simple condition names if evident (e.g. Diabetes, Thyroid, High Blood Pressure, Anemia)"],
  "extracted_metrics": [
    {
      "name": "Exact test name (e.g. Hemoglobin, Fasting Blood Sugar, TSH)",
      "value": "Measured number or text",
      "unit": "Unit (e.g. g/dL, mg/dL, mIU/L)",
      "normal_range": "Printed reference range (e.g. 13.0 - 17.0)",
      "status": "HIGH | LOW | Normal",
      "simple_meaning": "One plain 5th-grade sentence explaining what this means for the body."
    }
  ],
  "medicines": [
    {
      "name": "Exact medicine name",
      "dosage": "Strength e.g. 500 mg",
      "timing": "e.g. Morning & Night After Food",
      "duration": "e.g. 5 Days",
      "simple_purpose": "One plain sentence saying what this medicine helps with."
    }
  ],
  "bill_items": [
    {
      "description": "Charge or item name",
      "quantity": "Qty if printed",
      "amount": "Amount with currency",
      "category": "Consultation | Lab | Medicine | Room | Other"
    }
  ],
  "flagged_findings": [
    "Short plain highlight of each HIGH or LOW value or important warning"
  ],
  "home_care_tips": [
    "Simple everyday tip (e.g. Drink clean water, eat green vegetables and fruits, rest well)"
  ],
  "raw_text": "Clean transcription of the full readable text from the image or PDF.",
  "plain_summary": "1. **What Happened (Simple Summary):** 2-3 everyday sentences explaining what the report means without dumping a giant table.\\n\\n2. **Items That Need Attention:** Only list HIGH or LOW items (max 4-5 concise bullets; omit normal tests here since they live inside extracted_metrics).\\n\\n3. **Simple Next Step:** Practical water/food/rest tip + [Nearest Clinics & Hospitals](clinic:search) ONCE only if abnormal values exist."
}`;

    const userPrompt = userNote
      ? `Read EVERY visible line carefully from "${fileName}" and answer the user's question: "${userNote}". Populate all fields of the JSON schema thoroughly.`
      : `Read EVERY visible line carefully from "${fileName}" (whether lab report, prescription, medicine strip, or bill) and populate all fields of the JSON schema thoroughly.`;

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY")?.trim();
    const visionErrors: string[] = [];
    let visionParsed: Record<string, unknown> | null = null;
    let visionModelUsed = "";

    // Layer 1: Fast Gemini multimodal vision across 4 models (`800ms`, `1500ms` backoff, 21s budget)
    if (!geminiApiKey) {
      visionErrors.push("GEMINI_API_KEY secret is not configured in Supabase.");
      console.error("[careflow-analyze-report]", visionErrors[0]);
    } else {
      const pass1 = await callGeminiVisionPass({
        apiKey: geminiApiKey,
        systemPrompt,
        userPrompt,
        mimeType,
        base64Data: fileBase64,
        useJsonMode: true,
      });
      visionParsed = pass1.parsed;
      visionErrors.push(...pass1.errors);
      if (visionParsed) {
        visionModelUsed = `gemini_${pass1.modelUsed || "vision"}`;
      }

      // Only retry Gemini via signed URL if failure wasn't just 503/429 overload
      if (!visionParsed && pass1.hadPermanentError && signedUrl.startsWith("http")) {
        try {
          const dlRes = await fetch(signedUrl);
          if (dlRes.ok) {
            const dlBytes = new Uint8Array(await dlRes.arrayBuffer());
            if (dlBytes.byteLength > 0) {
              const retryBase64 = bytesToBase64(dlBytes);
              const ct = dlRes.headers.get("content-type") || mimeType;
              const retryMime = normalizeMimeType(ct, fileName, dlBytes);
              const pass2 = await callGeminiVisionPass({
                apiKey: geminiApiKey,
                systemPrompt,
                userPrompt,
                mimeType: retryMime,
                base64Data: retryBase64,
                useJsonMode: false,
              });
              visionParsed = pass2.parsed;
              visionErrors.push(...pass2.errors);
              if (visionParsed) {
                visionModelUsed = `gemini_signed_${pass2.modelUsed || "vision"}`;
              } else if (pass2.rawText) {
                visionParsed = {
                  plain_summary: pass2.rawText,
                  raw_text: pass2.rawText,
                };
                visionModelUsed = "gemini_prose";
              }
            }
          }
        } catch (fetchErr) {
          visionErrors.push(
            `Signed URL retry error: ${fetchErr instanceof Error ? fetchErr.message : String(fetchErr)}`,
          );
        }
      }
    }

    // Layer 2: Automatic OCR.space Fallback + Deterministic Structured Medical Parser
    const todayStr = new Date().toISOString().split("T")[0];
    if (!visionParsed) {
      console.log(
        "[careflow-analyze-report] Gemini vision unavailable; invoking OCR.space fallback...",
      );
      const ocr = await callOcrSpaceFallback({
        storageBuf,
        fileName,
        mimeType,
        signedUrl,
      });
      visionErrors.push(...ocr.errors);
      if (ocr.text && ocr.text.trim().length > 0) {
        visionParsed = parseOcrTextToMedicalReport(ocr.text, fileName, todayStr);
        visionModelUsed = "ocr_space_fallback";
      }
    }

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
    let healthConditions: string[] = [];
    let homeCareTips: string[] = [];
    let flaggedFindings: string[] = [];
    let extractedMetrics: ExtractedMetric[] = [];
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

      const rawMeta =
        visionParsed.document_meta &&
          typeof visionParsed.document_meta === "object"
          ? (visionParsed.document_meta as Record<string, unknown>)
          : visionParsed;
      docMeta.lab_name = String(rawMeta.lab_name ?? visionParsed.lab_name ?? "").trim();
      docMeta.lab_address = String(rawMeta.lab_address ?? "").trim();
      docMeta.lab_phone = String(rawMeta.lab_phone ?? "").trim();
      docMeta.lab_number = String(rawMeta.lab_number ?? rawMeta.lab_no ?? "").trim();
      docMeta.patient_name = String(rawMeta.patient_name ?? "").trim();
      docMeta.patient_age_gender = String(
        rawMeta.patient_age_gender ?? rawMeta.age_gender ?? "",
      ).trim();
      docMeta.referred_by = String(rawMeta.referred_by ?? "").trim();
      docMeta.pathologist_name = String(rawMeta.pathologist_name ?? "").trim();
      docMeta.bill_no = String(rawMeta.bill_no ?? "").trim();
      docMeta.total_amount = String(rawMeta.total_amount ?? "").trim();

      if (Array.isArray(visionParsed.extracted_metrics)) {
        extractedMetrics = visionParsed.extracted_metrics
          .filter((m: unknown) => m && typeof m === "object")
          .map((m: unknown) => {
            const row = m as Record<string, unknown>;
            return {
              name: String(row.name ?? row.test_name ?? "Test").trim(),
              value: String(row.value ?? row.result ?? "-").trim(),
              unit: String(row.unit ?? "").trim(),
              normal_range: String(
                row.normal_range ?? row.reference_range ?? "",
              ).trim(),
              status: normalizeFlagStatus(row.status ?? row.flag),
              simple_meaning: String(row.simple_meaning ?? "").trim(),
            };
          })
          .filter((m) => m.name.length > 0);
      }

      if (Array.isArray(visionParsed.medicines)) {
        medicines = visionParsed.medicines
          .filter((m: unknown) => m && typeof m === "object")
          .map((m: unknown) => {
            const med = m as Record<string, unknown>;
            return {
              name: String(med.name || "").trim(),
              dosage: String(med.dosage || "").trim(),
              timing: String(med.timing || "").trim(),
              duration: String(med.duration || "").trim(),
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
              description: String(
                item.description ?? item.name ?? item.item ?? "Charge",
              ).trim(),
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
      const mergedFlags = new Set<string>([
        ...abnormalMetricHighlights,
        ...flaggedFindings,
      ]);
      flaggedFindings = Array.from(mergedFlags);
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
        aiSummary: visionParsed?.plain_summary
          ? String(visionParsed.plain_summary).trim()
          : "",
      });
    } else {
      plainSummary =
        `1. **Document & Lab / Clinic Details:** "${fileName}" (${reportDate}) was saved safely in your CareFlow Storage.\n\n` +
        `2. **Complete Test / Item Breakdown (High, Low & Normal):** Both AI Vision and OCR could not extract text from this file right now.\n\n` +
        `3. **Simple Home Care & Next Steps:** Tap **Retry Reading Report** below, or show this saved image to a doctor at [Nearest Clinics & Hospitals](clinic:search).`;
    }

    // 4. STAGE 4: ATOMIC / LINKED PERSISTENCE INTO POSTGRESQL
    const structuredData = {
      document_category: documentCategory,
      report_date: reportDate,
      report_type: reportType,
      lab_name: docMeta.lab_name,
      document_meta: docMeta,
      diagnosis,
      medicines,
      health_conditions: healthConditions,
      extracted_metrics: extractedMetrics,
      bill_items: billItems,
      total_amount: docMeta.total_amount,
      flagged_findings: flaggedFindings,
      home_care_tips: homeCareTips,
      raw_text: rawTextOut,
      plain_summary: plainSummary,
      summary: plainSummary,
      retryable,
      storage_path: storagePath,
      mime_type: mimeType,
      file_name: fileName,
      file_url: signedUrl,
      image_url: isImageMime ? signedUrl : null,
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
      file_url: signedUrl,
      storage_path: storagePath,
      file_name: fileName,
      mime_type: mimeType,
      file_size: fileSizeKb || null,
      diagnosis: diagnosis || null,
      medicines,
      structured_data: structuredData,
      extracted_data: structuredData,
    };
    if (body.clinic_id) reportWritePayload.clinic_id = body.clinic_id;
    if (body.doctor_id) reportWritePayload.doctor_id = body.doctor_id;
    if (body.appointment_id) reportWritePayload.appointment_id = body.appointment_id;
    if (body.consultation_id) reportWritePayload.consultation_id = body.consultation_id;

    let savedReport: Record<string, unknown> | null = null;
    let reportError: { message?: string } | null = null;
    if (retryReportId) {
      const upd = await supabaseClient
        .from("careflow_reports")
        .update(reportWritePayload)
        .eq("id", retryReportId)
        .eq("patient_id", patientId)
        .select()
        .maybeSingle();
      savedReport = upd.data as Record<string, unknown> | null;
      reportError = upd.error;
    }
    if (!savedReport && !reportError) {
      const ins = await supabaseClient
        .from("careflow_reports")
        .insert(reportWritePayload)
        .select()
        .maybeSingle();
      savedReport = ins.data as Record<string, unknown> | null;
      reportError = ins.error;
    }

    if (reportError || !savedReport) {
      console.error(
        "[careflow-analyze-report] Error saving into careflow_reports:",
        reportError,
      );
      return jsonResponse(
        {
          success: false,
          error:
            reportError?.message ||
            "Database persistence failed while saving report metadata.",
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
      flagged_findings: flaggedFindings,
      diagnosis: diagnosis || null,
      medicines,
      raw_text: rawTextOut || null,
      structured_data: structuredData,
      extracted_data: structuredData,
    };

    let savedExtraction: Record<string, unknown> | null = null;
    let extractionError: { message?: string } | null = null;
    if (retryExtractionId) {
      const updExt = await supabaseClient
        .from("careflow_report_extractions")
        .update(extractionWritePayload)
        .eq("id", retryExtractionId)
        .eq("patient_id", patientId)
        .select()
        .maybeSingle();
      savedExtraction = updExt.data as Record<string, unknown> | null;
      extractionError = updExt.error;
    }
    if (!savedExtraction && !extractionError) {
      const insExt = await supabaseClient
        .from("careflow_report_extractions")
        .insert(extractionWritePayload)
        .select()
        .maybeSingle();
      savedExtraction = insExt.data as Record<string, unknown> | null;
      extractionError = insExt.error;
    }

    if (extractionError || !savedExtraction) {
      console.error(
        "[careflow-analyze-report] Error saving into careflow_report_extractions:",
        extractionError,
      );
      return jsonResponse(
        {
          success: false,
          error:
            extractionError?.message ||
            "Database persistence failed while saving extracted report metrics.",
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

    await supabaseClient
      .from("careflow_reports")
      .update({ extraction_id: savedExtraction.id })
      .eq("id", savedReport.id);

    // Compare biomarkers against prior saved reports to flag Early Risk Alerts
    let earlyRiskAlert: EarlyRiskAlertPayload | null = null;
    if (!isThirdPerson && extractedMetrics.length > 0) {
      try {
        const { data: priorRows } = await supabaseClient
          .from("careflow_report_extractions")
          .select("id, report_date, created_at, extracted_metrics")
          .eq("patient_id", patientId)
          .neq("id", savedExtraction.id)
          .order("report_date", { ascending: false })
          .limit(8);

        const candidate = buildEarlyRiskAlertFromHistory({
          currentMetrics: extractedMetrics,
          currentDate: reportDate,
          priorExtractions: Array.isArray(priorRows)
            ? (priorRows as Array<Record<string, unknown>>)
            : [],
        });

        if (candidate) {
          const { data: savedAlert } = await supabaseClient
            .from("early_risk_alerts")
            .insert({
              patient_id: patientId,
              dependent_id: body.dependent_id ?? null,
              report_id: savedReport.id,
              risk_category: candidate.risk_category,
              risk_level: candidate.risk_level,
              marker_comparison: candidate.marker_comparison,
              plain_summary: candidate.plain_summary,
              numbered_actions: candidate.numbered_actions,
              recommended_specialty: candidate.recommended_specialty,
            })
            .select("id")
            .maybeSingle();

          earlyRiskAlert = {
            ...candidate,
            ...(savedAlert?.id ? { id: String(savedAlert.id) } : {}),
          };

          plainSummary =
            `${plainSummary}\n\n` +
            `4. **Early Risk Alert (${candidate.risk_level.toUpperCase()} • ${candidate.risk_category}):**\n` +
            candidate.numbered_actions.join("\n");
        }
      } catch (riskErr) {
        console.error("[careflow-analyze-report] Early risk check skipped:", riskErr);
      }
    }

    // Sync detected conditions & HIGH/LOW findings into permanent health memory ONLY for first-person reports
    const memoryEntries = new Map<
      string,
      { category: string; key: string; label: string; severity: string; notes: string }
    >();
    if (!isThirdPerson) {
      for (const cond of healthConditions) {
        const k = cond
          .toLowerCase()
          .replace(/[^a-z0-9]+/g, "_")
          .replace(/^_+|_+$/g, "");
        if (k) {
          memoryEntries.set(k, {
            category: "condition",
            key: k,
            label: cond,
            severity: "",
            notes: `From ${reportType}${docMeta.lab_name ? ` at ${docMeta.lab_name}` : ""} (${reportDate})`,
          });
        }
      }
      if (diagnosis && diagnosis.length >= 3) {
        const k = diagnosis
          .toLowerCase()
          .replace(/[^a-z0-9]+/g, "_")
          .replace(/^_+|_+$/g, "");
        if (k) {
          memoryEntries.set(k, {
            category: "condition",
            key: k,
            label: diagnosis,
            severity: "moderate",
            notes: `From ${reportType} (${reportDate})`,
          });
        }
      }
      for (const m of extractedMetrics) {
        if (m.status === "HIGH" || m.status === "LOW") {
          const k = `report_${m.name
            .toLowerCase()
            .replace(/[^a-z0-9]+/g, "_")
            .replace(/^_+|_+$/g, "")}`;
          if (k && k.length > 7) {
            memoryEntries.set(k, {
              category: "report_finding",
              key: k,
              label: `${m.status} ${m.name}: ${m.value}${m.unit ? ` ${m.unit}` : ""}`,
              severity: "moderate",
              notes: `${m.normal_range ? `Normal: ${m.normal_range}. ` : ""}${m.simple_meaning || `Recorded on ${reportDate}`}`,
            });
          }
        }
      }
    }

    for (const mem of memoryEntries.values()) {
      try {
        await supabaseClient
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
        await supabaseClient
          .from("careflow_ai_memory")
          .upsert(
            {
              patient_id: patientId,
              category: "condition",
              fact_key: mem.key,
              fact_value: mem.label,
              updated_at: new Date().toISOString(),
            },
            { onConflict: "patient_id,fact_key" },
          );
      } catch (memErr) {
        console.error("[careflow-analyze-report] Health memory sync note:", memErr);
      }
    }

    // Record summary & image metadata into Layer 2 timeline (careflow_ai_daily_logs)
    let logId: string | null = retryLogId || null;
    try {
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
        lab_name: docMeta.lab_name,
        document_meta: docMeta,
        diagnosis,
        medicines,
        extracted_metrics: extractedMetrics,
        bill_items: billItems,
        total_amount: docMeta.total_amount,
        report_id: savedReport.id,
        extraction_id: savedExtraction.id,
        storage_path: storagePath,
        file_name: fileName,
        mime_type: mimeType,
        file_url: signedUrl,
        image_url: isImageMime ? signedUrl : null,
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
        if (!updLogErr && updatedLog?.id) {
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
          console.error(
            "[careflow-analyze-report] Failed to insert timeline log:",
            logErr,
          );
        } else {
          logId = savedLog?.id ? String(savedLog.id) : null;
        }
      }
    } catch (logEx) {
      console.error("[careflow-analyze-report] Timeline log exception:", logEx);
    }

    try {
      await supabaseClient.from("careflow_audit_logs").insert({
        actor_id: user.id,
        action: retryReportId ? "report_reanalyzed" : "report_uploaded",
        resource_type: "careflow_reports",
        resource_id: String(savedReport.id),
        metadata: {
          extraction_id: savedExtraction.id,
          storage_path: storagePath,
          file_name: fileName,
          report_type: reportType,
          lab_name: docMeta.lab_name,
          report_date: reportDate,
          diagnosis,
          metrics_count: extractedMetrics.length,
          medicines_count: medicines.length,
          bill_items_count: billItems.length,
          vision_pass: visionModelUsed,
          retryable,
        },
      });
    } catch (auditErr) {
      console.error("[careflow-analyze-report] Audit log error:", auditErr);
    }

    return jsonResponse({
      success: true,
      retryable,
      person_scope: personScope,
      storage_path: storagePath,
      file_name: fileName,
      mime_type: mimeType,
      file_url: signedUrl,
      image_url: isImageMime ? signedUrl : null,
      report: { ...savedReport, extraction_id: savedExtraction.id, file_url: signedUrl },
      extraction: {
        ...savedExtraction,
        lab_name: docMeta.lab_name,
        document_meta: docMeta,
        diagnosis,
        medicines,
        bill_items: billItems,
        total_amount: docMeta.total_amount,
        raw_text: rawTextOut,
        structured_data: structuredData,
        extracted_data: structuredData,
        file_url: signedUrl,
        image_url: isImageMime ? signedUrl : null,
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
        errors: visionErrors.slice(-6),
      },
      persistence: {
        storage_saved: true,
        db_saved: true,
        report_id: savedReport.id,
        extraction_id: savedExtraction.id,
        log_id: logId,
        retryable,
      },
    });
  } catch (error) {
    console.error("Unhandled error in careflow-analyze-report:", error);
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
