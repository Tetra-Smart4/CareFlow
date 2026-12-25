import { createClient } from "supabase";
import {
  last10Digits,
  looksLikeEmail,
  looksLikePhone,
  normalizePhoneIn,
} from "../_shared/phone.ts";

// ============================================================================
// CAREFLOW EDGE FUNCTION: careflow-auth-login
// Public Instagram-style login endpoint (zero SMS cost, no JWT required).
// Accepts { identifier, password } where identifier is an email or phone number.
//
// Security invariants:
//   - Strict CORS allowlist (never echoes arbitrary origins or wildcard *).
//   - Looks up profiles.email strictly server-side using SUPABASE_SERVICE_ROLE_KEY.
//   - Performs signInWithPassword using the anon/publishable client.
//   - Returns a generic 401 message on ANY failure so account existence/emails
//     are never leaked.
//   - Never logs passwords, tokens, service keys, or resolved emails.
// ============================================================================

const GENERIC_LOGIN_ERROR = "Invalid email/phone number or password.";

function buildCorsHeaders(req: Request): Record<string, string> | null {
  const origin = (req.headers.get("Origin") ?? "").trim();
  const baseHeaders: Record<string, string> = {
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Content-Type": "application/json",
    "Vary": "Origin",
  };

  // Native Android/iOS/desktop clients omit Origin header
  if (!origin) {
    return baseHeaders;
  }

  const configured = (Deno.env.get("ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((o) => o.trim().toLowerCase())
    .filter(Boolean);

  let parsed: URL | null = null;
  try {
    parsed = new URL(origin);
  } catch {
    return null;
  }

  const lowerOrigin = origin.toLowerCase();
  const isLocalDev =
    (parsed.protocol === "http:" || parsed.protocol === "https:") &&
    (parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1");
  const isCareFlowVercel =
    parsed.protocol === "https:" &&
    /^careflow(?:-[a-z0-9-]+)?\.vercel\.app$/i.test(parsed.hostname);
  const isExplicitlyAllowed = configured.includes(lowerOrigin);

  if (isLocalDev || isCareFlowVercel || isExplicitlyAllowed) {
    return {
      ...baseHeaders,
      "Access-Control-Allow-Origin": origin,
    };
  }

  return null;
}

function jsonResponse(
  body: Record<string, unknown>,
  status: number,
  corsHeaders: Record<string, string>,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: corsHeaders,
  });
}

Deno.serve(async (req: Request) => {
  const corsHeaders = buildCorsHeaders(req);
  if (!corsHeaders) {
    return new Response(JSON.stringify({ error: "Origin not allowed." }), {
      status: 403,
      headers: { "Content-Type": "application/json", "Vary": "Origin" },
    });
  }

  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Only POST requests are allowed." }, 405, corsHeaders);
  }

  try {
    const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").trim();
    const serviceRoleKey = (Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "").trim();
    const anonKey = (
      Deno.env.get("SUPABASE_ANON_KEY") ??
      Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ??
      ""
    ).trim();

    if (!supabaseUrl || !serviceRoleKey || !anonKey) {
      return jsonResponse(
        { error: "Authentication service is temporarily unavailable." },
        500,
        corsHeaders,
      );
    }

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      body = parsed && typeof parsed === "object"
        ? parsed as Record<string, unknown>
        : {};
    } catch {
      return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 400, corsHeaders);
    }

    const rawIdentifier = String(body.identifier ?? "").trim();
    const password = typeof body.password === "string" ? body.password : "";

    if (!rawIdentifier || !password) {
      return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
    }

    let resolvedEmail: string | null = null;

    if (rawIdentifier.includes("@")) {
      if (!looksLikeEmail(rawIdentifier)) {
        return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
      }
      resolvedEmail = rawIdentifier.toLowerCase();
    } else if (looksLikePhone(rawIdentifier)) {
      const normalizedPhone = normalizePhoneIn(rawIdentifier);
      if (!normalizedPhone) {
        return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
      }

      const adminClient = createClient(supabaseUrl, serviceRoleKey, {
        auth: {
          autoRefreshToken: false,
          persistSession: false,
        },
      });

      // Primary exact match on canonical phone_normalized
      const { data: exactMatches } = await adminClient
        .from("profiles")
        .select("id, email, phone, phone_normalized")
        .eq("phone_normalized", normalizedPhone)
        .limit(2);

      let matchedRows = (exactMatches ?? []).filter(
        (r) => typeof r.email === "string" && r.email.trim().length > 0,
      );

      // Fallback for older rows not yet backfilled to phone_normalized
      if (matchedRows.length === 0) {
        const last10 = last10Digits(normalizedPhone);
        if (last10.length === 10) {
          const { data: fallbackRows } = await adminClient
            .from("profiles")
            .select("id, email, phone, phone_normalized")
            .ilike("phone", `%${last10}`)
            .limit(10);

          matchedRows = (fallbackRows ?? []).filter((r) => {
            const candidate = normalizePhoneIn(
              String(r.phone_normalized ?? r.phone ?? ""),
            );
            return (
              candidate === normalizedPhone &&
              typeof r.email === "string" &&
              r.email.trim().length > 0
            );
          });
        }
      }

      // Reject missing or ambiguous phone matches with generic 401
      if (matchedRows.length !== 1) {
        return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
      }

      resolvedEmail = String(matchedRows[0].email).trim().toLowerCase();
    } else {
      return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
    }

    // Authenticate with anon/publishable client (never return admin credentials)
    const authClient = createClient(supabaseUrl, anonKey, {
      auth: {
        autoRefreshToken: false,
        persistSession: false,
      },
    });

    const { data: authData, error: authErr } =
      await authClient.auth.signInWithPassword({
        email: resolvedEmail,
        password,
      });

    if (authErr || !authData.session || !authData.user) {
      return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
    }

    return jsonResponse(
      {
        access_token: authData.session.access_token,
        refresh_token: authData.session.refresh_token,
        token_type: authData.session.token_type,
        expires_in: authData.session.expires_in,
        expires_at: authData.session.expires_at,
        user: authData.user,
      },
      200,
      corsHeaders,
    );
  } catch {
    return jsonResponse({ error: GENERIC_LOGIN_ERROR }, 401, corsHeaders);
  }
});
