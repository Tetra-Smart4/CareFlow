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

    // 3. Extract structured data with Gemini (numbered points only, simple language)
    const systemPrompt = `You are CareFlow AI Report Specialist, an expert medical document analyst.

MEDICAL SAFETY & FORMATTING RULES:
1. STRICTLY INFORMATIONAL: Extract and summarize verified document facts only. Never invent test values, diagnose diseases, or prescribe treatments.
2. NUMBERED POINTS ONLY: In "plain_summary", NEVER write paragraph walls. Always write strictly 4 short, clear numbered points separated by newlines using plain everyday words:
1. Main finding: ...
2. What it means in simple words: ...
3. Comparison or flagged values (if available): ...
4. Next step to discuss with your doctor: ...
3. CITATION: Include the actual report date from the document if printed.
4. OUTPUT FORMAT: Output valid JSON strictly matching this schema:
{
  "report_date": "YYYY-MM-DD or null if not printed",
  "report_type": "Blood Test | X-Ray | MRI | CT Scan | Prescription | Discharge Summary | Diagnostic Report | Lab Test",
  "plain_summary": "1. Main finding: ...\\n2. What it means in simple words: ...\\n3. Flagged values: ...\\n4. Next step to discuss with your doctor: ...",
  "extracted_metrics": [
    {
      "name": "Parameter Name (e.g. Hemoglobin, Fasting Glucose, Platelets)",
      "value": "Measured value as string",
      "unit": "Unit of measurement (e.g. g/dL, mg/dL, or empty)",
      "status": "Normal | High | Low | Info"
    }
  ],
  "flagged_findings": [
    "Short factual highlight of abnormal/concerning value (e.g. 'Fasting Glucose 145 mg/dL is High')"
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
    let plainSummary =
      `1. Main finding: "${fileName}" was safely uploaded and stored in your CareFlow records.\n2. What it means in simple words: Automated text extraction had limited readability for this file.\n3. Flagged values: None extracted automatically; please open the original file to check numbers.\n4. Next step to discuss with your doctor: Share this report during your next in-clinic visit.`;
    let extractedMetrics: Array<{
      name: string;
      value: string;
      unit: string;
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
                text: `Analyze this medical document titled "${fileName}". Extract the report_date, report_type, plain_summary strictly as 4 clear numbered points (1. Main finding, 2. What it means in simple words, 3. Flagged values, 4. Next step to discuss with your doctor), all extracted_metrics with Normal/High/Low status, and flagged_findings.`,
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
            if (parsed.plain_summary) {
              plainSummary = String(parsed.plain_summary).trim();
            }
            if (Array.isArray(parsed.extracted_metrics)) {
              extractedMetrics = parsed.extracted_metrics.map(
                (m: Record<string, unknown>) => ({
                  name: String(m.name || "Test"),
                  value: String(m.value || "-"),
                  unit: String(m.unit || ""),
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
            meds_mentioned: [],
            summary: plainSummary,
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
        },
      });
    } catch (auditErr) {
      console.error("[careflow-analyze-report] Audit log error:", auditErr);
    }

    return jsonResponse({
      success: true,
      report: { ...savedReport, extraction_id: savedExtraction.id, file_url: signedUrl },
      extraction: { ...savedExtraction, file_url: signedUrl },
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
