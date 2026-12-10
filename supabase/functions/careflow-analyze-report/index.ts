import { createClient } from "supabase";

const PRIMARY_GEMINI_MODEL = "gemini-flash-latest";
const FALLBACK_GEMINI_MODEL = "gemini-2.0-flash";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-region",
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

function bytesToBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const chunk = bytes.subarray(i, i + chunkSize);
    binary += String.fromCharCode(...chunk);
  }
  return btoa(binary);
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
      `[careflow-analyze-report] Gemini primary (${PRIMARY_GEMINI_MODEL}) returned HTTP ${primaryRes.status}:`,
      errBody,
    );
  } catch (err) {
    console.error(
      `[careflow-analyze-report] Gemini primary (${PRIMARY_GEMINI_MODEL}) request error:`,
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
      `[careflow-analyze-report] Gemini fallback (${FALLBACK_GEMINI_MODEL}) returned HTTP ${fallbackRes.status}:`,
      fallbackErrBody,
    );
    return fallbackRes;
  } catch (fallbackErr) {
    console.error(
      `[careflow-analyze-report] Gemini fallback (${FALLBACK_GEMINI_MODEL}) request error:`,
      fallbackErr,
    );
    return primaryRes;
  }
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

    // 2. Parse payload & require verified Storage path in careflow-reports
    const body = await req.json().catch(() => ({}));
    const fileName = (body.file_name || "report.pdf").toString().trim();
    const title = (body.title || fileName).toString().trim();
    const storagePath = (body.storage_path || "").toString().trim();
    const mimeType = (body.mime_type || "application/pdf").toString().trim();
    const explicitPatientId = body.patient_id ? String(body.patient_id).trim() : null;
    const patientId = explicitPatientId || user.id;
    let fileBase64 = (body.file_base64 || "").toString();

    if (!storagePath) {
      return jsonResponse(
        {
          success: false,
          error: "storage_path is required to verify persistence in careflow-reports.",
          persistence: { storage_saved: false, db_saved: false },
        },
        400,
      );
    }

    // Enforce folder ownership structure ${patientId}/... matching storage.objects RLS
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

    // Verify object actually exists in private bucket 'careflow-reports'
    let storageSaved = false;
    let fileSizeKb = body.file_size ? String(body.file_size) : "";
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

      const buf = new Uint8Array(await blob.arrayBuffer());
      if (buf.byteLength === 0) {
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
        fileSizeKb = `${(buf.byteLength / 1024).toFixed(1)} KB`;
      }
      if (!fileBase64) {
        fileBase64 = bytesToBase64(buf);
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

    // 3. Extract structured data with Gemini (bold section labels, numbered points, test values + normal ranges + diagnosis + medicines)
    const systemPrompt = `You are CareFlow AI Report Specialist, a clinical document and medical photo analyst.

MEDICAL SAFETY & FORMATTING RULES:
1. STRICTLY FACTUAL: Extract verified details printed in the lab report, prescription, or visible in the medical photo. Never invent lab numbers or prescribe treatments.
2. CLEAN FORMATTING: In "plain_summary", NEVER write paragraph walls. Write strictly 4 short, clear numbered points with **bold** section labels separated by newlines in plain everyday words:
1. **Main Finding:** ...
2. **Test Values & Normal Ranges:** ...
3. **Diagnosis / Medicines:** ... (Wrap any medicine names as clickable links like [Medicine Name](medicine:URL_ENCODED_NAME) when recommending review)
4. **Next Step with Doctor:** ...
3. CITATION: Extract the printed report_date if visible.
4. OUTPUT FORMAT: Return valid JSON strictly matching:
{
  "report_date": "YYYY-MM-DD or null",
  "report_type": "Blood Test | Lab Report | Prescription | Medical Photo | X-Ray | MRI | CT Scan | Discharge Summary | Diagnostic Report",
  "diagnosis": "Printed or visible diagnosis/impression, or empty string if none",
  "medicines": [
    {
      "name": "Medicine name (e.g. Dolo 650, Metformin)",
      "dosage": "Strength/dose if visible (e.g. 500 mg, 1 tablet)",
      "timing": "Timing/frequency if visible (e.g. 1-0-1 After Food)",
      "duration": "Duration if visible (e.g. 5 Days)"
    }
  ],
  "health_conditions": ["Chronic or confirmed condition names if present (e.g. Diabetes, Thyroid, Hypertension)"],
  "plain_summary": "1. **Main Finding:** ...\\n2. **Test Values & Normal Ranges:** ...\\n3. **Diagnosis / Medicines:** ...\\n4. **Next Step with Doctor:** ...",
  "extracted_metrics": [
    {
      "name": "Parameter Name (e.g. Hemoglobin, Fasting Glucose, TSH)",
      "value": "Measured value",
      "unit": "Unit (e.g. g/dL, mg/dL, mIU/L)",
      "normal_range": "Reference / normal range printed or standard clinical range (e.g. 70-100 mg/dL)",
      "status": "Normal | High | Low | Info"
    }
  ],
  "flagged_findings": [
    "Short highlight of abnormal values, key diagnoses, or urgent warnings"
  ]
}`;

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
    if (!geminiApiKey) {
      console.error(
        "[careflow-analyze-report] GEMINI_API_KEY is missing from environment secrets.",
      );
    }

    let reportDate: string | null = body.report_date
      ? String(body.report_date).trim()
      : null;
    let reportType = body.report_type
      ? String(body.report_type).trim()
      : "Medical Report";
    let diagnosis = "";
    let medicines: Array<{
      name: string;
      dosage: string;
      timing: string;
      duration: string;
    }> = [];
    let healthConditions: string[] = [];
    let plainSummary =
      `1. **Main Finding:** "${fileName}" was saved safely in your CareFlow records.\n2. **Test Values & Normal Ranges:** Automated extraction had limited clarity for this image or file.\n3. **Diagnosis / Medicines:** Open the original file to confirm printed values or medicine names.\n4. **Next Step with Doctor:** Share this report with your CareFlow doctor during your next visit.`;
    let extractedMetrics: Array<{
      name: string;
      value: string;
      unit: string;
      normal_range: string;
      status: string;
    }> = [];
    let flaggedFindings: string[] = [];

    if (geminiApiKey && fileBase64) {
      const geminiRes = await callGeminiWithFallback(geminiApiKey, {
        systemInstruction: {
          parts: [{ text: systemPrompt }],
        },
        contents: [
          {
            role: "user",
            parts: [
              {
                text: `Analyze this uploaded medical file or photo titled "${fileName}". Extract structured JSON with report_date, report_type, diagnosis, medicines (name, dosage, timing, duration), health_conditions, extracted_metrics (name, value, unit, normal_range, status), flagged_findings, and a clean 4-point **bold**-headed plain_summary.`,
              },
              {
                inlineData: {
                  mimeType: mimeType,
                  data: fileBase64,
                },
              },
            ],
          },
        ],
        generationConfig: {
          responseMimeType: "application/json",
          temperature: 0.1,
        },
      });

      if (geminiRes && geminiRes.status === 200) {
        const geminiData = await geminiRes.json();
        const rawText = geminiData?.candidates?.[0]?.content?.parts?.[0]?.text;
        if (rawText) {
          try {
            const parsed = JSON.parse(stripJsonFences(String(rawText)));
            if (
              parsed.report_date &&
              /^\d{4}-\d{2}-\d{2}$/.test(String(parsed.report_date))
            ) {
              reportDate = String(parsed.report_date);
            }
            if (parsed.report_type) {
              reportType = String(parsed.report_type);
            }
            if (parsed.diagnosis) {
              diagnosis = String(parsed.diagnosis).trim();
            }
            if (Array.isArray(parsed.medicines)) {
              medicines = parsed.medicines
                .filter((m: unknown) => m && typeof m === "object")
                .map((m: Record<string, unknown>) => ({
                  name: String(m.name || "").trim(),
                  dosage: String(m.dosage || "").trim(),
                  timing: String(m.timing || "").trim(),
                  duration: String(m.duration || "").trim(),
                }))
                .filter((m: { name: string }) => m.name.length > 0);
            }
            if (Array.isArray(parsed.health_conditions)) {
              healthConditions = parsed.health_conditions
                .map((c: unknown) => String(c || "").trim())
                .filter(Boolean);
            }
            if (parsed.plain_summary) {
              plainSummary = String(parsed.plain_summary).trim();
            }
            if (Array.isArray(parsed.extracted_metrics)) {
              extractedMetrics = parsed.extracted_metrics.map(
                (m: Record<string, unknown>) => ({
                  name: String(m.name || "Test"),
                  value: String(m.value || "-"),
                  unit: String(m.unit || ""),
                  normal_range: String(m.normal_range || m.reference_range || ""),
                  status: ["Normal", "High", "Low", "Info"].includes(
                    String(m.status),
                  )
                    ? String(m.status)
                    : "Info",
                }),
              );
            }
            if (Array.isArray(parsed.flagged_findings)) {
              flaggedFindings = parsed.flagged_findings.map((f: unknown) =>
                String(f),
              );
            }
          } catch (jsonErr) {
            console.error(
              "[careflow-analyze-report] Failed to parse Gemini JSON:",
              jsonErr,
            );
          }
        }
      }
    }

    const todayStr = new Date().toISOString().split("T")[0];
    if (!reportDate) {
      reportDate = todayStr;
    }

    // 4. STAGE 4: ATOMIC / LINKED PERSISTENCE INTO POSTGRESQL
    let signedUrl = storagePath;
    try {
      const { data: signedData } = await supabaseClient.storage
        .from("careflow-reports")
        .createSignedUrl(storagePath, 3600);
      if (signedData?.signedUrl) {
        signedUrl = signedData.signedUrl;
      }
    } catch (_) {}

    const structuredData = {
      report_date: reportDate,
      report_type: reportType,
      diagnosis,
      medicines,
      health_conditions: healthConditions,
      extracted_metrics: extractedMetrics,
      flagged_findings: flaggedFindings,
      plain_summary: plainSummary,
    };

    const reportInsertPayload: Record<string, unknown> = {
      patient_id: patientId,
      title,
      report_type: reportType,
      report_date: reportDate,
      description: plainSummary,
      file_url: signedUrl,
      storage_path: storagePath,
      file_name: fileName,
      mime_type: mimeType,
      file_size: fileSizeKb || null,
      diagnosis: diagnosis || null,
      medicines,
      structured_data: structuredData,
    };
    if (body.clinic_id) reportInsertPayload.clinic_id = body.clinic_id;
    if (body.doctor_id) reportInsertPayload.doctor_id = body.doctor_id;
    if (body.appointment_id) {
      reportInsertPayload.appointment_id = body.appointment_id;
    }
    if (body.consultation_id) {
      reportInsertPayload.consultation_id = body.consultation_id;
    }

    const { data: savedReport, error: reportError } = await supabaseClient
      .from("careflow_reports")
      .insert(reportInsertPayload)
      .select()
      .maybeSingle();

    if (reportError || !savedReport) {
      console.error(
        "[careflow-analyze-report] Error inserting into careflow_reports:",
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

    const { data: savedExtraction, error: extractionError } =
      await supabaseClient
        .from("careflow_report_extractions")
        .insert({
          patient_id: patientId,
          report_id: savedReport.id,
          file_name: fileName,
          storage_path: storagePath,
          mime_type: mimeType,
          report_date: reportDate,
          report_type: reportType,
          plain_summary: plainSummary,
          extracted_metrics: extractedMetrics,
          flagged_findings: flaggedFindings,
          diagnosis: diagnosis || null,
          medicines,
          structured_data: structuredData,
        })
        .select()
        .maybeSingle();

    if (extractionError || !savedExtraction) {
      console.error(
        "[careflow-analyze-report] Error inserting into careflow_report_extractions:",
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

    // Cross-link careflow_reports.extraction_id -> careflow_report_extractions.id
    await supabaseClient
      .from("careflow_reports")
      .update({ extraction_id: savedExtraction.id })
      .eq("id", savedReport.id);

    // Sync detected chronic/reported conditions to permanent patient health memory
    const conditionsToSave = new Set<string>(healthConditions);
    if (diagnosis && diagnosis.length >= 3) {
      conditionsToSave.add(diagnosis);
    }
    for (const cond of conditionsToSave) {
      const condKey = cond
        .toLowerCase()
        .replace(/[^a-z0-9]+/g, "_")
        .replace(/^_+|_+$/g, "");
      if (!condKey) continue;
      try {
        await supabaseClient
          .from("careflow_patient_health_memory")
          .upsert(
            {
              patient_id: patientId,
              category: "condition",
              condition_key: condKey,
              condition_label: cond,
              source: "report_upload",
              notes: `From ${reportType} (${reportDate})`,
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
              fact_key: condKey,
              fact_value: cond,
              updated_at: new Date().toISOString(),
            },
            { onConflict: "patient_id,fact_key" },
          );
      } catch (memErr) {
        console.error("[careflow-analyze-report] Health memory sync note:", memErr);
      }
    }

    // Record summary entry into Layer 2 timeline (careflow_ai_daily_logs)
    let logId: string | null = null;
    try {
      const { data: savedLog, error: logErr } = await supabaseClient
        .from("careflow_ai_daily_logs")
        .insert({
          patient_id: patientId,
          log_date: reportDate || todayStr,
          raw_message: `Uploaded medical report: ${fileName}`,
          ai_reply: plainSummary,
          structured_tags: {
            symptoms: [],
            severity: "",
            triggers: [],
            meds_mentioned: medicines.map((m) => m.name),
            summary: plainSummary,
            diagnosis,
            medicines,
            extracted_metrics: extractedMetrics,
            report_id: savedReport.id,
            extraction_id: savedExtraction.id,
          },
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
    } catch (logEx) {
      console.error("[careflow-analyze-report] Timeline log exception:", logEx);
    }

    // Write immutable audit event into careflow_audit_logs
    try {
      await supabaseClient.from("careflow_audit_logs").insert({
        actor_id: user.id,
        action: "report_uploaded",
        resource_type: "careflow_reports",
        resource_id: String(savedReport.id),
        metadata: {
          extraction_id: savedExtraction.id,
          storage_path: storagePath,
          file_name: fileName,
          report_type: reportType,
          report_date: reportDate,
          diagnosis,
          medicines_count: medicines.length,
        },
      });
    } catch (auditErr) {
      console.error("[careflow-analyze-report] Audit log error:", auditErr);
    }

    return jsonResponse({
      success: true,
      report: { ...savedReport, extraction_id: savedExtraction.id, file_url: signedUrl },
      extraction: {
        ...savedExtraction,
        diagnosis,
        medicines,
        structured_data: structuredData,
        file_url: signedUrl,
      },
      structured_data: structuredData,
      persistence: {
        storage_saved: true,
        db_saved: true,
        report_id: savedReport.id,
        extraction_id: savedExtraction.id,
        log_id: logId,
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
