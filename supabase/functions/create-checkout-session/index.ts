import { createClient } from "npm:@supabase/supabase-js@2";
import Stripe from "npm:stripe@17";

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

function resolveReturnBaseUrl(rawUrl: string | undefined, defaultAppUrl: string): string {
  const fallback = defaultAppUrl.replace(/\/+$/, "");
  if (!rawUrl) return fallback;
  try {
    const parsed = new URL(rawUrl);
    const allowedOrigins = new Set<string>([
      new URL(fallback).origin,
      "https://kcching888.github.io",
      "http://localhost:5000",
    ]);
    if (allowedOrigins.has(parsed.origin)) {
      return rawUrl.replace(/\/+$/, "");
    }
  } catch {
    // Fall back to configured app URL.
  }
  return fallback;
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
    const bookingId = payload.booking_id as string | undefined;
    const wantEmbedded = payload.embedded !== false;
    const publishableKey = Deno.env.get("STRIPE_PUBLISHABLE_KEY") ?? "";
    const returnBaseUrl = resolveReturnBaseUrl(
      payload.return_base_url as string | undefined,
      defaultAppUrl,
    );

    if (!bookingId) {
      return jsonResponse({ error: "booking_id is required." }, 400);
    }

    const { data: booking, error: bookingErr } = await adminClient
      .from("rm_bookings")
      .select(
        "id, organization_id, room_id, user_id, title, status, starts_at, ends_at, " +
          "subtotal_cents, tax_cents, pst_cents, equipment_total_cents, quoted_total_cents, " +
          "admin_override_subtotal_cents, admin_price_note, payment_status",
      )
      .eq("id", bookingId)
      .single();

    if (bookingErr || !booking) {
      return jsonResponse({ error: "Booking not found." }, 404);
    }

    if (booking.user_id !== userData.user.id) {
      const { data: isAdmin } = await userClient.rpc("rm_is_admin", {
        p_organization_id: booking.organization_id,
      });
      if (isAdmin !== true) {
        return jsonResponse({ error: "Not authorized for this booking." }, 403);
      }
    }

    if (!["pending", "confirmed"].includes(booking.status)) {
      return jsonResponse(
        { error: "Only active bookings can be paid." },
        400,
      );
    }

    if (booking.payment_status === "paid") {
      return jsonResponse({ error: "This booking is already paid." }, 400);
    }

    const subtotalCents = Number(
      booking.subtotal_cents ?? booking.quoted_total_cents ?? 0,
    );
    const equipmentTotalCents = Number(booking.equipment_total_cents || 0);
    const roomCents = Math.max(0, subtotalCents - equipmentTotalCents);
    const hasAdminOverride = booking.admin_override_subtotal_cents !== null &&
      booking.admin_override_subtotal_cents !== undefined;
    const adminPriceNote = String(booking.admin_price_note ?? "").trim();

    if (subtotalCents <= 0) {
      return jsonResponse({ error: "This booking has no amount due." }, 400);
    }

    const [{ data: org }, { data: room }, { data: equipmentRows }] =
      await Promise.all([
        adminClient
          .from("rm_organizations")
          .select(
            "id, slug, name, province, tax_enabled, tax_rate_bps, tax_label, tax_number, " +
              "pst_enabled, pst_rate_bps, pst_label, pst_on_rooms, pst_on_equipment, pst_number, " +
              "stripe_account_id, stripe_charges_enabled, stripe_tax_enabled",
          )
          .eq("id", booking.organization_id)
          .single(),
        adminClient
          .from("rm_rooms")
          .select("name")
          .eq("id", booking.room_id)
          .single(),
        adminClient
          .from("rm_booking_equipment")
          .select("equipment_name, line_total_cents")
          .eq("booking_id", booking.id),
      ]);

    if (!org || !org.stripe_account_id || !org.stripe_charges_enabled) {
      return jsonResponse(
        { error: "Online payments are not yet enabled for this organization." },
        400,
      );
    }

    const builtInTaxEnabled = Boolean(org.tax_enabled) || Boolean(org.pst_enabled);
    const stripeTaxEnabled = !builtInTaxEnabled && Boolean(org.stripe_tax_enabled);
    const lineItems: Stripe.Checkout.SessionCreateParams.LineItem[] = [];

    if (hasAdminOverride) {
      const equipNames = (equipmentRows ?? [])
        .map((e) => e.equipment_name)
        .filter(Boolean);
      const descParts = [
        booking.title,
        ...(equipNames.length > 0
          ? [`Includes: ${equipNames.join(", ")}`]
          : []),
        ...(adminPriceNote.length > 0 ? [`Note: ${adminPriceNote}`] : []),
      ];
      lineItems.push({
        quantity: 1,
        price_data: {
          currency: "cad",
          unit_amount: subtotalCents,
          ...(stripeTaxEnabled ? { tax_behavior: "exclusive" } : {}),
          product_data: {
            name: `${room?.name ?? "Room"} booking (adjusted charge)`,
            description: descParts.join(" · "),
          },
        },
      });
    } else {
      if (roomCents > 0) {
        lineItems.push({
          quantity: 1,
          price_data: {
            currency: "cad",
            unit_amount: roomCents,
            ...(stripeTaxEnabled ? { tax_behavior: "exclusive" } : {}),
            product_data: {
              name: `${room?.name ?? "Room"} rental`,
              description: booking.title,
            },
          },
        });
      }

      for (const eq of equipmentRows ?? []) {
        const amount = Number(eq.line_total_cents || 0);
        if (amount <= 0) continue;
        lineItems.push({
          quantity: 1,
          price_data: {
            currency: "cad",
            unit_amount: amount,
            ...(stripeTaxEnabled ? { tax_behavior: "exclusive" } : {}),
            product_data: {
              name: `Equipment: ${eq.equipment_name}`,
            },
          },
        });
      }
    }

    if (org.tax_enabled) {
      const rateBps = Number(org.tax_rate_bps || 0);
      const storedTax = Number(booking.tax_cents || 0);
      const taxCents = storedTax > 0
        ? storedTax
        : Math.round((subtotalCents * rateBps) / 10000);

      if (taxCents > 0) {
        const pctText = (rateBps / 100).toString();
        const taxLabel = org.tax_label || "GST";
        const province = org.province || "AB";
        const taxNumber = (org.tax_number as string | null) ?? "";

        lineItems.push({
          quantity: 1,
          price_data: {
            currency: "cad",
            unit_amount: taxCents,
            product_data: {
              name: `${taxLabel} (${pctText}% · ${province})`,
              ...(taxNumber.length > 0 ? { description: `Tax ID: ${taxNumber}` } : {}),
            },
          },
        });
      }
    }

    if (org.pst_enabled) {
      const pstRateBps = Number(org.pst_rate_bps || 0);
      const storedPst = Number(booking.pst_cents || 0);
      const taxableBase =
        (org.pst_on_rooms ? roomCents : 0) +
        (org.pst_on_equipment ? equipmentTotalCents : 0);
      const pstCents = storedPst > 0
        ? storedPst
        : Math.round((taxableBase * pstRateBps) / 10000);

      if (pstCents > 0) {
        const pctText = (pstRateBps / 100).toString();
        const pstLabel = org.pst_label || "PST";
        const province = org.province || "BC";
        const pstNumber = (org.pst_number as string | null) ?? "";

        lineItems.push({
          quantity: 1,
          price_data: {
            currency: "cad",
            unit_amount: pstCents,
            product_data: {
              name: `${pstLabel} (${pctText}% · ${province})`,
              ...(pstNumber.length > 0 ? { description: `Tax ID: ${pstNumber}` } : {}),
            },
          },
        });
      }
    }

    const stripe = new Stripe(stripeKey, { apiVersion: "2024-12-18.acacia" });
    const orgPath = org.slug ? `/o/${org.slug}` : "";
    const useEmbedded = wantEmbedded && publishableKey.length > 0;

    const sessionParams: Stripe.Checkout.SessionCreateParams = {
      mode: "payment",
      line_items: lineItems,
      automatic_tax: { enabled: stripeTaxEnabled },
      billing_address_collection: stripeTaxEnabled ? "required" : "auto",
      customer_email: userData.user.email ?? undefined,
      metadata: {
        booking_id: booking.id,
        organization_id: booking.organization_id,
      },
      ...(useEmbedded
        ? {
            ui_mode: "embedded",
            return_url:
              `${returnBaseUrl}${orgPath}?payment=return&booking=${booking.id}&session_id={CHECKOUT_SESSION_ID}`,
          }
        : {
            success_url: `${returnBaseUrl}${orgPath}?payment=success&booking=${booking.id}`,
            cancel_url: `${returnBaseUrl}${orgPath}?payment=cancelled&booking=${booking.id}`,
          }),
    };

    const session = await stripe.checkout.sessions.create(
      sessionParams,
      { stripeAccount: org.stripe_account_id },
    );

    await adminClient
      .from("rm_bookings")
      .update({
        stripe_checkout_session_id: session.id,
        payment_status: "pending",
        updated_at: new Date().toISOString(),
      })
      .eq("id", booking.id);

    return jsonResponse(
      useEmbedded
        ? {
            mode: "embedded",
            client_secret: session.client_secret,
            publishable_key: publishableKey,
            stripe_account_id: org.stripe_account_id,
            session_id: session.id,
          }
        : {
            mode: "hosted",
            url: session.url,
            session_id: session.id,
          },
    );
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return jsonResponse({ error: message }, 500);
  }
});
