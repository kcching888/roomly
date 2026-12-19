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
    const cancelBooking = payload.cancel_booking !== false;

    if (!bookingId) {
      return jsonResponse({ error: "booking_id is required." }, 400);
    }

    const { data: booking, error: bookingErr } = await adminClient
      .from("rm_bookings")
      .select(
        "id, organization_id, status, payment_status, stripe_payment_intent_id, " +
          "subtotal_cents, tax_cents, pst_cents, quoted_total_cents",
      )
      .eq("id", bookingId)
      .single();

    if (bookingErr || !booking) {
      return jsonResponse({ error: "Booking not found." }, 404);
    }

    const { data: isAdmin, error: adminErr } = await userClient.rpc(
      "rm_is_admin",
      { p_organization_id: booking.organization_id },
    );
    if (adminErr || isAdmin !== true) {
      return jsonResponse({ error: "Administrator access required." }, 403);
    }

    if (booking.payment_status !== "paid") {
      return jsonResponse(
        { error: "Only paid bookings can be refunded." },
        400,
      );
    }

    if (!booking.stripe_payment_intent_id) {
      return jsonResponse(
        { error: "No Stripe payment intent is recorded for this booking." },
        400,
      );
    }

    const { data: org } = await adminClient
      .from("rm_organizations")
      .select("stripe_account_id")
      .eq("id", booking.organization_id)
      .single();

    if (!org?.stripe_account_id) {
      return jsonResponse(
        { error: "Organization Stripe account not found." },
        400,
      );
    }

    const stripe = new Stripe(stripeKey, { apiVersion: "2024-12-18.acacia" });

    const refund = await stripe.refunds.create(
      {
        payment_intent: booking.stripe_payment_intent_id,
        metadata: {
          booking_id: booking.id,
          organization_id: booking.organization_id,
          refunded_by: userData.user.id,
        },
      },
      { stripeAccount: org.stripe_account_id },
    );

    await adminClient.from("rm_payments").upsert(
      {
        organization_id: booking.organization_id,
        booking_id: booking.id,
        stripe_event_id: `refund_${refund.id}`,
        stripe_account_id: org.stripe_account_id,
        stripe_payment_intent_id: booking.stripe_payment_intent_id,
        subtotal_cents: booking.subtotal_cents ?? 0,
        tax_cents: booking.tax_cents ?? 0,
        pst_cents: booking.pst_cents ?? 0,
        total_cents: refund.amount ?? booking.quoted_total_cents ?? 0,
        currency: refund.currency ?? "cad",
        status: "refunded",
      },
      { onConflict: "stripe_event_id", ignoreDuplicates: true },
    );

    await adminClient
      .from("rm_bookings")
      .update({
        payment_status: "refunded",
        ...(cancelBooking ? { status: "cancelled" } : {}),
        updated_at: new Date().toISOString(),
      })
      .eq("id", booking.id);

    return jsonResponse({
      refund_id: refund.id,
      amount_cents: refund.amount,
      status: refund.status,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return jsonResponse({ error: message }, 500);
  }
});
