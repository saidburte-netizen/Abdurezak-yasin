// Admin only: edit a cashier or sales person, change permissions, reassign
// shop, disable/enable the account, or reset the password.
//
// This function is one file on purpose. It has no import from _shared, so it
// can be pasted and deployed in the Supabase dashboard editor.
//
// POST body:
// {
//   "user_id": "<uuid>",
//   "action": "update_profile" | "set_active" | "reset_password",
//   ... fields for the action
// }

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function fail(message: string, status = 400): Response {
  return json({ error: message }, status);
}

function serviceClient(): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("Server is not configured.");
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

function anonClient(authHeader: string): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !key) throw new Error("Server is not configured.");
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { headers: { Authorization: authHeader } },
  });
}

type AdminCaller = { id: string; email: string };

async function requireAdmin(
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

function isUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
}

function isValidPassword(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8 && value.length <= 72;
}

function isNonEmptyName(value: unknown): value is string {
  return typeof value === "string" &&
    value.trim().length >= 1 && value.trim().length <= 120;
}

function isBool(value: unknown): value is boolean {
  return typeof value === "boolean";
}

async function readJson(req: Request): Promise<Record<string, unknown> | null> {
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

const BAN_FOREVER = "876000h"; // 100 years
const PROFILE_COLUMNS =
  "id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return fail("Method not allowed.", 405);
  }

  try {
    const auth = await requireAdmin(req);
    if ("error" in auth) return auth.error;

    const body = await readJson(req);
    if (!body) return fail("Invalid request body.");

    const userId = body.user_id;
    const action = body.action;
    if (!isUuid(userId)) return fail("Invalid account.");
    if (userId === auth.caller.id) {
      return fail("You cannot change your own admin account here.", 403);
    }
    if (
      action !== "update_profile" && action !== "set_active" &&
      action !== "reset_password"
    ) {
      return fail("Unknown action.");
    }

    const admin = serviceClient();

    const { data: target, error: targetError } = await admin
      .from("profiles")
      .select(PROFILE_COLUMNS)
      .eq("id", userId)
      .maybeSingle();
    if (targetError) return fail("Could not load the account.", 500);
    if (!target) return fail("This account does not exist.", 404);
    if (target.role !== "cashier" && target.role !== "sales_person") {
      return fail("This account is not a cashier or sales person.", 403);
    }
    const isCashier = target.role === "cashier";
    const prefix = isCashier ? "cashier" : "sales_person";

    if (action === "update_profile") {
      const patch: Record<string, unknown> = {};

      if (body.full_name !== undefined) {
        if (!isNonEmptyName(body.full_name)) return fail("Enter the full name.");
        patch.full_name = body.full_name.trim();
      }
      if (isCashier && body.shop_id !== undefined) {
        if (!isUuid(body.shop_id)) return fail("Choose a shop.");
        const { data: shop, error: shopError } = await admin
          .from("shops")
          .select("id, is_active")
          .eq("id", body.shop_id)
          .maybeSingle();
        if (shopError) return fail("Could not check the shop.", 500);
        if (!shop || !shop.is_active) {
          return fail("This shop does not exist or is disabled.");
        }
        patch.shop_id = body.shop_id;
      }
      if (isCashier) {
        for (const key of ["can_discount", "can_reprint", "can_fill_stock"]) {
          if (body[key] !== undefined) {
            if (!isBool(body[key])) {
              return fail("Permissions must be true or false.");
            }
            patch[key] = body[key];
          }
        }
      }
      if (Object.keys(patch).length === 0) return fail("Nothing to update.");

      const { data: updated, error: updateError } = await admin
        .from("profiles")
        .update(patch)
        .eq("id", userId)
        .select(PROFILE_COLUMNS)
        .single();
      if (updateError || !updated) return fail("Could not update the account.", 500);

      await admin.from("audit_log").insert({
        actor_id: auth.caller.id,
        action: `${prefix}.update`,
        entity_type: "profile",
        entity_id: userId,
        details: { changes: patch },
      });
      return json({ cashier: updated, profile: updated });
    }

    if (action === "set_active") {
      const active = body.is_active;
      if (!isBool(active)) return fail("is_active must be true or false.");

      const { error: banError } = await admin.auth.admin.updateUserById(
        userId,
        { ban_duration: active ? "none" : BAN_FOREVER },
      );
      if (banError) {
        return fail("Could not change the account state. Try again.", 500);
      }

      const { data: updated, error: updateError } = await admin
        .from("profiles")
        .update({ is_active: active })
        .eq("id", userId)
        .select(PROFILE_COLUMNS)
        .single();
      if (updateError || !updated) return fail("Could not update the account.", 500);

      await admin.from("audit_log").insert({
        actor_id: auth.caller.id,
        action: active ? `${prefix}.enable` : `${prefix}.disable`,
        entity_type: "profile",
        entity_id: userId,
        details: { email: target.email, is_active: active, role: target.role },
      });
      return json({ cashier: updated, profile: updated });
    }

    // reset_password
    const password = body.password;
    if (!isValidPassword(password)) {
      return fail("The password must be 8 to 72 characters long.");
    }
    const { error: resetError } = await admin.auth.admin.updateUserById(
      userId,
      { password: password },
    );
    if (resetError) return fail("Could not reset the password. Try again.", 500);

    await admin.from("audit_log").insert({
      actor_id: auth.caller.id,
      action: `${prefix}.reset_password`,
      entity_type: "profile",
      entity_id: userId,
      details: { email: target.email, role: target.role },
    });
    return json({ ok: true });
  } catch (error) {
    console.error("admin-manage-cashier failed", error);
    return fail("Something went wrong. Try again.", 500);
  }
});
