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

function cleanStringArray(val: unknown): string[] {
  if (!Array.isArray(val)) return [];
  return val
    .map((item) => String(item ?? "").trim())
    .filter((item) => item.length > 0);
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

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405);
  }

  try {
    // 1. Authenticate user from JWT in Authorization header
    const authHeader =
      req.headers.get("Authorization") || req.headers.get("authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Missing Authorization header" }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
    if (!supabaseUrl || !supabaseAnonKey) {
      return jsonResponse(
        { error: "Missing Supabase configuration in environment" },
        500,
      );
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

    // 2. Parse request body
    const body = await req.json().catch(() => ({}));
    const message = (body.message || "").toString().trim();
    const explicitTargetDate = body.target_date
      ? body.target_date.toString().trim()
      : null;
    const clientLocalTime = body.local_time
      ? body.local_time.toString().trim()
      : null;

    if (!message) {
      return jsonResponse({ error: "Message is required." }, 400);
    }

    const now = new Date();
    const nowIso = now.toISOString();
    const todayStr = nowIso.split("T")[0];
    const logDate = explicitTargetDate || todayStr;
    const effectiveCurrentTime = clientLocalTime || nowIso;

    // Detect any YYYY-MM-DD mentioned inside natural language query
    const dateMatch = message.match(/\b(\d{4}-\d{2}-\d{2})\b/);
    const mentionedDate = dateMatch ? dateMatch[1] : null;
    const targetQueryDate = explicitTargetDate || mentionedDate;

    // 3. Load Full Longitudinal Patient Context from Supabase (fail-safe parallel queries)
    const [
      profileRes,
      reportsRes,
      recentLogsRes,
      targetDateLogsRes,
      prescriptionsRes,
      scheduledDosesRes,
      consultationsRes,
      conditionsRes,
      allergiesRes,
    ] = await Promise.all([
      supabaseClient
        .from("profiles")
        .select("full_name, age, gender")
        .eq("id", patientId)
        .maybeSingle()
        .then((r) => r.data)
        .catch(() => null),

      // Multi-year extracted medical reports & prescriptions (up to 25 reports, newest first)
      supabaseClient
        .from("careflow_report_extractions")
        .select(
          "file_name, report_date, report_type, plain_summary, extracted_metrics, flagged_findings, created_at",
        )
        .eq("patient_id", patientId)
        .order("report_date", { ascending: false })
        .limit(25)
        .then((r) => r.data || [])
        .catch(() => []),

      // Last 15 conversation turns & daily logs for continuous conversational memory
      supabaseClient
        .from("careflow_ai_daily_logs")
        .select("log_date, raw_message, ai_reply, structured_tags, created_at")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // All logs for specific target_date if requested
      targetQueryDate
        ? supabaseClient
            .from("careflow_ai_daily_logs")
            .select(
              "log_date, raw_message, ai_reply, structured_tags, created_at",
            )
            .eq("patient_id", patientId)
            .eq("log_date", targetQueryDate)
            .order("created_at", { ascending: true })
            .then((r) => r.data || [])
            .catch(() => [])
        : Promise.resolve([]),

      // Active prescriptions
      supabaseClient
        .from("careflow_prescriptions")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // Scheduled doses & adherence statuses
      supabaseClient
        .from("careflow_scheduled_doses")
        .select("*")
        .eq("patient_id", patientId)
        .order("scheduled_time", { ascending: false })
        .limit(20)
        .then((r) => r.data || [])
        .catch(() => []),

      // Past clinic consultations
      supabaseClient
        .from("careflow_consultations")
        .select("*")
        .eq("patient_id", patientId)
        .order("created_at", { ascending: false })
        .limit(15)
        .then((r) => r.data || [])
        .catch(() => []),

      // Medical conditions
      supabaseClient
        .from("careflow_patient_conditions")
        .select("*")
        .eq("patient_id", patientId)
        .then((r) => r.data || [])
        .catch(() => []),

      // Allergies
      supabaseClient
        .from("careflow_patient_allergies")
        .select("*")
        .eq("patient_id", patientId)
        .then((r) => r.data || [])
        .catch(() => []),
    ]);

    const patientProfile = profileRes || null;
    const recentLogsDesc = Array.isArray(recentLogsRes) ? recentLogsRes : [];
    const recentLogsChrono = [...recentLogsDesc].reverse();

    // 4. Natural Multi-Mode System Prompt
    const systemPrompt = `You are CareFlow AI, a warm, intelligent, natural conversational health assistant powered by Gemini, connected to this patient's personal multi-year medical records.

PATIENT & ENVIRONMENT CONTEXT:
- Patient Profile: ${JSON.stringify(patientProfile)}
- Current Date: ${todayStr}
- Current Local/Server Timestamp: ${effectiveCurrentTime}
- Active Date Filter (if any): ${explicitTargetDate || "None"}

LONGITUDINAL MEDICAL RECORDS FROM DATABASE (TRUTH SOURCE):
- Multi-Year Uploaded Reports & Prescriptions (careflow_report_extractions, up to 25): ${JSON.stringify(reportsRes)}
- Active Prescriptions (careflow_prescriptions): ${JSON.stringify(prescriptionsRes)}
- Scheduled Medication Doses (careflow_scheduled_doses): ${JSON.stringify(scheduledDosesRes)}
- Past Clinic Consultations (careflow_consultations): ${JSON.stringify(consultationsRes)}
- Known Conditions (careflow_patient_conditions): ${JSON.stringify(conditionsRes)}
- Allergies (careflow_patient_allergies): ${JSON.stringify(allergiesRes)}
- Specific Date Logs (${targetQueryDate || "N/A"}): ${JSON.stringify(targetDateLogsRes)}

HOW TO RESPOND NATURALLY (CHOOSE THE RIGHT MODE BASED ON THE USER'S MESSAGE):

1. CASUAL CHAT / GREETINGS (e.g., "Hey, how are you?", "Good morning", "Thanks!"):
   - Respond warmly, naturally, and concisely like real Gemini.
   - Do NOT force a medical summary or lecture them.
   - Keep structured_tags COMPLETELY EMPTY: symptoms: [], triggers: [], meds_mentioned: [], severity: "none", summary: "".

2. MEDICINE & HEALTH INFORMATION QUESTIONS (e.g., "Tell me about Paracetamol", "What does Metformin do?"):
   - Explain clearly in simple everyday words what the medicine is commonly used for, common precautions (e.g. liver caution, taking with food, avoiding duplicate active ingredients), and when to seek a doctor's advice.
   - Include a brief, caring reminder to confirm exact dosing and suitability with their doctor.
   - Because they are only asking for general info (not logging that they took a pill right now or feeling a symptom), keep structured_tags arrays EMPTY ([]).

3. REAL-TIME MEDICINE INTAKE & NEXT-DOSE GUIDANCE (e.g., "I just took Paracetamol 500mg", "When can I take my next tablet?"):
   - When logging medicine intake now: Warmly confirm you've logged it with the exact current timestamp (${effectiveCurrentTime}), and record it in structured_tags.meds_mentioned (e.g. ["Paracetamol 500mg (logged at ${effectiveCurrentTime})"]). Mention a brief reminder to follow their doctor's prescribed schedule.
   - When asked "When can I take my next dose/tablet?": Check the conversation history, recent daily logs (including created_at timestamps and meds_mentioned), scheduled doses, and active prescriptions. Tell them clearly when their previous dose was logged, explain general safe dosing spacing/intervals in plain informational terms (never prescribing or guaranteeing safety), and remind them to confirm with their doctor or prescription label.

4. SYMPTOM LOGGING (e.g., "I have a headache since morning after skipping breakfast"):
   - Respond with genuine empathy and practical supportive tips (rest, hydration, tracking triggers), plus when to seek urgent medical care if red flags occur. Include a brief reminder to consult a doctor for medical advice/diagnosis.
   - Populate structured_tags accurately with symptoms, severity ("mild" | "moderate" | "severe"), triggers, meds_mentioned (if taken), and a concise 1-sentence summary.

5. MULTI-YEAR HISTORY & DATE LOOKUPS (e.g., "What happened to me on [date]?", "How has my health changed over the last 3 years?"):
   - Synthesize strictly from the provided Multi-Year Uploaded Reports (careflow_report_extractions), Daily Logs, Scheduled Doses, and Consultations chronologically.
   - ALWAYS cite the actual report_date, file_name, report_type, and concrete metrics/flagged findings present in the records.
   - NEVER invent dates, lab values, or events not in the database. If no records exist for a requested date, say so warmly and clearly.

MEDICAL SAFETY GUARDRAILS:
- Strictly informational: NEVER diagnose diseases or prescribe medicines.
- Include a brief, natural reminder to confirm dosing/treatment with a doctor whenever discussing medicines, doses, or symptoms.

OUTPUT FORMAT:
Respond ONLY with a valid JSON object matching this exact schema:
{
  "reply": "Your natural, helpful, well-formatted conversational response",
  "structured_tags": {
    "symptoms": [],
    "severity": "none",
    "triggers": [],
    "meds_mentioned": [],
    "summary": ""
  }
}`;

    // Build multi-turn Gemini conversation history (oldest -> newest)
    const conversationContents: Array<{
      role: string;
      parts: Array<{ text: string }>;
    }> = [];

    for (const log of recentLogsChrono.slice(-12)) {
      const userMsg = (log.raw_message || "").toString().trim();
      const modelReply = (log.ai_reply || "").toString().trim();
      if (userMsg) {
        conversationContents.push({
          role: "user",
          parts: [
            {
              text: `[Date: ${log.log_date || "unknown"}, Time: ${log.created_at || "unknown"}] ${userMsg}`,
            },
          ],
        });
      }
      if (modelReply) {
        conversationContents.push({
          role: "model",
          parts: [
            {
              text: JSON.stringify({
                reply: modelReply,
                structured_tags: log.structured_tags || {
                  symptoms: [],
                  severity: "none",
                  triggers: [],
                  meds_mentioned: [],
                  summary: "",
                },
              }),
            },
          ],
        });
      }
    }

    // Append current user turn
    conversationContents.push({
      role: "user",
      parts: [
        {
          text: `[Current Date: ${logDate}, Current Time: ${effectiveCurrentTime}] ${message}`,
        },
      ],
    });

    const geminiApiKey = Deno.env.get("GEMINI_API_KEY");

    let reply = "";
    let structuredTags: Record<string, unknown> = {
      symptoms: [],
      severity: "none",
      triggers: [],
      meds_mentioned: [],
      summary: "",
    };

    if (geminiApiKey) {
      const requestBody = {
        systemInstruction: {
          parts: [{ text: systemPrompt }],
        },
        contents: conversationContents,
        generationConfig: {
          responseMimeType: "application/json",
          temperature: 0.45,
        },
      };

      const callGemini = async (modelName: string) => {
        const url = `https://generativelanguage.googleapis.com/v1beta/models/${modelName}:generateContent?key=${geminiApiKey}`;
        return await fetch(url, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(requestBody),
        });
      };

      try {
        let geminiRes = await callGemini("gemini-2.5-flash");
        if (!geminiRes.ok) {
          console.warn(
            "gemini-2.5-flash failed with status:",
            geminiRes.status,
            await geminiRes.text().catch(() => ""),
          );
          geminiRes = await callGemini("gemini-2.0-flash");
        }

        if (geminiRes.ok) {
          const geminiData = await geminiRes.json();
          const candidateText =
            geminiData?.candidates?.[0]?.content?.parts?.[0]?.text;

          if (candidateText) {
            try {
              const parsed = JSON.parse(stripJsonFences(candidateText));
              reply = (parsed.reply || "").toString().trim();
              if (parsed.structured_tags && typeof parsed.structured_tags === "object") {
                const rawTags = parsed.structured_tags as Record<string, unknown>;
                const sev = String(rawTags.severity || "none").toLowerCase();
                structuredTags = {
                  symptoms: cleanStringArray(rawTags.symptoms),
                  severity: ["mild", "moderate", "severe"].includes(sev)
                    ? sev
                    : "none",
                  triggers: cleanStringArray(rawTags.triggers),
                  meds_mentioned: cleanStringArray(rawTags.meds_mentioned),
                  summary: String(rawTags.summary || "").trim(),
                };
              }
            } catch {
              reply = candidateText.toString().trim();
            }
          }
        }
      } catch (geminiError) {
        console.error("Gemini API call error:", geminiError);
      }
    }

    // 5. Graceful fallback if Gemini key missing or API temporarily unavailable
    if (!reply) {
      const lower = message.toLowerCase();
      if (lower.includes("what happened")) {
        const matchingLogs = targetQueryDate ? targetDateLogsRes : recentLogsDesc;
        if (!matchingLogs || matchingLogs.length === 0) {
          reply = `I checked your CareFlow records for ${targetQueryDate || logDate}, and there are no health logs recorded for that date.\n\nPlease consult your doctor for any medical concerns.`;
        } else {
          const summaries = matchingLogs
            .map(
              (l: {
                raw_message?: string;
                structured_tags?: { summary?: string };
              }) => l.structured_tags?.summary || l.raw_message || "",
            )
            .filter(Boolean)
            .join("\n• ");
          reply = `Here is what was recorded on ${targetQueryDate || logDate}:\n• ${summaries}\n\nFor medical advice or treatment, please consult your doctor.`;
        }
      } else if (
        ["hi", "hello", "hey", "good morning", "good evening", "thanks", "thank you"].some(
          (g) => lower === g || lower.startsWith(`${g} `) || lower.startsWith(`${g},`),
        )
      ) {
        reply =
          "Hi! I'm CareFlow AI, your health companion. Feel free to share how you're feeling, ask about a medicine, or ask about your past medical reports anytime.";
      } else {
        reply = `I've saved your update for ${logDate}. Note: The live Gemini service is temporarily unavailable, so I stored your message directly to your timeline. For medical guidance or dosing, please confirm with your doctor.`;
      }
    }

    // 6. Save conversation turn permanently into careflow_ai_daily_logs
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
