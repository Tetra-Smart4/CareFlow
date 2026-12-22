// ============================================================================
// CAREFLOW SHARED INTERNAL AUTH HELPER
// Verifies privileged Edge Function callers (pg_cron, DB webhooks, internal
// Edge-to-Edge calls) without accepting anon or patient/doctor user JWTs.
//
// Accepts:
//   1. x-cron-secret or Authorization: Bearer matching CRON_SECRET (constant-time)
//   2. x-webhook-secret matching WEBHOOK_SECRET (constant-time, when enabled)
//   3. Authorization: Bearer or apikey matching SUPABASE_SERVICE_ROLE_KEY or
//      keys in SUPABASE_SECRET_KEYS (constant-time)
//   4. Legacy service_role JWT authoritatively verified against GoTrue
//      /auth/v1/admin/users (rejects forged, expired, anon & user JWTs).
//
// Never logs or prints secret values.
// ============================================================================

const encoder = new TextEncoder();
const verifiedJwtHashCache = new Map<string, number>();

async function sha256Bytes(value: string): Promise<Uint8Array> {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(value));
  return new Uint8Array(digest);
}

async function sha256Hex(value: string): Promise<string> {
  const bytes = await sha256Bytes(value);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export async function constantTimeEqual(a: string, b: string): Promise<boolean> {
  if (!a || !b) return false;
  // Hash both sides to fixed 32 bytes so comparison avoids length leakage
  const [ha, hb] = await Promise.all([sha256Bytes(a), sha256Bytes(b)]);
  let diff = 0;
  for (let i = 0; i < ha.length; i++) {
    diff |= ha[i] ^ hb[i];
  }
  return diff === 0;
}

function extractSecretKeyValues(raw: string): string[] {
  const trimmed = raw.trim();
  if (!trimmed) return [];
  const out: string[] = [];
  if (trimmed.startsWith("[") || trimmed.startsWith("{")) {
    try {
      const parsed = JSON.parse(trimmed);
      if (Array.isArray(parsed)) {
        for (const item of parsed) {
          if (typeof item === "string" && item.trim()) out.push(item.trim());
          else if (item && typeof item === "object" && typeof item.key === "string") {
            out.push(item.key.trim());
          }
        }
      } else if (parsed && typeof parsed === "object") {
        for (const v of Object.values(parsed as Record<string, unknown>)) {
          if (typeof v === "string" && v.trim()) out.push(v.trim());
        }
      }
      return out.filter(Boolean);
    } catch {
      return [];
    }
  }
  return trimmed
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);
}

function decodeJwtPayloadForPrefilter(
  token: string,
): { role?: unknown; exp?: unknown } | null {
  const parts = token.split(".");
  if (parts.length !== 3 || !parts[0] || !parts[1] || !parts[2]) return null;
  try {
    const b64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const padded = b64 + "=".repeat((4 - (b64.length % 4)) % 4);
    const json = JSON.parse(atob(padded));
    if (json && typeof json === "object") {
      return json as { role?: unknown; exp?: unknown };
    }
    return null;
  } catch {
    return null;
  }
}

async function verifyLegacyServiceRoleJwt(
  token: string,
  supabaseUrl: string,
): Promise<boolean> {
  const payload = decodeJwtPayloadForPrefilter(token);
  if (!payload || payload.role !== "service_role") {
    return false;
  }

  const nowSec = Math.floor(Date.now() / 1000);
  const expSec = typeof payload.exp === "number" ? payload.exp : nowSec + 300;
  if (expSec <= nowSec) {
    return false;
  }

  const hash = await sha256Hex(token);
  const cachedUntil = verifiedJwtHashCache.get(hash);
  if (cachedUntil && cachedUntil > nowSec) {
    return true;
  }

  // Authoritatively verify signature & admin/service_role privilege via GoTrue
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 5000);
  try {
    const res = await fetch(
      `${supabaseUrl.replace(/\/+$/, "")}/auth/v1/admin/users?page=1&per_page=1`,
      {
        method: "GET",
        headers: {
          Authorization: `Bearer ${token}`,
          apikey: token,
        },
        signal: controller.signal,
      },
    );
    if (res.status === 200) {
      verifiedJwtHashCache.set(hash, Math.min(expSec, nowSec + 300));
      return true;
    }
    return false;
  } catch {
    return false;
  } finally {
    clearTimeout(timeout);
  }
}

export async function isAuthorizedInternalRequest(
  req: Request,
  options: {
    supabaseUrl: string;
    supabaseServiceKey: string;
    cronSecret?: string;
    webhookSecret?: string;
    allowWebhookSecret?: boolean;
  },
): Promise<boolean> {
  const authHeader = req.headers.get("Authorization") ?? "";
  const bearerToken = authHeader.replace(/^Bearer\s+/i, "").trim();
  const apiKeyHeader = (req.headers.get("apikey") ?? "").trim();
  const cronHeader = (req.headers.get("x-cron-secret") ?? "").trim();
  const hookHeader = (req.headers.get("x-webhook-secret") ?? "").trim();

  const cronSecret = (options.cronSecret ?? "").trim();
  if (cronSecret.length > 0) {
    if (
      (await constantTimeEqual(cronHeader, cronSecret)) ||
      (await constantTimeEqual(bearerToken, cronSecret))
    ) {
      return true;
    }
  }

  const webhookSecret = (options.webhookSecret ?? "").trim();
  if (options.allowWebhookSecret && webhookSecret.length > 0) {
    if (await constantTimeEqual(hookHeader, webhookSecret)) {
      return true;
    }
  }

  const secretCandidates = new Set<string>();
  if (options.supabaseServiceKey.trim()) {
    secretCandidates.add(options.supabaseServiceKey.trim());
  }
  const extraSecretKeys = Deno.env.get("SUPABASE_SECRET_KEYS") ?? "";
  for (const key of extractSecretKeyValues(extraSecretKeys)) {
    secretCandidates.add(key);
  }

  for (const secretKey of secretCandidates) {
    if (
      (await constantTimeEqual(bearerToken, secretKey)) ||
      (await constantTimeEqual(apiKeyHeader, secretKey))
    ) {
      return true;
    }
  }

  // Fallback for legacy service_role JWTs when runtime SUPABASE_SERVICE_ROLE_KEY
  // is rotated/formatted as sb_secret_...
  const jwtCandidates = [bearerToken, apiKeyHeader].filter(
    (t) => t.startsWith("eyJ") && t.split(".").length === 3,
  );
  for (const jwt of jwtCandidates) {
    if (await verifyLegacyServiceRoleJwt(jwt, options.supabaseUrl)) {
      return true;
    }
  }

  return false;
}
