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
  // Handle CORS preflight
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      status: 200,
      headers: corsHeaders,
    });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    // 1. Authenticate user from JWT in Authorization header
    const authHeader = req.headers.get("Authorization") || req.headers.get("authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Missing Authorization header" }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
    if (!supabaseUrl || !supabaseAnonKey) {
      return jsonResponse({ error: "Missing Supabase configuration in environment" }, 500);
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

    // 2. Parse request body
    const body = await req.json().catch(() => ({}));
    const message = (body.message || "").toString().trim();
    const explicitTargetDate = body.target_date ? body.target_date.toString().trim() : null;

    if (!message) {
      return jsonResponse({ error: "Message is required." }, 400);
    }

    // Determine target log date
    const today = new Date();
    const todayStr = today.toISOString().split("T")[0];
    const logDate = explicitTargetDate || todayStr;

    // 3. Fetch real patient context from live Supabase tables
    // A) Recent daily logs or target date logs
    let logsQuery = supabaseClient
      .from("careflow_ai_daily_logs")
      .select("log_date, raw_message, ai_reply, structured_tags, created_at")
      .eq("patient_id", patientId);

    if (explicitTargetDate) {
      logsQuery = logsQuery.eq("log_date", explicitTargetDate);
    } else {
      logsQuery = logsQuery.order("created_at", { ascending: false }).limit(10);
    }
    const { data: pastLogs } = await logsQuery;

    // B) Active prescriptions
    const { data: prescriptions } = await supabaseClient
      .from("careflow_prescriptions")
      .select("medication_name, dosage, frequency, duration, instructions, status")
      .eq("patient_id", patientId)
      .limit(10);

    // C) Scheduled doses
    const { data: scheduledDoses } = await supabaseClient
      .from("careflow_scheduled_doses")
      .select("medicine_name, dosage, scheduled_time, status")
      .eq("patient_id", patientId)
      .limit(10);

    // 4. Call Gemini API (gemini-2.5-flash)
    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");

    const systemPrompt = `You are CareFlow AI, an empathetic, caring, and reliable AI Health Companion.

CORE MEDICAL SAFETY RULES:
1. STRICTLY INFORMATIONAL: You provide health tracking, symptom journaling, and personal history review. You NEVER diagnose diseases or conditions, NEVER prescribe medicines or alter dosages, and NEVER invent medical facts not in the patient's records.
2. ALWAYS include a subtle, caring informational disclaimer: "Note: I am CareFlow AI, an informational companion. For medical diagnosis or treatment, please consult your doctor."
3. IF THE PATIENT IS LOGGING EVENTS (symptoms, pain levels, meals, sleep, mood, or meds taken):
   - Respond warmly and validate their experience in clear, simple language.
   - Extract structured tags:
     - symptoms: list of string symptom names (e.g. ["headache", "fatigue"])
     - severity: "none" | "mild" | "moderate" | "severe"
     - triggers: list of triggers mentioned (e.g. ["skipped meal", "poor sleep"])
     - meds_mentioned: list of medicines mentioned (e.g. ["paracetamol 500mg"])
     - summary: one-sentence clinical summary of what the patient recorded
4. IF THE PATIENT ASKS "WHAT HAPPENED TODAY?" OR "WHAT HAPPENED ON [DATE]?" OR ABOUT PAST RECORDS:
   - Answer STRICTLY and ONLY from the provided EXISTING DAILY LOGS, ACTIVE PRESCRIPTIONS, and SCHEDULED DOSES.
   - If no logs exist for that date, state warmly and clearly: "I checked your CareFlow records, but there are no health logs recorded for [date]." NEVER hallucinate or invent past events.

OUTPUT FORMAT:
You MUST respond with a valid JSON object matching this schema:
{
  "reply": "Warm, conversational response to the patient",
  "structured_tags": {
    "symptoms": ["..."],
    "severity": "none | mild | moderate | severe",
    "triggers": ["..."],
    "meds_mentioned": ["..."],
    "summary": "Concise 1-sentence summary"
  }
}`;

    const contextPayload = {
      patient_id: patientId,
      current_date: todayStr,
      query_target_date: logDate,
      existing_daily_logs_in_database: pastLogs || [],
      active_prescriptions_in_database: prescriptions || [],
      scheduled_doses_in_database: scheduledDoses || [],
      user_message: message,
    };

    let reply = "";
    let structuredTags: Record<string, unknown> = {
      symptoms: [],
      severity: "none",
      triggers: [],
      meds_mentioned: [],
      summary: "",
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
                parts: [{ text: JSON.stringify(contextPayload) }],
              },
            ],
            generationConfig: {
              responseMimeType: "application/json",
              temperature: 0.2,
            },
          }),
        });

        if (geminiRes.ok) {
          const geminiData = await geminiRes.json();
          const candidateText =
            geminiData?.candidates?.[0]?.content?.parts?.[0]?.text;

          if (candidateText) {
            try {
              const parsed = JSON.parse(candidateText);
              reply = parsed.reply || "";
              if (parsed.structured_tags) {
                structuredTags = {
                  symptoms: Array.isArray(parsed.structured_tags.symptoms)
                    ? parsed.structured_tags.symptoms
                    : [],
                  severity: parsed.structured_tags.severity || "none",
                  triggers: Array.isArray(parsed.structured_tags.triggers)
                    ? parsed.structured_tags.triggers
                    : [],
                  meds_mentioned: Array.isArray(parsed.structured_tags.meds_mentioned)
                    ? parsed.structured_tags.meds_mentioned
                    : [],
                  summary: parsed.structured_tags.summary || "",
                };
              }
            } catch {
              reply = candidateText;
            }
          }
        } else {
          // If gemini-2.5-flash returns non-200, try gemini-1.5-flash fallback
          const fallbackUrl = `https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=${geminiApiKey}`;
          const fallbackRes = await fetch(fallbackUrl, {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              contents: [
                {
                  role: "user",
                  parts: [{ text: `${systemPrompt}\n\nContext:\n${JSON.stringify(contextPayload)}` }],
                },
              ],
            }),
          });
          if (fallbackRes.ok) {
            const fbData = await fallbackRes.json();
            const rawText = fbData?.candidates?.[0]?.content?.parts?.[0]?.text || "";
            try {
              const parsed = JSON.parse(rawText);
              reply = parsed.reply || rawText;
              if (parsed.structured_tags) structuredTags = parsed.structured_tags;
            } catch {
              reply = rawText;
            }
          }
        }
      } catch (geminiError) {
        console.error("Gemini API error:", geminiError);
      }
    }

    // Graceful fallback if Gemini was unavailable or key not configured
    if (!reply) {
      if (message.toLowerCase().includes("what happened")) {
        if (!pastLogs || pastLogs.length === 0) {
          reply = `I checked your CareFlow records for ${logDate}, but no health check-ins or symptoms were logged for that day.\n\nNote: I am CareFlow AI, an informational companion. For medical diagnosis or treatment, please consult your doctor.`;
        } else {
          const summaries = pastLogs
            .map((l: { raw_message?: string; ai_reply?: string; structured_tags?: { summary?: string } }) =>
              l.structured_tags?.summary || l.raw_message || "")
            .filter(Boolean)
            .join("\n• ");
          reply = `Here is what was recorded on ${logDate}:\n• ${summaries}\n\nNote: I am CareFlow AI, an informational companion. For medical diagnosis or treatment, please consult your doctor.`;
        }
      } else {
        reply = `Thank you for logging your health update for ${logDate}. I have recorded: "${message}". Your entry has been permanently saved to your medical timeline.\n\nNote: I am CareFlow AI, an informational companion. For medical diagnosis or treatment, please consult your doctor.`;
        structuredTags = {
          symptoms: [],
          severity: "none",
          triggers: [],
          meds_mentioned: [],
          summary: message,
        };
      }
    }

    // 5. Save the conversation turn permanently into careflow_ai_daily_logs
    const { data: savedLog, error: saveError } = await supabaseClient
      .from("careflow_ai_daily_logs")
      .insert({
        patient_id: patientId,
        log_date: logDate,
        raw_message: message,
        ai_reply: reply,
        structured_tags: structuredTags,
      })
      .select()
      .maybeSingle();

    if (saveError) {
      console.error("Error saving log to careflow_ai_daily_logs:", saveError);
    }

    return jsonResponse({
      reply,
      structured_tags: structuredTags,
      log_date: logDate,
      saved_log: savedLog,
    });
  } catch (error) {
    console.error("Unhandled error in careflow-health-chat function:", error);
    return jsonResponse(
      {
        error: error instanceof Error ? error.message : "Internal Server Error",
      },
      500,
    );
  }
});
