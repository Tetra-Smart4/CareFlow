import { createClient } from "supabase";

const PRIMARY_GEMINI_MODEL = "gemini-flash-latest";
const FALLBACK_GEMINI_MODEL = "gemini-2.0-flash";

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
    // 1. Verify user JWT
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

    const patientId = user.id;

    // 2. Parse request payload
    const body = await req.json().catch(() => ({}));
    const fileName = (body.file_name || "report.pdf").toString();
    const storagePath = (body.storage_path || "").toString();
    const mimeType = (body.mime_type || "application/pdf").toString();
    let fileBase64 = (body.file_base64 || "").toString();

    if (!fileBase64 && !storagePath) {
      return jsonResponse(
        { error: "Either file_base64 or storage_path is required." },
        400,
      );
    }

    // Load file bytes from Storage if caller only provided storage_path
    if (!fileBase64 && storagePath) {
      try {
        const { data: blob, error: dlError } = await supabaseClient.storage
          .from("careflow-reports")
          .download(storagePath);
        if (dlError) {
          console.error(
            "[careflow-analyze-report] Storage download error:",
            dlError,
          );
        } else if (blob) {
          const buf = new Uint8Array(await blob.arrayBuffer());
          fileBase64 = bytesToBase64(buf);
        }
      } catch (storageErr) {
        console.error(
          "[careflow-analyze-report] Storage download exception:",
          storageErr,
        );
      }
    }

    // 3. System prompt for medical report extraction
    const systemPrompt = `You are CareFlow AI Report Specialist, an expert medical document analyst.

MEDICAL SAFETY RULES:
1. STRICTLY INFORMATIONAL: You extract and summarize medical test reports. You do NOT make medical diagnoses, prescribe treatments, or guess missing information.
2. CITATION: Always cite the actual report date and file name from the document.
3. OUTPUT FORMAT: Output valid JSON strictly following this schema:
{
  "report_date": "YYYY-MM-DD or null if not printed",
  "report_type": "Blood Test | X-Ray | MRI | CT Scan | Prescription | Discharge Summary | Diagnostic Report | Lab Test",
  "plain_summary": "3-4 simple sentences clearly explaining what this report tested, the key results, and any notable findings in plain language.",
  "extracted_metrics": [
    {
      "name": "Parameter Name (e.g. Hemoglobin, Glucose, Platelets)",
      "value": "Value as string (e.g. 13.5, Positive, Normal)",
      "unit": "Unit of measurement (e.g. g/dL, mg/dL, /mcL or empty if none)",
      "status": "Normal | High | Low | Info"
    }
  ],
  "flagged_findings": [
    "Short string highlighting abnormal/concerning values (e.g. 'Fasting Blood Glucose 145 mg/dL is High')"
  ]
}`;

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
    if (!geminiApiKey) {
      console.error(
        "[careflow-analyze-report] GEMINI_API_KEY is missing from environment secrets.",
      );
    }

    let reportDate: string | null = null;
    let reportType = "Medical Report";
    let plainSummary =
      `Medical report "${fileName}" has been archived in your CareFlow medical records.`;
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
                text: `Analyze this medical document titled "${fileName}". Extract the report date, report type, plain patient summary, all metric values with Normal/High/Low status, and any flagged findings.`,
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
              plainSummary = String(parsed.plain_summary);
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

    // Default report date to today if not detected
    if (!reportDate) {
      reportDate = new Date().toISOString().split("T")[0];
    }

    // 4. Save into careflow_report_extractions
    const { data: savedRow, error: saveError } = await supabaseClient
      .from("careflow_report_extractions")
      .insert({
        patient_id: patientId,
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

    if (saveError) {
      console.error(
        "[careflow-analyze-report] Error inserting into careflow_report_extractions:",
        saveError,
      );
    }

    const resultExtraction = savedRow || {
      patient_id: patientId,
      file_name: fileName,
      storage_path: storagePath,
      mime_type: mimeType,
      report_date: reportDate,
      report_type: reportType,
      plain_summary: plainSummary,
      extracted_metrics: extractedMetrics,
      flagged_findings: flaggedFindings,
    };

    return jsonResponse({
      success: true,
      extraction: resultExtraction,
    });
  } catch (error) {
    console.error("Unhandled error in careflow-analyze-report:", error);
    return jsonResponse(
      {
        error: error instanceof Error ? error.message : "Internal Server Error",
      },
      500,
    );
  }
});
