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
    // 1. Verify Doctor JWT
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

    const doctorId = user.id;

    // 2. Parse request payload
    const body = await req.json().catch(() => ({}));
    const patientId = (body.patient_id || "").toString().trim();

    if (!patientId) {
      return jsonResponse({ error: "patient_id is required." }, 400);
    }

    // 3. Confirm active, non-revoked grant exists in careflow_doctor_access_grants
    let hasGrant = false;

    try {
      const { data: grant } = await supabaseClient
        .from("careflow_doctor_access_grants")
        .select("id, status, is_active, revoked_at")
        .eq("patient_id", patientId)
        .eq("doctor_id", doctorId)
        .maybeSingle();

      if (grant && (grant.status === "active" || grant.is_active === true) && !grant.revoked_at) {
        hasGrant = true;
      }
    } catch (_) {}

    // Fallback: also check careflow_record_access_grants if table named differently
    if (!hasGrant) {
      try {
        const { data: altGrant } = await supabaseClient
          .from("careflow_record_access_grants")
          .select("id, status, is_active, revoked_at")
          .eq("patient_id", patientId)
          .eq("doctor_id", doctorId)
          .maybeSingle();

        if (altGrant && (altGrant.status === "active" || altGrant.is_active === true) && !altGrant.revoked_at) {
          hasGrant = true;
        }
      } catch (_) {}
    }

    if (!hasGrant) {
      return jsonResponse(
        {
          error: "Patient consent required to view AI Clinical Brief",
          code: "CONSENT_REQUIRED",
        },
        403,
      );
    }

    // 4. Fetch patient context
    // A) AI Daily Logs
    const { data: dailyLogs } = await supabaseClient
      .from("careflow_ai_daily_logs")
      .select("log_date, raw_message, ai_reply, structured_tags, created_at")
      .eq("patient_id", patientId)
      .order("created_at", { ascending: false })
      .limit(10);

    // B) Report Extractions
    const { data: reportExtractions } = await supabaseClient
      .from("careflow_report_extractions")
      .select("file_name, report_date, report_type, plain_summary, extracted_metrics, flagged_findings")
      .eq("patient_id", patientId)
      .order("report_date", { ascending: false })
      .limit(10);

    // C) Prescriptions
    const { data: prescriptions } = await supabaseClient
      .from("careflow_prescriptions")
      .select("medication_name, dosage, frequency, duration, instructions, status, created_at")
      .eq("patient_id", patientId)
      .limit(10);

    // D) Consultation Vitals
    const { data: vitals } = await supabaseClient
      .from("careflow_consultation_vitals")
      .select("*")
      .eq("patient_id", patientId)
      .order("created_at", { ascending: false })
      .limit(5);

    // 5. Call Gemini 2.5 Flash to synthesize 30-Second Clinical Brief
    const systemPrompt = `You are CareFlow Clinical AI, an expert medical summarizer for licensed physicians.

TASK:
Produce an ultra-concise, high-density "30-Second Clinical Brief" summarizing this patient's clinical trajectory.

RULES:
1. STRICT FACTUAL ACCURACY: Only synthesize from the provided records. Never invent diagnoses, symptoms, or lab findings.
2. CITATIONS: In "key_report_findings", cite the specific report date and abnormal parameter values (e.g., "2024-05-12 Blood Test: Hemoglobin 11.2 g/dL (Low)").
3. OUTPUT FORMAT: Respond ONLY with a valid JSON object matching this schema:
{
  "overview": "2-3 concise clinical summary sentences highlighting current health trajectory, stability, and major trends.",
  "recent_symptoms": [
    "YYYY-MM-DD: Symptom description and severity (e.g. '2026-11-28: Mild tension headache, resolved with rest')"
  ],
  "key_report_findings": [
    "YYYY-MM-DD (Report Type): Flagged abnormal or critical finding"
  ],
  "active_medications": [
    "Medication Name Dosage Frequency (e.g. 'Metformin 500mg BID')"
  ],
  "suggested_questions": [
    "2-3 high-yield clinical questions for the physician to ask during consultation"
  ]
}`;

    const contextPayload = {
      patient_id: patientId,
      daily_logs: dailyLogs || [],
      past_reports: reportExtractions || [],
      prescriptions: prescriptions || [],
      recent_vitals: vitals || [],
    };

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");

    let brief = {
      overview: "Patient records reviewed. Clinical history includes recent symptom logs, diagnostic report extractions, and medication schedules.",
      recent_symptoms: [] as string[],
      key_report_findings: [] as string[],
      active_medications: [] as string[],
      suggested_questions: [
        "How are you currently feeling compared to your last check-in?",
        "Have you experienced any changes in symptoms or side effects with your current medicines?",
      ],
    };

    if (geminiApiKey) {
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
                    text: `Generate a 30-Second Clinical Brief from the following verified patient records:\n${JSON.stringify(contextPayload)}`,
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
              brief = {
                overview: parsed.overview || brief.overview,
                recent_symptoms: Array.isArray(parsed.recent_symptoms)
                  ? parsed.recent_symptoms
                  : [],
                key_report_findings: Array.isArray(parsed.key_report_findings)
                  ? parsed.key_report_findings
                  : [],
                active_medications: Array.isArray(parsed.active_medications)
                  ? parsed.active_medications
                  : [],
                suggested_questions: Array.isArray(parsed.suggested_questions)
                  ? parsed.suggested_questions
                  : brief.suggested_questions,
              };
            } catch (pErr) {
              console.error("Failed to parse Gemini brief JSON:", pErr);
            }
          }
        }
      } catch (geminiError) {
        console.error("Gemini API error during doctor brief synthesis:", geminiError);
      }
    } else {
      // Fallback synthesis if no key configured in dev
      if (dailyLogs && dailyLogs.length > 0) {
        brief.recent_symptoms = dailyLogs.slice(0, 3).map((l: { log_date?: string; structured_tags?: { summary?: string } }) =>
          `${l.log_date || "Recent"}: ${l.structured_tags?.summary || "Health check-in logged"}`);
      }
      if (reportExtractions && reportExtractions.length > 0) {
        brief.key_report_findings = reportExtractions.slice(0, 3).map((r: { report_date?: string; report_type?: string; flagged_findings?: string[] }) =>
          `${r.report_date || "Report"} (${r.report_type || "Lab"}): ${(r.flagged_findings && r.flagged_findings[0]) || "Review with patient"}`);
      }
      if (prescriptions && prescriptions.length > 0) {
        brief.active_medications = prescriptions.map((p: { medication_name?: string; dosage?: string; frequency?: string }) =>
          `${p.medication_name || "Rx"} ${p.dosage || ""} ${p.frequency || ""}`.trim());
      }
    }

    return jsonResponse({
      success: true,
      brief,
      patient_id: patientId,
    });
  } catch (error) {
    console.error("Unhandled error in careflow-doctor-brief:", error);
    return jsonResponse(
      { error: error instanceof Error ? error.message : "Internal Server Error" },
      500,
    );
  }
});
