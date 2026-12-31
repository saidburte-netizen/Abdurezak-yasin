// Admin only: create a cashier account (email, password, shop, permissions).
//
// POST body:
// {
//   "full_name": "Sara Bekele",
//   "email": "sara@example.com",
//   "password": "at-least-8-chars",
//   "shop_id": "<uuid>",
//   "can_discount": false,
//   "can_reprint": true,
//   "can_fill_stock": true
// }

import {
  corsHeaders,
  fail,
  isBool,
  isNonEmptyName,
  isUuid,
  isValidEmail,
  isValidPassword,
  json,
  readJson,
  requireAdmin,
  serviceClient,
} from "../_shared/http.ts";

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

    const fullName = body.full_name;
    const email = body.email;
    const password = body.password;
    const shopId = body.shop_id;
    const canDiscount = body.can_discount ?? false;
    const canReprint = body.can_reprint ?? false;
    const canFillStock = body.can_fill_stock ?? false;

    if (!isNonEmptyName(fullName)) return fail("Enter the cashier's full name.");
    if (!isValidEmail(email)) return fail("Enter a valid email address.");
    if (!isValidPassword(password)) {
      return fail("The password must be 8 to 72 characters long.");
    }
    if (!isUuid(shopId)) return fail("Choose a shop for this cashier.");
    if (!isBool(canDiscount) || !isBool(canReprint) || !isBool(canFillStock)) {
      return fail("Permissions must be true or false.");
    }

    const admin = serviceClient();

    const { data: shop, error: shopError } = await admin
      .from("shops")
      .select("id, name, is_active")
      .eq("id", shopId)
      .maybeSingle();
    if (shopError) return fail("Could not check the shop.", 500);
    if (!shop || !shop.is_active) {
      return fail("This shop does not exist or is disabled.");
    }

    const cleanEmail = email.trim().toLowerCase();
    const cleanName = fullName.trim();

    const { data: created, error: createError } = await admin.auth.admin
      .createUser({
        email: cleanEmail,
        password: password,
        email_confirm: true,
        user_metadata: { full_name: cleanName, shop_id: shopId },
      });

    if (createError || !created.user) {
      const message = createError?.message ?? "";
      if (
        createError?.status === 422 ||
        /already|exists|registered/i.test(message)
      ) {
        // A deleted cashier can get the account back with the same email.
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
              user_metadata: { full_name: cleanName, shop_id: shopId },
              ban_duration: "none",
            });
          if (restoreAuthError) {
            return fail(
              "Could not restore the deleted cashier account. Try again.",
              500,
            );
          }
          const { data: profile, error: profileError } = await admin
            .from("profiles")
            .update({
              full_name: cleanName,
              email: cleanEmail,
              role: "cashier",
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
            .select(
              "id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active",
            )
            .single();
          if (profileError || !profile) {
            return fail("Could not save the cashier profile. Try again.", 500);
          }
          await admin.from("audit_log").insert({
            actor_id: auth.caller.id,
            action: "cashier.restore_deleted",
            entity_type: "profile",
            entity_id: oldProfile.id,
            details: {
              email: cleanEmail,
              full_name: cleanName,
              shop_id: shopId,
              shop_name: shop.name,
            },
          });
          return json({ cashier: profile }, 201);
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
        role: "cashier",
        shop_id: shopId,
        can_discount: canDiscount,
        can_reprint: canReprint,
        can_fill_stock: canFillStock,
        is_active: true,
      })
      .eq("id", userId)
      .select("id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active")
      .single();

    if (profileError || !profile) {
      // Roll back so no account is left without a profile.
      await admin.auth.admin.deleteUser(userId);
      return fail("Could not save the cashier profile. Try again.", 500);
    }

    await admin.from("audit_log").insert({
      actor_id: auth.caller.id,
      action: "cashier.create",
      entity_type: "profile",
      entity_id: userId,
      details: {
        email: cleanEmail,
        full_name: cleanName,
        shop_id: shopId,
        shop_name: shop.name,
        can_discount: canDiscount,
        can_reprint: canReprint,
        can_fill_stock: canFillStock,
      },
    });

    return json({ cashier: profile }, 201);
  } catch (error) {
    console.error("admin-create-cashier failed", error);
    return fail("Something went wrong. Try again.", 500);
  }
});
