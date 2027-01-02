// Admin only: create a cashier or sales person account (email, password,
// shop, permissions).
//
// This function is one file on purpose. It has no import from _shared, so it
// can be pasted and deployed in the Supabase dashboard editor.
//
// POST body:
// {
//   "role": "cashier" | "sales_person",   // default "cashier"
//   "full_name": "Sara Bekele",
//   "email": "sara@example.com",
//   "password": "at-least-8-chars",
//   "shop_id": "<uuid>",                  // cashier only
//   "can_discount": false,
//   "can_reprint": true,
//   "can_fill_stock": true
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
  if (!url || !key) {
    throw new Error("Server is not configured.");
  }
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

function anonClient(authHeader: string): SupabaseClient {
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

type AdminCaller = { id: string; email: string };

// Returns the caller when the request comes from an active admin.
// Returns a Response on failure (401 or 403).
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

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function isValidEmail(value: unknown): value is string {
  return typeof value === "string" && value.trim().length <= 254 &&
    EMAIL_RE.test(value.trim());
}

function isValidPassword(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8 && value.length <= 72;
}

function isNonEmptyName(value: unknown): value is string {
  return typeof value === "string" &&
    value.trim().length >= 1 && value.trim().length <= 120;
}

function isUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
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

    const role = body.role ?? "cashier";
    if (role !== "cashier" && role !== "sales_person") {
      return fail("Choose cashier or sales person.");
    }
    const isCashier = role === "cashier";

    const fullName = body.full_name;
    const email = body.email;
    const password = body.password;
    const rawShopId = body.shop_id;
    const shopId = isCashier ? rawShopId : null;
    const canDiscount = isCashier ? (body.can_discount ?? false) : false;
    const canReprint = isCashier ? (body.can_reprint ?? false) : false;
    const canFillStock = isCashier ? (body.can_fill_stock ?? false) : false;

    if (!isNonEmptyName(fullName)) return fail("Enter the full name.");
    if (!isValidEmail(email)) return fail("Enter a valid email address.");
    if (!isValidPassword(password)) {
      return fail("The password must be 8 to 72 characters long.");
    }
    if (isCashier && !isUuid(shopId)) return fail("Choose a shop.");
    if (!isBool(canDiscount) || !isBool(canReprint) || !isBool(canFillStock)) {
      return fail("Permissions must be true or false.");
    }

    const admin = serviceClient();

    let shopName: string | null = null;
    if (isCashier) {
      const { data: shop, error: shopError } = await admin
        .from("shops")
        .select("id, name, is_active")
        .eq("id", shopId)
        .maybeSingle();
      if (shopError) return fail("Could not check the shop.", 500);
      if (!shop || !shop.is_active) {
        return fail("This shop does not exist or is disabled.");
      }
      shopName = shop.name;
    }

    const cleanEmail = email.trim().toLowerCase();
    const cleanName = fullName.trim();

    const { data: created, error: createError } = await admin.auth.admin
      .createUser({
        email: cleanEmail,
        password: password,
        email_confirm: true,
        user_metadata: {
          full_name: cleanName,
          shop_id: shopId,
          role: role,
        },
      });

    if (createError || !created.user) {
      const message = createError?.message ?? "";
      if (
        createError?.status === 422 ||
        /already|exists|registered/i.test(message)
      ) {
        // A deleted account can get the login back with the same email.
        const { data: oldProfile } = await admin
          .from("profiles")
          .select("id, deleted_at")
          .eq("email", cleanEmail)
          .maybeSingle();
        if (oldProfile?.deleted_at) {
          const { error: restoreAuthError } = await admin.auth.admin
            .updateUserById(oldProfile.id, {
              password: password,
              email_confirm: true,
              user_metadata: {
                full_name: cleanName,
                shop_id: shopId,
                role: role,
              },
              ban_duration: "none",
            });
          if (restoreAuthError) {
            return fail(
              "Could not restore the deleted account. Try again.",
              500,
            );
          }
          const { data: profile, error: profileError } = await admin
            .from("profiles")
            .update({
              full_name: cleanName,
              email: cleanEmail,
              role: role,
              shop_id: shopId,
              can_discount: canDiscount,
              can_reprint: canReprint,
              can_fill_stock: canFillStock,
              is_active: true,
              deleted_at: null,
              deleted_by: null,
              delete_reason: null,
            })
            .eq("id", oldProfile.id)
            .select(PROFILE_COLUMNS)
            .single();
          if (profileError || !profile) {
            return fail("Could not save the profile. Try again.", 500);
          }
          await admin.from("audit_log").insert({
            actor_id: auth.caller.id,
            action: "cashier.restore_deleted",
            entity_type: "profile",
            entity_id: oldProfile.id,
            details: {
              email: cleanEmail,
              full_name: cleanName,
              role: role,
              shop_id: shopId,
              shop_name: shopName,
            },
          });
          return json({ cashier: profile, profile: profile }, 201);
        }
        return fail("An account with this email already exists.", 409);
      }
      return fail("Could not create the account. Try again.", 500);
    }

    const userId = created.user.id;

    // The database trigger creates the profile row. Update it with full data.
    const { data: profile, error: profileError } = await admin
      .from("profiles")
      .update({
        full_name: cleanName,
        email: cleanEmail,
        role: role,
        shop_id: shopId,
        can_discount: canDiscount,
        can_reprint: canReprint,
        can_fill_stock: canFillStock,
        is_active: true,
      })
      .eq("id", userId)
      .select(PROFILE_COLUMNS)
      .single();

    if (profileError || !profile) {
      // Roll back so no account is left without a profile.
      await admin.auth.admin.deleteUser(userId);
      return fail("Could not save the profile. Try again.", 500);
    }

    await admin.from("audit_log").insert({
      actor_id: auth.caller.id,
      action: isCashier ? "cashier.create" : "sales_person.create",
      entity_type: "profile",
      entity_id: userId,
      details: {
        email: cleanEmail,
        full_name: cleanName,
        role: role,
        shop_id: shopId,
        shop_name: shopName,
        can_discount: canDiscount,
        can_reprint: canReprint,
        can_fill_stock: canFillStock,
      },
    });

    return json({ cashier: profile, profile: profile }, 201);
  } catch (error) {
    console.error("admin-create-cashier failed", error);
    return fail("Something went wrong. Try again.", 500);
  }
});
