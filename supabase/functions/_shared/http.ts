// Shared helpers for admin-only Edge Functions.

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

export function fail(message: string, status = 400): Response {
  return json({ error: message }, status);
}

export function serviceClient(): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) {
    throw new Error("Server is not configured.");
  }
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

export function anonClient(authHeader: string): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !key) {
    throw new Error("Server is not configured.");
  }
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { headers: { Authorization: authHeader } },
  });
}

export type AdminCaller = { id: string; email: string };

// Returns the caller when the request comes from an active admin.
// Returns a Response on failure (401 or 403).
export async function requireAdmin(
  req: Request,
): Promise<{ caller: AdminCaller } | { error: Response }> {
  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) {
    return { error: fail("You must be signed in.", 401) };
  }

  const userClient = anonClient(authHeader);
  const { data, error } = await userClient.auth.getUser();
  if (error || !data.user) {
    return { error: fail("Your session has expired. Sign in again.", 401) };
  }

  const admin = serviceClient();
  const { data: profile, error: profileError } = await admin
    .from("profiles")
    .select("id, email, role, is_active")
    .eq("id", data.user.id)
    .maybeSingle();

  if (profileError) {
    return { error: fail("Could not check your account.", 500) };
  }
  if (!profile || profile.role !== "admin" || !profile.is_active) {
    return { error: fail("Only an active admin can do this.", 403) };
  }

  return { caller: { id: profile.id, email: profile.email } };
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function isValidEmail(value: unknown): value is string {
  return typeof value === "string" && value.trim().length <= 254 &&
    EMAIL_RE.test(value.trim());
}

export function isValidPassword(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8 && value.length <= 72;
}

export function isNonEmptyName(value: unknown): value is string {
  return typeof value === "string" &&
    value.trim().length >= 1 && value.trim().length <= 120;
}

export function isUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
}

export function isBool(value: unknown): value is boolean {
  return typeof value === "boolean";
}

export async function readJson(req: Request): Promise<Record<string, unknown> | null> {
  try {
    const body = await req.json();
    if (body && typeof body === "object" && !Array.isArray(body)) {
      return body as Record<string, unknown>;
    }
    return null;
  } catch (_) {
    return null;
  }
}
