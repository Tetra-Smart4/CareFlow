// ============================================================================
// CAREFLOW SHARED FCM HTTP v1 HELPER
// Zero-cost RS256 Web Crypto OAuth2 token exchange (in-isolate cache) +
// visible notification push & data-only silent sync push.
// Reads credentials strictly from Supabase secret FIREBASE_SERVICE_ACCOUNT_JSON.
// ============================================================================

export interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

export interface FcmSendResult {
  success: boolean;
  messageId?: string;
  isInvalidToken?: boolean;
  error?: string;
}

export type CareFlowChannelId =
  | "medicine_reminders"
  | "appointments_queue"
  | "reports_records"
  | "clinic_updates";

let cachedAccessToken: { token: string; expiresAt: number } | null = null;

function pemToDer(pem: string): Uint8Array {
  const clean = pem
    .replace(/-----BEGIN[ A-Z0-9_-]+-----/g, "")
    .replace(/-----END[ A-Z0-9_-]+-----/g, "")
    .replace(/[\r\n\s]/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function base64UrlEncode(data: Uint8Array | string): string {
  const bytes = typeof data === "string"
    ? new TextEncoder().encode(data)
    : data;
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

export type ServiceAccountErrorReason =
  | "env_missing"
  | "json_parse_error"
  | "missing_project_id"
  | "missing_client_email"
  | "missing_private_key"
  | "bad_pem_header";

export type ServiceAccountLoadResult =
  | { account: ServiceAccount; source: "json" | "b64" }
  | { account: null; reason: ServiceAccountErrorReason };

function stripWrappingQuotes(value: string): string {
  let out = value.trim();
  while (
    out.length >= 2 &&
    ((out.startsWith('"') && out.endsWith('"')) ||
      (out.startsWith("'") && out.endsWith("'")))
  ) {
    out = out.slice(1, -1).trim();
  }
  return out;
}

function decodeBase64Utf8(b64: string): string {
  const clean = b64.replace(/\s+/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return new TextDecoder().decode(bytes);
}

function parseCandidateJson(raw: string): Record<string, unknown> | null {
  const attempts: string[] = [];
  const trimmed = stripWrappingQuotes(raw);
  if (!trimmed) return null;

  attempts.push(trimmed);
  if (trimmed.includes('\\"')) {
    attempts.push(trimmed.replace(/\\"/g, '"'));
  }

  for (const candidate of attempts) {
    if (candidate.startsWith("{")) {
      try {
        const parsed = JSON.parse(candidate);
        if (parsed && typeof parsed === "object") {
          return parsed as Record<string, unknown>;
        }
      } catch {
        // try next fallback
      }
    }
  }

  try {
    const decoded = stripWrappingQuotes(decodeBase64Utf8(trimmed));
    if (decoded.startsWith("{")) {
      const parsed = JSON.parse(decoded);
      if (parsed && typeof parsed === "object") {
        return parsed as Record<string, unknown>;
      }
    }
  } catch {
    // invalid base64 or JSON
  }

  return null;
}

function validateServiceAccountObject(
  parsed: Record<string, unknown>,
  source: "json" | "b64",
): ServiceAccountLoadResult {
  const projectId =
    typeof parsed.project_id === "string" ? parsed.project_id.trim() : "";
  const clientEmail =
    typeof parsed.client_email === "string" ? parsed.client_email.trim() : "";
  const rawPrivateKey =
    typeof parsed.private_key === "string" ? parsed.private_key : "";

  if (!projectId) return { account: null, reason: "missing_project_id" };
  if (!clientEmail) return { account: null, reason: "missing_client_email" };
  if (!rawPrivateKey.trim()) {
    return { account: null, reason: "missing_private_key" };
  }

  const normalizedKey = rawPrivateKey
    .replace(/\\r\\n/g, "\n")
    .replace(/\\n/g, "\n")
    .replace(/\r\n/g, "\n")
    .trim();

  if (
    !normalizedKey.includes("-----BEGIN") ||
    !normalizedKey.includes("PRIVATE KEY-----") ||
    !normalizedKey.includes("-----END")
  ) {
    return { account: null, reason: "bad_pem_header" };
  }

  return {
    account: {
      project_id: projectId,
      client_email: clientEmail,
      private_key: normalizedKey,
    },
    source,
  };
}

export function loadServiceAccountFromEnv(): ServiceAccountLoadResult {
  const rawJson = (Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") ?? "").trim();
  const rawB64 = (Deno.env.get("FIREBASE_SERVICE_ACCOUNT_B64") ?? "").trim();

  let fallbackReason: ServiceAccountErrorReason = "env_missing";

  if (rawJson) {
    const parsedJson = parseCandidateJson(rawJson);
    if (parsedJson) {
      const checked = validateServiceAccountObject(parsedJson, "json");
      if (checked.account) return checked;
      fallbackReason = checked.reason;
    } else {
      fallbackReason = "json_parse_error";
    }
  }

  if (rawB64) {
    try {
      const decoded = decodeBase64Utf8(stripWrappingQuotes(rawB64));
      const parsedB64 = JSON.parse(decoded);
      if (parsedB64 && typeof parsedB64 === "object") {
        const checked = validateServiceAccountObject(
          parsedB64 as Record<string, unknown>,
          "b64",
        );
        if (checked.account) return checked;
        return checked;
      }
      return { account: null, reason: "json_parse_error" };
    } catch {
      return { account: null, reason: "json_parse_error" };
    }
  }

  return { account: null, reason: fallbackReason };
}

export function parseServiceAccount(raw: string): ServiceAccount | null {
  const parsed = parseCandidateJson(raw);
  if (!parsed) return null;
  const validated = validateServiceAccountObject(parsed, "json");
  return validated.account;
}

export async function getGoogleOAuth2AccessToken(
  serviceAccount: ServiceAccount,
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAccessToken && cachedAccessToken.expiresAt > now + 300) {
    return cachedAccessToken.token;
  }

  const normalizedPem = serviceAccount.private_key
    .replace(/\\n/g, "\n")
    .trim();
  const der = pemToDer(normalizedPem);

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );

  const header = { alg: "RS256", typ: "JWT" };
  const claims = {
    iss: serviceAccount.client_email,
    sub: serviceAccount.client_email,
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  };

  const unsignedJwt =
    `${base64UrlEncode(JSON.stringify(header))}.${base64UrlEncode(JSON.stringify(claims))}`;
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    new TextEncoder().encode(unsignedJwt),
  );
  const signedJwt =
    `${unsignedJwt}.${base64UrlEncode(new Uint8Array(signature))}`;

  const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body:
      `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${signedJwt}`,
  });

  if (!tokenRes.ok) {
    const errText = await tokenRes.text();
    throw new Error(
      `OAuth2 token exchange failed (${tokenRes.status}): ${errText}`,
    );
  }

  const json = await tokenRes.json();
  const accessToken = String(json.access_token || "");
  const expiresIn = Number(json.expires_in || 3600);
  if (!accessToken) {
    throw new Error("OAuth2 response did not include access_token");
  }

  cachedAccessToken = { token: accessToken, expiresAt: now + expiresIn };
  return accessToken;
}

function stringifyData(
  data: Record<string, unknown>,
): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(data)) {
    if (v === undefined || v === null) continue;
    out[k] = typeof v === "string" ? v : String(v);
  }
  return out;
}

function ensureUnder4Kb(payloadObj: Record<string, unknown>): string {
  const encoded = JSON.stringify(payloadObj);
  if (new TextEncoder().encode(encoded).byteLength <= 3900) {
    return encoded;
  }
  // Safely drop optional extra fields if payload ever approaches 4KB
  const msg = (payloadObj.message ?? {}) as Record<string, unknown>;
  const data = (msg.data ?? {}) as Record<string, string>;
  const minimalData: Record<string, string> = {};
  for (const key of [
    "click_action",
    "notification_id",
    "type",
    "category",
    "channel_id",
    "target_screen",
    "target_id",
    "route",
    "action",
    "clinic_id",
    "dependent_patient_id",
  ]) {
    if (data[key]) minimalData[key] = data[key];
  }
  msg.data = minimalData;
  return JSON.stringify({ message: msg });
}

export function resolveChannelForCategory(category: string): CareFlowChannelId {
  switch (category) {
    case "medicine_reminders":
      return "medicine_reminders";
    case "appointments_queue":
      return "appointments_queue";
    case "reports_records":
      return "reports_records";
    case "security_alerts":
      return "medicine_reminders"; // High-priority bypass-quiet channel
    case "clinic_updates":
    default:
      return "clinic_updates";
  }
}

export async function sendFcmVisiblePush({
  projectId,
  accessToken,
  fcmToken,
  title,
  body,
  channelId = "medicine_reminders",
  data = {},
  highPriority = true,
}: {
  projectId: string;
  accessToken: string;
  fcmToken: string;
  title: string;
  body: string;
  channelId?: CareFlowChannelId;
  data?: Record<string, unknown>;
  highPriority?: boolean;
}): Promise<FcmSendResult> {
  const endpoint =
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

  const payload: Record<string, unknown> = {
    message: {
      token: fcmToken,
      notification: {
        title: title.slice(0, 120),
        body: body.slice(0, 300),
      },
      data: {
        click_action: "FLUTTER_NOTIFICATION_CLICK",
        channel_id: channelId,
        ...stringifyData(data),
      },
      android: {
        priority: highPriority ? "HIGH" : "NORMAL",
        notification: {
          channel_id: channelId,
          sound: "default",
          default_sound: true,
          default_vibrate_timings: true,
          notification_priority: channelId === "medicine_reminders"
            ? "PRIORITY_MAX"
            : channelId === "clinic_updates"
              ? "PRIORITY_DEFAULT"
              : "PRIORITY_HIGH",
          visibility: "PRIVATE",
        },
      },
    },
  };

  const res = await fetch(endpoint, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: ensureUnder4Kb(payload),
  });

  if (res.ok) {
    const json = await res.json().catch(() => ({}));
    const rawName = String(json?.name || "");
    return { success: true, messageId: rawName.split("/").pop() || "sent" };
  }

  return parseFcmError(res);
}

export async function sendFcmSilentDataPush({
  projectId,
  accessToken,
  fcmToken,
  data,
}: {
  projectId: string;
  accessToken: string;
  fcmToken: string;
  data: Record<string, unknown>;
}): Promise<FcmSendResult> {
  const endpoint =
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

  const payload: Record<string, unknown> = {
    message: {
      token: fcmToken,
      data: stringifyData(data),
      android: {
        priority: "HIGH",
      },
    },
  };

  const res = await fetch(endpoint, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: ensureUnder4Kb(payload),
  });

  if (res.ok) {
    const json = await res.json().catch(() => ({}));
    const rawName = String(json?.name || "");
    return { success: true, messageId: rawName.split("/").pop() || "sent" };
  }

  return parseFcmError(res);
}

async function parseFcmError(res: Response): Promise<FcmSendResult> {
  const errJson = await res.json().catch(() => ({}));
  const errCode =
    errJson?.error?.details?.[0]?.errorCode ||
    errJson?.error?.status ||
    String(res.status);
  const errMsg = String(errJson?.error?.message || res.statusText);
  const isInvalidToken =
    res.status === 404 ||
    errCode === "UNREGISTERED" ||
    errCode === "NOT_FOUND" ||
    errCode === "INVALID_ARGUMENT" ||
    errMsg.toLowerCase().includes("not a valid fcm registration token") ||
    errMsg.toLowerCase().includes("registration token is not registered");

  return {
    success: false,
    isInvalidToken,
    error: `FCM [${errCode}]: ${errMsg}`,
  };
}
