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

async function stripeV2Request(
  stripeKey: string,
  method: string,
  path: string,
  body?: Record<string, unknown>,
) {
  const res = await fetch(`https://api.stripe.com${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${stripeKey}`,
      "Content-Type": "application/json",
      "Stripe-Version": "2026-11-18.endive",
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });

  const data = await res.json();
  if (!res.ok) {
    const msg = data?.error?.message ?? `Stripe API error (${res.status})`;
    throw new Error(msg);
  }
  return data;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const stripeKey = Deno.env.get("STRIPE_SECRET_KEY");
    if (!stripeKey) {
      return jsonResponse(
        { error: "STRIPE_SECRET_KEY is not configured in Supabase secrets." },
        500,
      );
    }

    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Authorization header required." }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const defaultAppUrl = Deno.env.get("ROOMLY_APP_URL") ?? "http://localhost:5000";

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const adminClient = createClient(supabaseUrl, serviceKey);

    const { data: userData, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userData.user) {
      return jsonResponse({ error: "Authentication required." }, 401);
    }

    const payload = await req.json();
    const organizationId = payload.organization_id as string | undefined;
    const action = (payload.action as string | undefined) ?? "onboarding";
    const returnBaseUrl =
      (payload.return_base_url as string | undefined)?.replace(/\/+$/, "") ||
      defaultAppUrl.replace(/\/+$/, "");

    if (!organizationId) {
      return jsonResponse({ error: "organization_id is required." }, 400);
    }

    const { data: isAdmin, error: adminErr } = await userClient.rpc(
      "rm_is_admin",
      { p_organization_id: organizationId },
    );
    if (adminErr || isAdmin !== true) {
      return jsonResponse({ error: "Administrator access required." }, 403);
    }

    const { data: org, error: orgErr } = await adminClient
      .from("rm_organizations")
      .select("id, slug, name, stripe_account_id, stripe_charges_enabled")
      .eq("id", organizationId)
      .single();

    if (orgErr || !org) {
      return jsonResponse({ error: "Organization not found." }, 404);
    }

    if (action === "status") {
      if (!org.stripe_account_id) {
        return jsonResponse({
          stripe_account_id: null,
          stripe_charges_enabled: false,
        });
      }

      const acct = await stripeV2Request(
        stripeKey,
        "GET",
        `/v2/core/accounts/${org.stripe_account_id}?include[]=configuration.merchant`,
      );

      const cardStatus =
        acct?.configuration?.merchant?.capabilities?.card_payments?.status;
      const chargesEnabled = cardStatus === "active";

      await adminClient
        .from("rm_organizations")
        .update({ stripe_charges_enabled: chargesEnabled })
        .eq("id", organizationId);

      return jsonResponse({
        stripe_account_id: acct.id,
        stripe_charges_enabled: chargesEnabled,
        card_payments_status: cardStatus ?? "inactive",
      });
    }

    let stripeAccountId = org.stripe_account_id as string | null;

    if (!stripeAccountId) {
      const { data: profile } = await adminClient
        .from("rm_organization_profiles")
        .select("contact_email")
        .eq("organization_id", organizationId)
        .maybeSingle();

      const accountBody: Record<string, unknown> = {
        display_name: org.name,
        dashboard: "full",
        identity: { country: "ca" },
        defaults: {
          responsibilities: {
            fees_collector: "stripe",
            losses_collector: "stripe",
          },
        },
        configuration: {
          merchant: {
            capabilities: {
              card_payments: { requested: true },
            },
          },
        },
        metadata: {
          organization_id: org.id,
          organization_slug: org.slug ?? "",
        },
      };

      if (profile?.contact_email) {
        accountBody.contact_email = profile.contact_email;
      }

      const account = await stripeV2Request(
        stripeKey,
        "POST",
        "/v2/core/accounts",
        accountBody,
      );

      stripeAccountId = account.id as string;

      await adminClient
        .from("rm_organizations")
        .update({
          stripe_account_id: stripeAccountId,
          stripe_charges_enabled: false,
        })
        .eq("id", organizationId);
    }

    const orgPath = org.slug ? `/o/${org.slug}` : "";
    const accountLink = await stripeV2Request(
      stripeKey,
      "POST",
      "/v2/core/account_links",
      {
        account: stripeAccountId,
        use_case: {
          type: "account_onboarding",
          account_onboarding: {
            refresh_url: `${returnBaseUrl}${orgPath}?stripe_connect=refresh`,
            return_url: `${returnBaseUrl}${orgPath}?stripe_connect=return`,
          },
        },
      },
    );

    return jsonResponse({
      url: accountLink.url,
      stripe_account_id: stripeAccountId,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return jsonResponse({ error: message }, 500);
  }
});
