import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Authorization header required." }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const defaultAppUrl = (
      Deno.env.get("ROOMLY_APP_URL") ?? "http://localhost:5000"
    ).replace(/\/+$/, "");

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const adminClient = createClient(supabaseUrl, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const { data: userData, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userData.user) {
      return jsonResponse({ error: "Authentication required." }, 401);
    }

    const payload = await req.json();
    const organizationId = String(payload.organization_id ?? "").trim();
    const email = String(payload.email ?? "").trim().toLowerCase();
    const fullName = String(payload.full_name ?? "").trim();
    const contactPhone = String(payload.contact_phone ?? "").trim();
    const mode = payload.mode === "invite" ? "invite" : "password";
    const password = String(payload.password ?? "");
    const feeWaived = Boolean(payload.fee_waived);
    const redirectBase =
      String(payload.return_base_url ?? "").trim().replace(/\/+$/, "") ||
      defaultAppUrl;

    if (!organizationId) {
      return jsonResponse({ error: "organization_id is required." }, 400);
    }
    if (!email || !email.includes("@") || email.length > 320) {
      return jsonResponse({ error: "Enter a valid email address." }, 400);
    }
    if (fullName.length > 200) {
      return jsonResponse(
        { error: "Full name must be 200 characters or fewer." },
        400,
      );
    }
    if (contactPhone.length > 50) {
      return jsonResponse(
        { error: "Contact phone must be 50 characters or fewer." },
        400,
      );
    }

    const { data: isAdmin, error: adminErr } = await userClient.rpc(
      "rm_is_admin",
      { p_organization_id: organizationId },
    );
    if (adminErr || isAdmin !== true) {
      return jsonResponse(
        { error: "Administrator access required for this organization." },
        403,
      );
    }

    const { data: org, error: orgErr } = await adminClient
      .from("rm_organizations")
      .select("id, name, slug")
      .eq("id", organizationId)
      .single();

    if (orgErr || !org) {
      return jsonResponse({ error: "Organization not found." }, 404);
    }

    const { data: existingUserId, error: lookupErr } = await adminClient.rpc(
      "rm_service_find_user_id_by_email",
      { p_email: email },
    );
    if (lookupErr) {
      return jsonResponse({ error: lookupErr.message }, 500);
    }

    let targetUserId = existingUserId as string | null;
    let createdNewAccount = false;

    if (!targetUserId) {
      if (mode === "password") {
        if (password.length < 6) {
          return jsonResponse(
            {
              error:
                "Enter an initial password of at least 6 characters (or choose email invite).",
            },
            400,
          );
        }

        const { data: created, error: createErr } =
          await adminClient.auth.admin.createUser({
            email,
            password,
            email_confirm: true,
            user_metadata: {
              full_name: fullName,
              contact_phone: contactPhone,
              created_by_admin: true,
            },
          });

        if (createErr || !created.user) {
          return jsonResponse(
            {
              error:
                createErr?.message ?? "Could not create internal customer.",
            },
            400,
          );
        }

        targetUserId = created.user.id;
        createdNewAccount = true;
      } else {
        const redirectTo = org.slug
          ? `${redirectBase}/#/o/${org.slug}`
          : redirectBase;

        const { data: invited, error: inviteErr } =
          await adminClient.auth.admin.inviteUserByEmail(email, {
            data: {
              full_name: fullName,
              contact_phone: contactPhone,
              created_by_admin: true,
            },
            redirectTo,
          });

        if (inviteErr || !invited.user) {
          return jsonResponse(
            {
              error:
                inviteErr?.message ??
                "Could not send invite email. You can create the account with an initial password instead.",
            },
            400,
          );
        }

        targetUserId = invited.user.id;
        createdNewAccount = true;
      }
    }

    if (fullName.length > 0 || contactPhone.length > 0) {
      const { data: existingProfile } = await adminClient
        .from("rm_account_profiles")
        .select("user_id, full_name, contact_phone")
        .eq("user_id", targetUserId)
        .maybeSingle();

      if (!existingProfile) {
        await adminClient.from("rm_account_profiles").insert({
          user_id: targetUserId,
          full_name: fullName,
          contact_phone: contactPhone,
        });
      } else {
        await adminClient
          .from("rm_account_profiles")
          .update({
            full_name:
              existingProfile.full_name?.trim() || fullName || "",
            contact_phone:
              existingProfile.contact_phone?.trim() || contactPhone || "",
          })
          .eq("user_id", targetUserId);
      }
    }

    const { data: existingMembership } = await adminClient
      .from("rm_memberships")
      .select("role, fee_waived")
      .eq("organization_id", organizationId)
      .eq("user_id", targetUserId)
      .maybeSingle();

    let message = "";

    if (existingMembership) {
      await adminClient
        .from("rm_memberships")
        .update({ fee_waived: feeWaived })
        .eq("organization_id", organizationId)
        .eq("user_id", targetUserId);

      const feeLabel = feeWaived ? "fees waived" : "charged per booking";
      message =
        existingMembership.role === "admin"
          ? `This account is already an administrator of ${org.name}. Billing preference updated (${feeLabel}).`
          : `This account is already an internal member of ${org.name}. Billing preference updated (${feeLabel}).`;
    } else {
      const { error: insertErr } = await adminClient
        .from("rm_memberships")
        .insert({
          organization_id: organizationId,
          user_id: targetUserId,
          role: "member",
          fee_waived: feeWaived,
        });

      if (insertErr) {
        return jsonResponse({ error: insertErr.message }, 400);
      }

      const feeLabel = feeWaived ? "Fees waived" : "Charged per booking";
      if (createdNewAccount) {
        message =
          mode === "invite"
            ? `Internal customer account invited (${email}) and added to ${org.name} (${feeLabel}).`
            : `Internal customer account created (${email}) and added to ${org.name} (${feeLabel}).`;
      } else {
        message = `Existing Roomly account (${email}) added as an internal member of ${org.name} (${feeLabel}).`;
      }

      // Queue welcome / onboarding email for the newly added internal member.
      const { data: branding } = await adminClient
        .from("rm_branding")
        .select("logo_path")
        .eq("organization_id", organizationId)
        .maybeSingle();

      const { data: profile } = await adminClient
        .from("rm_organization_profiles")
        .select("contact_email")
        .eq("organization_id", organizationId)
        .maybeSingle();

      await adminClient.from("rm_notification_queue").insert({
        organization_id: organizationId,
        event_type: "internal_member_added",
        recipient_email: email,
        recipient_user_id: targetUserId,
        related_table: "rm_memberships",
        related_id: targetUserId,
        payload: {
          organization_name: org.name,
          organization_slug: org.slug ?? "",
          organization_logo_path: branding?.logo_path ?? "",
          organization_email: profile?.contact_email ?? "",
          member_name: fullName,
          member_email: email,
          fee_waived: feeWaived,
          created_new_account: createdNewAccount,
          setup_mode: mode,
        },
      });
    }

    return jsonResponse({
      user_id: targetUserId,
      created_new_account: createdNewAccount,
      fee_waived: feeWaived,
      message,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return jsonResponse({ error: message }, 500);
  }
});
