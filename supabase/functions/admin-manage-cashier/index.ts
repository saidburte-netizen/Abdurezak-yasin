// Admin only: edit a cashier, change permissions, reassign shop,
// disable/enable the account, or reset the password.
//
// POST body:
// {
//   "user_id": "<uuid>",
//   "action": "update_profile" | "set_active" | "reset_password",
//   ... fields for the action
// }

import {
  corsHeaders,
  fail,
  isBool,
  isNonEmptyName,
  isUuid,
  isValidPassword,
  json,
  readJson,
  requireAdmin,
  serviceClient,
} from "../_shared/http.ts";

const BAN_FOREVER = "876000h"; // 100 years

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
    if (!isUuid(userId)) return fail("Invalid cashier.");
    if (userId === auth.caller.id) {
      return fail("You cannot change your own admin account here.", 403);
    }
    if (action !== "update_profile" && action !== "set_active" && action !== "reset_password") {
      return fail("Unknown action.");
    }

    const admin = serviceClient();

    const { data: target, error: targetError } = await admin
      .from("profiles")
      .select("id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active")
      .eq("id", userId)
      .maybeSingle();
    if (targetError) return fail("Could not load the cashier.", 500);
    if (!target) return fail("This cashier does not exist.", 404);
    if (target.role !== "cashier") {
      return fail("This account is not a cashier.", 403);
    }

    if (action === "update_profile") {
      const patch: Record<string, unknown> = {};

      if (body.full_name !== undefined) {
        if (!isNonEmptyName(body.full_name)) return fail("Enter the cashier's full name.");
        patch.full_name = body.full_name.trim();
      }
      if (body.shop_id !== undefined) {
        if (!isUuid(body.shop_id)) return fail("Choose a shop for this cashier.");
        const { data: shop, error: shopError } = await admin
          .from("shops")
          .select("id, is_active")
          .eq("id", body.shop_id)
          .maybeSingle();
        if (shopError) return fail("Could not check the shop.", 500);
        if (!shop || !shop.is_active) return fail("This shop does not exist or is disabled.");
        patch.shop_id = body.shop_id;
      }
      for (const key of ["can_discount", "can_reprint", "can_fill_stock"]) {
        if (body[key] !== undefined) {
          if (!isBool(body[key])) return fail("Permissions must be true or false.");
          patch[key] = body[key];
        }
      }
      if (Object.keys(patch).length === 0) return fail("Nothing to update.");

      const { data: updated, error: updateError } = await admin
        .from("profiles")
        .update(patch)
        .eq("id", userId)
        .select("id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active")
        .single();
      if (updateError || !updated) return fail("Could not update the cashier.", 500);

      await admin.from("audit_log").insert({
        actor_id: auth.caller.id,
        action: "cashier.update",
        entity_type: "profile",
        entity_id: userId,
        details: { changes: patch },
      });
      return json({ cashier: updated });
    }

    if (action === "set_active") {
      const active = body.is_active;
      if (!isBool(active)) return fail("is_active must be true or false.");

      const { error: banError } = await admin.auth.admin.updateUserById(userId, {
        ban_duration: active ? "none" : BAN_FOREVER,
      });
      if (banError) return fail("Could not change the account state. Try again.", 500);

      const { data: updated, error: updateError } = await admin
        .from("profiles")
        .update({ is_active: active })
        .eq("id", userId)
        .select("id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active")
        .single();
      if (updateError || !updated) return fail("Could not update the cashier.", 500);

      await admin.from("audit_log").insert({
        actor_id: auth.caller.id,
        action: active ? "cashier.enable" : "cashier.disable",
        entity_type: "profile",
        entity_id: userId,
        details: { email: target.email, is_active: active },
      });
      return json({ cashier: updated });
    }

    // reset_password
    const password = body.password;
    if (!isValidPassword(password)) {
      return fail("The password must be 8 to 72 characters long.");
    }
    const { error: resetError } = await admin.auth.admin.updateUserById(userId, {
      password: password,
    });
    if (resetError) return fail("Could not reset the password. Try again.", 500);

    await admin.from("audit_log").insert({
      actor_id: auth.caller.id,
      action: "cashier.reset_password",
      entity_type: "profile",
      entity_id: userId,
      details: { email: target.email },
    });
    return json({ ok: true });
  } catch (error) {
    console.error("admin-manage-cashier failed", error);
    return fail("Something went wrong. Try again.", 500);
  }
});
