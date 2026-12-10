import { createClient } from "supabase";

const VISION_MODELS = [
  "gemini-2.5-flash",
  "gemini-2.0-flash",
  "gemini-2.5-flash-lite",
  "gemini-2.0-flash-lite",
];

const RETRY_BACKOFF_MS = [1200, 2500, 4000];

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
  return status === 429 || status === 500 || status === 502 || status === 503 || status === 504;
}

/**
 * Resilient multi-model Gemini Vision caller with exponential backoff on 503/429
 * spikes across `gemini-2.5-flash`, `gemini-2.0-flash`, `gemini-2.5-flash-lite`,
 * and `gemini-2.0-flash-lite`.
 */
async function callGeminiVisionPass(params: {
  apiKey: string;
  systemPrompt: string;
  userPrompt: string;
  mimeType: string;
  base64Data: string;
  useJsonMode: boolean;
  maxBackoffRounds?: number;
}): Promise<{
  parsed: Record<string, unknown> | null;
  rawText: string;
  errors: string[];
  hadTransientError: boolean;
  modelUsed: string;
}> {
  const {
    apiKey,
    systemPrompt,
    userPrompt,
    mimeType,
    base64Data,
    useJsonMode,
    maxBackoffRounds = RETRY_BACKOFF_MS.length,
  } = params;

  const errors: string[] = [];
  let hadTransientError = false;
  let activeModels = [...VISION_MODELS];
  const totalRounds = Math.max(1, maxBackoffRounds + 1);

  for (let round = 0; round < totalRounds && activeModels.length > 0; round++) {
    if (round > 0) {
      const delayMs = RETRY_BACKOFF_MS[round - 1] ?? 4000;
      console.log(
        `[careflow-analyze-report] Backoff round ${round}: waiting ${delayMs}ms before retrying [${activeModels.join(", ")}]`,
      );
      await sleep(delayMs);
    }

    const nextRoundModels: string[] = [];
    for (const model of activeModels) {
      const baseGenConfig: Record<string, unknown> = {
        temperature: 0.1,
        maxOutputTokens: 8192,
        ...(useJsonMode ? { responseMimeType: "application/json" } : {}),
      };

      const attemptConfigs: Array<Record<string, unknown>> =
        model.startsWith("gemini-2.5")
          ? [
              { ...baseGenConfig, thinkingConfig: { thinkingBudget: 0 } },
              baseGenConfig,
            ]
          : [baseGenConfig];

      for (const genConfig of attemptConfigs) {
        try {
          const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;
          const res = await fetch(url, {
            method: "POST",
            headers: { "Content-Type": "application/json" },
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
          });

          if (res.status !== 200) {
            const errText = await res.text().catch(() => "");
            const conciseErr = `${model} HTTP ${res.status}: ${errText.slice(0, 200)}`;
            console.error(`[careflow-analyze-report] ${conciseErr}`);
            errors.push(conciseErr);

            if (
              res.status === 400 &&
              errText.toLowerCase().includes("thinkingconfig") &&
              "thinkingConfig" in genConfig
            ) {
              continue;
            }
            if (isTransientStatus(res.status)) {
              hadTransientError = true;
              nextRoundModels.push(model);
            }
            break;
          }

          const data = (await res.json()) as Record<string, unknown>;
          const candidateText = extractGeminiText(data);
          if (!candidateText) {
            const msg = `${model} returned empty candidate text`;
            console.error(`[careflow-analyze-report] ${msg}`);
            errors.push(msg);
            nextRoundModels.push(model);
            break;
          }

          const parsed = parseGeminiJsonSafe(candidateText);
          if (parsed) {
            return {
              parsed,
              rawText: candidateText,
              errors,
              hadTransientError,
              modelUsed: model,
            };
          }

          const parseMsg = `${model} non-JSON response (${candidateText.slice(0, 140)})`;
          console.error(`[careflow-analyze-report] ${parseMsg}`);
          errors.push(parseMsg);
          if (!useJsonMode) {
            return {
              parsed: null,
              rawText: candidateText,
              errors,
              hadTransientError,
              modelUsed: model,
            };
          }
          nextRoundModels.push(model);
          break;
        } catch (err) {
          const msg = `${model} fetch exception: ${err instanceof Error ? err.message : String(err)}`;
          console.error(`[careflow-analyze-report] ${msg}`);
          errors.push(msg);
          hadTransientError = true;
          nextRoundModels.push(model);
          break;
        }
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
    modelUsed: "",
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

  const detailParts: string[] = [];
  if (meta.lab_name) detailParts.push(`**Center / Lab:** ${meta.lab_name}`);
  if (reportType) detailParts.push(`**Type:** ${reportType}`);
  if (reportDate) detailParts.push(`**Date:** ${reportDate}`);
  if (meta.lab_number) detailParts.push(`**Lab No:** ${meta.lab_number}`);
  if (meta.bill_no) detailParts.push(`**Bill No:** ${meta.bill_no}`);
  if (meta.patient_name) detailParts.push(`**Patient:** ${meta.patient_name}`);
  if (meta.patient_age_gender) detailParts.push(`(${meta.patient_age_gender})`);
  if (meta.referred_by) detailParts.push(`**Doctor / Referred By:** ${meta.referred_by}`);
  if (meta.pathologist_name) detailParts.push(`**Pathologist:** ${meta.pathologist_name}`);
  if (meta.lab_phone) detailParts.push(`**Phone:** ${meta.lab_phone}`);
  if (meta.lab_address) detailParts.push(`**Address:** ${meta.lab_address}`);
  if (detailParts.length === 0) {
    detailParts.push(`File "${fileName}" read cleanly.`);
  }

  const itemLines: string[] = [];
  if (diagnosis) {
    itemLines.push(`- **Problem / Diagnosis Noted:** ${diagnosis}`);
  }
  if (metrics.length > 0) {
    const abnormal = metrics.filter(
      (m) => m.status === "HIGH" || m.status === "LOW",
    );
    const normal = metrics.filter(
      (m) => m.status !== "HIGH" && m.status !== "LOW",
    );
    for (const m of [...abnormal, ...normal]) {
      const rangePart = m.normal_range ? ` (Normal range: ${m.normal_range})` : "";
      const valPart = `${m.value}${m.unit ? ` ${m.unit}` : ""}`.trim();
      const meanPart = m.simple_meaning ? ` — ${m.simple_meaning}` : "";
      itemLines.push(
        `- **${m.name}:** ${valPart} — **${m.status}**${rangePart}${meanPart}`,
      );
    }
  }
  if (medicines.length > 0) {
    for (const med of medicines) {
      const medLink = `[${med.name}](medicine:${encodeURIComponent(med.name)})`;
      const doseInfo = [med.dosage, med.timing, med.duration]
        .filter(Boolean)
        .join(", ");
      const purposePart = med.simple_purpose ? ` — ${med.simple_purpose}` : "";
      itemLines.push(
        `- ${medLink}${doseInfo ? ` (${doseInfo})` : ""}${purposePart}`,
      );
    }
  }
  if (billItems.length > 0 || meta.total_amount) {
    for (const b of billItems) {
      const qtyPart = b.quantity ? ` x${b.quantity}` : "";
      const amtPart = b.amount ? `: ${b.amount}` : "";
      itemLines.push(`- **${b.description}**${qtyPart}${amtPart}`);
    }
    if (meta.total_amount) {
      itemLines.push(`- **Total Amount Paid:** ${meta.total_amount}`);
    }
  }
  if (itemLines.length === 0 && rawText.trim().length > 0) {
    itemLines.push(`- ${rawText.trim().slice(0, 600)}`);
  }

  const tipsText = homeCareTips.length > 0
    ? homeCareTips.join(" ")
    : "Drink plenty of clean water, rest well, eat simple home-cooked food, and show this result to a doctor at [Nearest Clinics & Hospitals](clinic:search).";

  const hasClinicLink = tipsText.toLowerCase().includes("clinic:");
  const finalNextSteps = hasClinicLink
    ? tipsText
    : `${tipsText} Show this to a CareFlow doctor at [Nearest Clinics & Hospitals](clinic:search).`;

  if (
    aiSummary &&
    aiSummary.includes("Document & Lab") &&
    aiSummary.includes("Breakdown") &&
    (metrics.length === 0 || metrics.every((m) => aiSummary.toLowerCase().includes(m.name.toLowerCase())))
  ) {
    return aiSummary.includes("clinic:")
      ? aiSummary
      : `${aiSummary}\n\nShow this to a CareFlow doctor at [Nearest Clinics & Hospitals](clinic:search).`;
  }

  return [
    `1. **Document & Lab / Clinic Details:** ${detailParts.join(" • ")}`,
    `2. **Complete Test / Item Breakdown (High, Low & Normal):**\n${itemLines.length > 0 ? itemLines.join("\n") : "- Details extracted from your uploaded document are listed above."}`,
    `3. **Simple Home Care & Next Steps:** ${finalNextSteps}`,
  ].join("\n\n");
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

    // Prepare signed URL upfront so it can be used for vision retry + chat bubble image preview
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

    // 3. Multimodal Vision Extraction with resilient multi-model retries (`503`/`429` backoff)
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
  "plain_summary": "1. **Document & Lab / Clinic Details:** ...\\n\\n2. **Complete Test / Item Breakdown (High, Low & Normal):** ...\\n\\n3. **Simple Home Care & Next Steps:** ... [Nearest Clinics & Hospitals](clinic:search)"
}`;

    const userPrompt = userNote
      ? `Read EVERY visible line carefully from "${fileName}" and answer the user's question: "${userNote}". Populate all fields of the JSON schema thoroughly.`
      : `Read EVERY visible line carefully from "${fileName}" (whether lab report, prescription, medicine strip, or bill) and populate all fields of the JSON schema thoroughly.`;

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
    const visionErrors: string[] = [];
    let visionParsed: Record<string, unknown> | null = null;
    let visionModelUsed = "";

    if (!geminiApiKey) {
      visionErrors.push("GEMINI_API_KEY secret is not configured in Supabase.");
      console.error("[careflow-analyze-report]", visionErrors[0]);
    } else {
      // Pass 1: Direct inlineData with 4-model fallback & exponential backoff [1.2s, 2.5s, 4s]
      const pass1 = await callGeminiVisionPass({
        apiKey: geminiApiKey,
        systemPrompt,
        userPrompt,
        mimeType,
        base64Data: fileBase64,
        useJsonMode: true,
        maxBackoffRounds: 3,
      });
      visionParsed = pass1.parsed;
      visionErrors.push(...pass1.errors);
      if (visionParsed) {
        visionModelUsed = `pass1_${pass1.modelUsed || "inline"}`;
      }

      // Pass 2: Signed Storage URL fetch & retry (using non-JSON prose rescue if needed)
      if (!visionParsed) {
        console.error(
          `[careflow-analyze-report] Pass 1 failed (${pass1.errors.length} attempt errors). Retrying with signed Storage URL bytes...`,
        );

        let retryBase64 = fileBase64;
        let retryMime = mimeType;

        if (signedUrl.startsWith("http")) {
          try {
            const dlRes = await fetch(signedUrl);
            if (dlRes.ok) {
              const dlBytes = new Uint8Array(await dlRes.arrayBuffer());
              if (dlBytes.byteLength > 0) {
                retryBase64 = bytesToBase64(dlBytes);
                const ct = dlRes.headers.get("content-type") || mimeType;
                retryMime = normalizeMimeType(ct, fileName, dlBytes);
              }
            } else {
              visionErrors.push(`Signed URL fetch HTTP ${dlRes.status}`);
            }
          } catch (fetchErr) {
            visionErrors.push(
              `Signed URL fetch error: ${fetchErr instanceof Error ? fetchErr.message : String(fetchErr)}`,
            );
          }
        }

        const pass2 = await callGeminiVisionPass({
          apiKey: geminiApiKey,
          systemPrompt,
          userPrompt,
          mimeType: retryMime,
          base64Data: retryBase64,
          useJsonMode: false,
          maxBackoffRounds: 1,
        });
        visionParsed = pass2.parsed;
        visionErrors.push(...pass2.errors);
        if (visionParsed) {
          visionModelUsed = `pass2_${pass2.modelUsed || "signed_url"}`;
        } else if (pass2.rawText) {
          visionParsed = {
            plain_summary: pass2.rawText,
            raw_text: pass2.rawText,
          };
          visionModelUsed = `pass2_prose_${pass2.modelUsed || "signed_url"}`;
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

    const retryable = !visionParsed;
    let plainSummary = "";
    if (visionParsed) {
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
        aiSummary: visionParsed.plain_summary
          ? String(visionParsed.plain_summary).trim()
          : "",
      });
    } else {
      // Friendly 5th-grade message with ZERO raw JSON dumps when Gemini 503/429 spikes persist
      plainSummary =
        `1. **Document & Lab / Clinic Details:** "${fileName}" (${reportDate}) was saved safely in your CareFlow Storage.\n\n` +
        `2. **Complete Test / Item Breakdown (High, Low & Normal):** Our AI reader is experiencing very high demand right now, so it could not finish reading the document yet.\n\n` +
        `3. **Simple Home Care & Next Steps:** Tap **Retry Reading Report** below in a few seconds so CareFlow AI can read it automatically, or show the saved image to a doctor at [Nearest Clinics & Hospitals](clinic:search).`;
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

    // Sync detected conditions & HIGH/LOW findings into permanent health memory
    const memoryEntries = new Map<
      string,
      { category: string; key: string; label: string; severity: string; notes: string }
    >();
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
        meds_mentioned: medicines.map((m) => m.name),
        summary: plainSummary,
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
      vision_diagnostics: {
        vision_ok: Boolean(visionParsed),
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
