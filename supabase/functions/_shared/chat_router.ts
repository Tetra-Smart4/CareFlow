// Fast, zero-LLM intent router, typo normalizer, multilingual instant replies,
// IST live time/date responses, and 14/30-day memory freshness guard.

import type { CareFlowLanguage, IstDateParts } from "./gemini_config.ts";

export type ChatRoute =
  | "instant_greeting"
  | "instant_small_talk"
  | "instant_time"
  | "today_medicines"
  | "memory_resolved"
  | "health_ai"
  | "history_recall"
  | "emergency"
  | "ai_error";

export type SmallTalkKind =
  | "how_are_you"
  | "thanks"
  | "ack"
  | "bye"
  | "good_night"
  | "who_are_you";

export interface FastRouteMatch {
  route:
    | "instant_greeting"
    | "instant_small_talk"
    | "instant_time"
    | "today_medicines"
    | "memory_resolved";
  smallTalkKind?: SmallTalkKind;
  resolvedKeyword?: string;
  resolvesAlert?: boolean;
  visitedDoctor?: boolean;
}

const EMERGENCY_GUARD_REGEX =
  /\b(accident|road\s+accident|crash|heavy\s+bleeding|severe\s+bleeding|bleeding|chest\s+pain|heart\s+attack|shortness\s+of\s+breath|difficulty\s+breathing|can'?t\s+breathe|not\s+breathing|choking|fainted|unconscious|stroke|paralysis|seizure|fits|snake\s+bite|poison|burn|burns|fracture|broken\s+bone|head\s+injury|emergency|ambulance|108|112)\b/i;

const HEALTH_SIGNAL_GUARD_REGEX =
  /\b(fever|cold|cough|pain|ache|headache|stomach|tummy|vomit|nausea|loose\s+motion|diarrhea|rash|itch|allergy|allergic|sugar|glucose|diabetes|thyroid|tsh|bp|blood\s+pressure|report|lab|cbc|hemoglobin|platelet|scan|x-?ray|mri|prescription|doctor|clinic|hospital|side\s+effect|period|periods|cramp|cramps|dizzy|weak|swelling|infection|sore\s+throat|asthma|medicine\s+for|tablet\s+for)\b/i;

const EXPLICIT_HISTORY_REGEX =
  /\b(old\s+allergy|past\s+allergy|previous\s+allergy|old\s+report|previous\s+report|past\s+report|last\s+month|last\s+year|last\s+week|past\s+history|medical\s+history|my\s+history|earlier\s+report|old\s+note|past\s+note|what\s+happened\s+on|history\s+of|remember\s+my)\b/i;

const CHRONIC_CONDITION_REGEX =
  /\b(diabetes|diabetic|thyroid|hypothyroid|hyperthyroid|hypertension|high\s+bp|high\s+blood\s+pressure|asthma|pcos|pcod|migraine|epilepsy|heart\s+disease|kidney\s+disease|chronic)\b/i;

/**
 * Normalizes casual chat & voice-typing typos before intent matching.
 */
export function normalizeCasualText(raw: string): string {
  let s = String(raw ?? "")
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s?']/gu, " ")
    .replace(/\s+/g, " ")
    .trim();

  // Collapse repeated letters ("hiii" -> "hii", "heyyy" -> "hey")
  s = s.replace(/([a-z])\1{2,}/g, "$1$1");

  const wordMap: Record<string, string> = {
    hlo: "hello",
    helo: "hello",
    hii: "hi",
    hy: "hi",
    hay: "hey",
    hei: "hey",
    gm: "good morning",
    gn: "good night",
    gd: "good",
    mrng: "morning",
    morn: "morning",
    aftrn: "afternoon",
    evng: "evening",
    evg: "evening",
    nyt: "night",
    wat: "what",
    wht: "what",
    tym: "time",
    tme: "time",
    dt: "date",
    tdy: "today",
    r: "are",
    u: "you",
    ur: "your",
    hw: "how",
    tq: "thanks",
    thx: "thanks",
    tx: "thanks",
    tnx: "thanks",
    thanx: "thanks",
    oky: "okay",
    okk: "okay",
    k: "ok",
    pls: "please",
    plz: "please",
    nxt: "next",
    tab: "tablet",
    tabs: "tablets",
    meds: "medicines",
    med: "medicine",
  };

  s = s
    .split(" ")
    .map((w) => wordMap[w] ?? w)
    .join(" ")
    .replace(/\s+/g, " ")
    .trim();

  return s;
}

export function isExplicitHistoryQuery(rawMessage: string): boolean {
  return EXPLICIT_HISTORY_REGEX.test(String(rawMessage ?? ""));
}

/**
 * Classifies non-LLM instant routes BEFORE running 30+ Supabase queries.
 * Returns `null` when the message needs emergency handling or full health AI.
 */
export function classifyFastRoute(rawMessage: string): FastRouteMatch | null {
  const raw = String(rawMessage ?? "").trim();
  if (!raw) return null;

  // Emergencies always bypass fast casual routes.
  if (EMERGENCY_GUARD_REGEX.test(raw)) return null;

  const norm = normalizeCasualText(raw).replace(/\?/g, "").trim();
  if (!norm) return null;

  // 1a. Conversational alert resolution ("I already visited the doctor", "I'm better now", "mark alert resolved")
  if (
    /\b(?:already\s+(?:visited|saw|seen|consulted)\s+(?:the\s+)?doctor|visited\s+(?:a|the|my)\s+doctor\s+(?:already|today|yesterday)|(?:mark|clear|dismiss|resolve)\s+(?:the\s+|my\s+)?(?:risk\s+|hemoglobin\s+|sugar\s+|bp\s+)?alerts?|i\s*(?:am|'m)\s+better\s+now)\b/i.test(
      norm,
    )
  ) {
    const visited = /doctor/i.test(norm);
    return {
      route: "memory_resolved",
      resolvedKeyword: visited ? "doctor_visit" : "alert",
      resolvesAlert: true,
      visitedDoctor: visited,
    };
  }

  // 1b. Mark temporary condition/allergy or abnormal lab marker as resolved
  const resolvedMatch = norm.match(
    /\b(?:my\s+)?([a-z\s]{2,28}?)\s+(?:is|are|has|have)?\s*(?:gone|cured|resolved|cleared|better\s+now|normal\s+now|back\s+to\s+normal|fine\s+now|no\s+more|over\s+now|healed)\b|\bno\s+longer\s+have\s+([a-z\s]{2,24})\b/i,
  );
  if (resolvedMatch) {
    const candidate = (resolvedMatch[1] || resolvedMatch[2] || "").trim();
    const matched = candidate.match(
      /\b(allergy|allergic|cold|cough|fever|headache|pain|rash|acidity|throat|vomiting|diarrhea|weakness|flu|itching|hemoglobin|haemoglobin|hb|anemia|anaemia|sugar|glucose|diabetes|thyroid|tsh|bp|blood\s+pressure|platelet|platelets|cholesterol|vitamin)\b/i,
    );
    if (matched) {
      const kw = matched[1].toLowerCase();
      const isAlertMarker = /\b(hemoglobin|haemoglobin|hb|anemia|anaemia|sugar|glucose|diabetes|thyroid|tsh|bp|blood\s+pressure|platelet|platelets|cholesterol|vitamin)\b/i.test(kw);
      return {
        route: "memory_resolved",
        resolvedKeyword: kw === "allergic" ? "allergy" : (kw === "haemoglobin" || kw === "hb" ? "hemoglobin" : kw),
        resolvesAlert: isAlertMarker,
      };
    }
  }

  // 2. Live IST Time / Date queries (zero LLM needed)
  if (
    /^(?:what\s+(?:is\s+)?(?:the\s+)?time(?:\s+now)?|current\s+time|time\s+now|time\s+please|time|tell\s+me\s+(?:the\s+)?time|what\s+time\s+is\s+it|what\s+(?:is\s+)?today(?:'s)?\s+date|today(?:'s)?\s+date|current\s+date|what\s+date\s+is\s+(?:it|today)|what\s+day\s+is\s+(?:it|today)|samayam(?:\s+enti)?|time\s+enti|samay(?:\s+kya\s+hai)?|aaj\s+ki\s+tarikh|kya\s+time\s+hai)$/i.test(
      norm,
    )
  ) {
    return { route: "instant_time" };
  }

  // 3. Quick Today's Medicines Check
  if (
    /\b(?:my\s+medicines?\s+today|today(?:'s)?\s+medicines?|next\s+tablet|do\s+i\s+have\s+(?:a\s+|any\s+)?tablets?(?:\s+today|\s+tonight|\s+now)?|what\s+tablets?\s+(?:should|do)\s+i\s+take|any\s+medicines?\s+(?:today|tonight|left)|medicine\s+reminders?\s+today|today(?:'s)?\s+doses?)\b/i.test(
      norm,
    )
  ) {
    return { route: "today_medicines" };
  }

  // Do not treat "Hey I have fever" as a casual greeting.
  if (HEALTH_SIGNAL_GUARD_REGEX.test(raw)) return null;

  // 4. Greetings
  if (
    /^(?:hi|hey|hello|namaste|namaskaram|vanakkam|hola|good\s+morning|good\s+afternoon|good\s+evening|hey\s+careflow|hi\s+careflow|hello\s+careflow|hey\s+there|hi\s+there|hello\s+there)$/i.test(
      norm,
    )
  ) {
    return { route: "instant_greeting" };
  }

  // 5. Small talk
  if (
    /^(?:how\s+are\s+you(?:\s+doing)?|how\s+is\s+it\s+going|what(?:'s|s)?\s+up|wassup)$/i.test(
      norm,
    )
  ) {
    return { route: "instant_small_talk", smallTalkKind: "how_are_you" };
  }
  if (/^(?:thanks|thank\s+you(?:\s+so\s+much|\s+very\s+much)?|thankyou)$/i.test(norm)) {
    return { route: "instant_small_talk", smallTalkKind: "thanks" };
  }
  if (/^(?:good\s+night|sweet\s+dreams)$/i.test(norm)) {
    return { route: "instant_small_talk", smallTalkKind: "good_night" };
  }
  if (/^(?:bye|goodbye|see\s+you|take\s+care|tata)$/i.test(norm)) {
    return { route: "instant_small_talk", smallTalkKind: "bye" };
  }
  if (
    /^(?:who\s+are\s+you|what\s+are\s+you|what\s+can\s+you\s+do|help\s+me|what\s+do\s+you\s+do)$/i.test(
      norm,
    )
  ) {
    return { route: "instant_small_talk", smallTalkKind: "who_are_you" };
  }
  if (/^(?:ok|okay|fine|cool|nice|great|alright|got\s+it|understood|sure|yes|no)$/i.test(norm)) {
    return { route: "instant_small_talk", smallTalkKind: "ack" };
  }

  return null;
}

export function extractFirstName(rawFullName: unknown): string {
  const cleaned = String(rawFullName ?? "").trim();
  if (!cleaned) return "";
  return cleaned.split(/\s+/)[0] || "";
}

export function buildInstantGreetingReply(
  firstName: string,
  ist: IstDateParts,
  language: CareFlowLanguage,
): string {
  const namePart = firstName ? `, ${firstName}` : "";
  if (language === "te") {
    const teTime =
      ist.hour24 < 12
        ? "శుభోదయం"
        : ist.hour24 < 17
          ? "శుభ మధ్యాహ్నం"
          : "శుభ సాయంత్రం";
    return `${teTime}${namePart}! ఈరోజు మీరు ఎలా ఉన్నారు? మీ మందులు, రిపోర్ట్‌లు లేదా ఆరోగ్య ప్రశ్నలకు నేను సహాయం చేస్తాను.`;
  }
  if (language === "hi") {
    const hiTime =
      ist.hour24 < 12
        ? "सुप्रभात"
        : ist.hour24 < 17
          ? "नमस्कार"
          : "शुभ संध्या";
    return `${hiTime}${namePart}! आज आप कैसा महसूस कर रहे हैं? मैं आपकी दवाइयों, रिपोर्ट या सेहत से जुड़े सवालों में मदद कर सकता हूँ।`;
  }
  return `${ist.timeOfDayGreeting}${namePart}! How are you feeling today? I can help with your medicines, reports, or health questions.`;
}

export function buildInstantSmallTalkReply(
  kind: SmallTalkKind,
  firstName: string,
  language: CareFlowLanguage,
): string {
  const nameSuffix = firstName ? `, ${firstName}` : "";
  if (language === "te") {
    switch (kind) {
      case "how_are_you":
        return `నేను బాగున్నాను${nameSuffix}! ఈరోజు మీ ఆరోగ్యం ఎలా ఉంది? ఏదైనా సహాయం కావాలంటే అడగండి.`;
      case "thanks":
        return `మీకు స్వాగతం${nameSuffix}! ఎప్పుడైనా సహాయం కావాలంటే నన్ను అడగండి.`;
      case "good_night":
        return `శుభ రాత్రి${nameSuffix}! బాగా విశ్రాంతి తీసుకోండి.`;
      case "bye":
        return `మళ్ళీ కలుద్దాం${nameSuffix}! మీ ఆరోగ్యాన్ని జాగ్రత్తగా చూసుకోండి.`;
      case "who_are_you":
        return "నేను CareFlow AI. మీ మందుల టైమింగ్, ల్యాబ్ రిపోర్ట్‌ల అర్థం, సాధారణ ఆరోగ్య ప్రశ్నలు మరియు దగ్గరలోని క్లినిక్ వివరాలు సులభంగా చెబుతాను.";
      default:
        return "సరే! ఇంకా ఏదైనా ఆరోగ్య ప్రశ్న లేదా రిపోర్ట్ సహాయం కావాలంటే చెప్పండి.";
    }
  }
  if (language === "hi") {
    switch (kind) {
      case "how_are_you":
        return `मैं ठीक हूँ${nameSuffix}! आज आप कैसा महसूस कर रहे हैं? कोई सवाल हो तो पूछिए।`;
      case "thanks":
        return `आपका स्वागत है${nameSuffix}! जब भी मदद चाहिए, पूछ सकते हैं।`;
      case "good_night":
        return `शुभ रात्रि${nameSuffix}! अच्छे से आराम कीजिए।`;
      case "bye":
        return `फिर मिलेंगे${nameSuffix}! अपनी सेहत का ध्यान रखें।`;
      case "who_are_you":
        return "मैं CareFlow AI हूँ। मैं आपकी आज की दवाइयाँ, लैब रिपोर्ट का आसान मतलब, सेहत से जुड़े सवाल और नज़दीकी क्लिनिक बताने में मदद करता हूँ।";
      default:
        return "ठीक है! अगर कोई और सवाल हो तो बेझिझक पूछिए।";
    }
  }
  switch (kind) {
    case "how_are_you":
      return `I am doing well${nameSuffix}! How are you feeling today? Ask me anything about your health, medicines, or reports.`;
    case "thanks":
      return `You are welcome${nameSuffix}! I am here anytime you need help.`;
    case "good_night":
      return `Good night${nameSuffix}! Sleep well and have a healthy day tomorrow.`;
    case "bye":
      return `Take care${nameSuffix}! Come back anytime you have a question.`;
    case "who_are_you":
      return "I am CareFlow AI. I can explain your lab reports in simple words, check today's medicines, tell you the time, or help find a nearby clinic.";
    default:
      return "Got it! Let me know whenever you want to check your medicines, reports, or a health question.";
  }
}

export function buildInstantTimeReply(
  ist: IstDateParts,
  language: CareFlowLanguage,
): string {
  if (language === "te") {
    return `ఇప్పుడు సమయం **${ist.formattedTime12} (IST)**, తేదీ **${ist.formattedFullDate}**.`;
  }
  if (language === "hi") {
    return `अभी समय **${ist.formattedTime12} (IST)** है, तारीख **${ist.formattedFullDate}**।`;
  }
  return `It is **${ist.formattedTime12} (IST)** on **${ist.formattedFullDate}**.`;
}

export function buildAiErrorReply(language: CareFlowLanguage): string {
  if (language === "te") {
    return "క్షమించండి, CareFlow AI ఇప్పుడు కనెక్ట్ కాలేకపోతోంది. దయచేసి కొద్దిసేపట్లో **Retry** నొక్కండి.";
  }
  if (language === "hi") {
    return "माफ़ कीजिए, CareFlow AI अभी कनेक्ट नहीं हो पा रहा है। कृपया थोड़ी देर में **Retry** दबाएँ।";
  }
  return "Sorry, CareFlow AI could not connect right now. Please tap **Retry** in a moment.";
}

export function buildTodayMedicinesReply(params: {
  reminders: Array<Record<string, unknown>>;
  doseLogs: Array<Record<string, unknown>>;
  ist: IstDateParts;
  language: CareFlowLanguage;
}): string {
  const { reminders, doseLogs, ist, language } = params;
  const active: Array<Record<string, unknown>> = [];
  const completed: Array<Record<string, unknown>> = [];

  for (const r of reminders) {
    const endDate = r.end_date ? String(r.end_date).slice(0, 10) : "";
    const ended = endDate.length === 10 && endDate < ist.istDateStr;
    if (r.is_active !== false && !ended) {
      active.push(r);
    } else {
      completed.push(r);
    }
  }

  let taken = 0;
  let pending = 0;
  let missed = 0;
  for (const l of doseLogs) {
    const st = String(l.status ?? "").toLowerCase();
    if (st === "taken") taken++;
    else if (st === "missed" || st === "not_taken" || st === "skipped") missed++;
    else if (st !== "cancelled") pending++;
  }

  if (active.length === 0) {
    if (language === "te") {
      return `ఈరోజు (${ist.istDateStr}) యాక్టివ్ మందుల రిమైండర్లు ఏవీ లేవు.${completed.length > 0 ? ` (${completed.length} పూర్తయిన కోర్సులు ఉన్నాయి.)` : ""}`;
    }
    if (language === "hi") {
      return `आज (${ist.istDateStr}) कोई सक्रिय दवा रिमाइंडर नहीं है।${completed.length > 0 ? ` (${completed.length} पुराने कोर्स पूरे हो चुके हैं।)` : ""}`;
    }
    return `You have no active medicine reminders for today (${ist.formattedFullDate}).${completed.length > 0 ? ` (${completed.length} past course${completed.length === 1 ? "" : "s"} completed.)` : ""}`;
  }

  const lines = active.slice(0, 6).map((r, i) => {
    const name = String(r.medicine_name ?? "Medicine").trim();
    const dosage = String(r.dosage ?? "").trim();
    const meal = String(r.meal_instruction ?? "").trim();
    const times = Array.isArray(r.reminder_times)
      ? r.reminder_times.map((t) => String(t)).join(", ")
      : "";
    const meta = [dosage, meal, times ? `at ${times}` : ""].filter(Boolean).join(" • ");
    return `${i + 1}. **${name}**${meta ? ` — ${meta}` : ""}`;
  });

  const doseSummary =
    taken + pending + missed > 0
      ? `\n\nToday's doses: **${taken} taken**, **${pending} pending**${missed > 0 ? `, **${missed} missed**` : ""}.`
      : "";

  const completedNote =
    completed.length > 0
      ? `\nCompleted courses (not due today): ${completed.length}.`
      : "";

  if (language === "te") {
    return `ఈరోజు (${ist.istDateStr}) మీ యాక్టివ్ మందులు:\n${lines.join("\n")}${doseSummary}${completedNote}`;
  }
  if (language === "hi") {
    return `आज (${ist.istDateStr}) की आपकी सक्रिय दवाइयाँ:\n${lines.join("\n")}${doseSummary}${completedNote}`;
  }
  return `Here are your active medicines for today (${ist.formattedFullDate}):\n${lines.join("\n")}${doseSummary}${completedNote}`;
}

export interface FreshMemoryResult {
  fresh: Array<Record<string, unknown>>;
  staleExcludedCount: number;
  datedHistoryNotes: string[];
}

function formatShortDate(isoDate: string): string {
  const m = isoDate.match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (!m) return isoDate;
  const monthNames = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ];
  const monthIdx = Math.max(0, Math.min(11, Number(m[2]) - 1));
  return `${Number(m[3])} ${monthNames[monthIdx]} ${m[1]}`;
}

/**
 * 14/30-day freshness guard:
 * - Ongoing/chronic conditions stay active.
 * - Temporary symptoms (cold/fever/cough/etc.) older than 14 days and non-chronic
 *   one-off notes/allergies older than 30 days are NOT proactively surfaced unless
 *   the user explicitly asks about past history OR mentions that same term.
 */
export function filterFreshMemories(
  rows: Array<Record<string, unknown>>,
  params: {
    userMessage: string;
    explicitHistory: boolean;
    now?: Date;
  },
): FreshMemoryResult {
  const { userMessage, explicitHistory, now = new Date() } = params;
  const msgLower = String(userMessage ?? "").toLowerCase();
  const nowMs = now.getTime();
  const fresh: Array<Record<string, unknown>> = [];
  const datedHistoryNotes: string[] = [];
  let staleExcludedCount = 0;

  for (const row of rows) {
    if (row.is_active === false) continue;

    const category = String(row.category ?? "personal").toLowerCase();
    const label = String(row.condition_label ?? row.fact_value ?? "").trim();
    const key = String(row.condition_key ?? row.fact_key ?? "").toLowerCase();
    const textCombined = `${label} ${key}`.toLowerCase();
    const rawUpdated = String(
      row.last_updated_at ?? row.updated_at ?? row.created_at ?? "",
    );
    const updatedMs = rawUpdated ? Date.parse(rawUpdated) : NaN;
    const daysAgo = Number.isFinite(updatedMs)
      ? Math.max(0, Math.floor((nowMs - updatedMs) / (1000 * 60 * 60 * 24)))
      : 0;
    const savedIso = Number.isFinite(updatedMs)
      ? new Date(updatedMs + 5.5 * 60 * 60 * 1000).toISOString().slice(0, 10)
      : "";

    const isChronic = CHRONIC_CONDITION_REGEX.test(textCombined);
    const isAcuteSymptom =
      category === "symptom" || key.startsWith("recent_") ||
      /\b(cold|fever|cough|headache|throat|vomit|diarrhea|acidity|rash)\b/i.test(
        textCombined,
      );
    const isReportFinding =
      category === "report_finding" || key.startsWith("report_");
    const maxFreshDays = isChronic
      ? 36500
      : isAcuteSymptom
        ? 14
        : isReportFinding
          ? 30
          : 30;

    const words = label
      .toLowerCase()
      .split(/[^a-z0-9]+/)
      .filter((w) => w.length >= 4);
    const userMentionsSameItem = words.some((w) => msgLower.includes(w));

    const isStale = daysAgo > maxFreshDays;
    if (!isStale) {
      fresh.push(row);
      continue;
    }

    if (explicitHistory || userMentionsSameItem) {
      const dateDisplay = savedIso ? formatShortDate(savedIso) : "earlier";
      datedHistoryNotes.push(
        `From your note on ${dateDisplay} (${daysAgo} days ago): ${label}. Is this still active or resolved?`,
      );
      fresh.push({
        ...row,
        _saved_date: savedIso,
        _days_ago: daysAgo,
        _needs_active_check: true,
      });
    } else {
      staleExcludedCount++;
    }
  }

  return { fresh, staleExcludedCount, datedHistoryNotes };
}
