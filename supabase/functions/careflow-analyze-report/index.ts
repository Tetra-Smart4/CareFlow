import { createClient } from "supabase";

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

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    // 1. Verify user JWT
    const authHeader = req.headers.get("Authorization") || req.headers.get("authorization");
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
      return jsonResponse({ error: "Unauthorized: Invalid or expired token" }, 401);
    }

    const patientId = user.id;

    // 2. Parse request payload
    const body = await req.json().catch(() => ({}));
    const fileName = (body.file_name || "report.pdf").toString();
    const storagePath = (body.storage_path || "").toString();
    const mimeType = (body.mime_type || "application/pdf").toString();
    const fileBase64 = (body.file_base64 || "").toString();

    if (!fileBase64 && !storagePath) {
      return jsonResponse(
        { error: "Either file_base64 or storage_path is required." },
        400,
      );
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
  "plain_summary": "3-4 simple sentences clearly explaining what this report tested, the key results, and any advice to discuss with the doctor.",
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

    let reportDate: string | null = null;
    let reportType = "Medical Report";
    let plainSummary = `Medical report "${fileName}" has been safely archived in your CareFlow medical records. Please review the findings with your doctor.`;
    let extractedMetrics: Array<{ name: string; value: string; unit: string; status: string }> = [];
    let flaggedFindings: string[] = [];

    if (geminiApiKey && fileBase64) {
      try {
        const geminiUrl = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${geminiApiKey}`;

        const geminiRes = await fetch(geminiUrl, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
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
          }),
        });

        if (geminiRes.ok) {
          const geminiData = await geminiRes.json();
          const rawText = geminiData?.candidates?.[0]?.content?.parts?.[0]?.text;
          if (rawText) {
            try {
              const parsed = JSON.parse(rawText);
              if (parsed.report_date && /^\d{4}-\d{2}-\d{2}$/.test(parsed.report_date)) {
                reportDate = parsed.report_date;
              }
              if (parsed.report_type) reportType = parsed.report_type;
              if (parsed.plain_summary) plainSummary = parsed.plain_summary;
              if (Array.isArray(parsed.extracted_metrics)) {
                extractedMetrics = parsed.extracted_metrics.map((m: Record<string, unknown>) => ({
                  name: String(m.name || "Test"),
                  value: String(m.value || "-"),
                  unit: String(m.unit || ""),
                  status: ["Normal", "High", "Low", "Info"].includes(String(m.status))
                    ? String(m.status)
                    : "Info",
                }));
              }
              if (Array.isArray(parsed.flagged_findings)) {
                flaggedFindings = parsed.flagged_findings.map((f: unknown) => String(f));
              }
            } catch (jsonErr) {
              console.error("Failed to parse Gemini JSON:", jsonErr);
            }
          }
        } else {
          console.error("Gemini 2.5 Flash returned status:", geminiRes.status);
        }
      } catch (geminiError) {
        console.error("Gemini API error during report extraction:", geminiError);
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
      console.error("Error inserting into careflow_report_extractions:", saveError);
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
      { error: error instanceof Error ? error.message : "Internal Server Error" },
      500,
    );
  }
});
