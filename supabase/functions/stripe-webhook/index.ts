import { createClient } from "npm:@supabase/supabase-js@2";
import Stripe from "npm:stripe@17";

Deno.serve(async (req: Request) => {
  const stripeKey = Deno.env.get("STRIPE_SECRET_KEY");
  const webhookSecret = Deno.env.get("STRIPE_CONNECT_WEBHOOK_SECRET");

  if (!stripeKey || !webhookSecret) {
    return new Response(
      JSON.stringify({
        error: "STRIPE_SECRET_KEY or STRIPE_CONNECT_WEBHOOK_SECRET is missing.",
      }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  const signature = req.headers.get("stripe-signature");
  if (!signature) {
    return new Response("Missing stripe-signature header.", { status: 400 });
  }

  const stripe = new Stripe(stripeKey, { apiVersion: "2024-12-18.acacia" });
  const rawBody = await req.text();

  let event: Stripe.Event;
  try {
    event = await stripe.webhooks.constructEventAsync(
      rawBody,
      signature,
      webhookSecret,
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return new Response(`Webhook signature verification failed: ${message}`, {
      status: 400,
    });
  }

  const adminClient = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  try {
    switch (event.type) {
      case "account.updated": {
        const account = event.data.object as Stripe.Account;
        await adminClient
          .from("rm_organizations")
          .update({
            stripe_charges_enabled: Boolean(account.charges_enabled),
          })
          .eq("stripe_account_id", account.id);
        break;
      }

      case "checkout.session.completed": {
        const session = event.data.object as Stripe.Checkout.Session;
        const bookingId = session.metadata?.booking_id;
        const organizationId = session.metadata?.organization_id;
        if (!bookingId || !organizationId) break;

        const { data: existingBooking } = await adminClient
          .from("rm_bookings")
          .select("subtotal_cents, tax_cents, pst_cents")
          .eq("id", bookingId)
          .maybeSingle();

        const stripeTaxCents = session.total_details?.amount_tax ?? 0;
        const totalCents = session.amount_total ?? 0;
        const taxCents = stripeTaxCents > 0
          ? stripeTaxCents
          : Number(existingBooking?.tax_cents ?? 0);
        const pstCents = stripeTaxCents > 0
          ? 0
          : Number(existingBooking?.pst_cents ?? 0);
        const subtotalCents = stripeTaxCents > 0
          ? (session.amount_subtotal ?? Math.max(0, totalCents - taxCents))
          : Number(existingBooking?.subtotal_cents ?? Math.max(0, totalCents - taxCents - pstCents));
        const paymentIntentId =
          typeof session.payment_intent === "string"
            ? session.payment_intent
            : session.payment_intent?.id ?? null;

        await adminClient.from("rm_payments").upsert(
          {
            organization_id: organizationId,
            booking_id: bookingId,
            stripe_event_id: event.id,
            stripe_account_id: event.account ?? "",
            stripe_checkout_session_id: session.id,
            stripe_payment_intent_id: paymentIntentId,
            subtotal_cents: subtotalCents,
            tax_cents: taxCents,
            pst_cents: pstCents,
            total_cents: totalCents,
            currency: session.currency ?? "cad",
            status: "paid",
          },
          { onConflict: "stripe_event_id", ignoreDuplicates: true },
        );

        await adminClient
          .from("rm_bookings")
          .update({
            status: "confirmed",
            payment_status: "paid",
            subtotal_cents: subtotalCents,
            tax_cents: taxCents,
            pst_cents: pstCents,
            quoted_total_cents: totalCents,
            stripe_checkout_session_id: session.id,
            stripe_payment_intent_id: paymentIntentId,
            paid_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
          })
          .eq("id", bookingId);
        break;
      }

      case "checkout.session.expired": {
        const session = event.data.object as Stripe.Checkout.Session;
        const bookingId = session.metadata?.booking_id;
        if (!bookingId) break;

        await adminClient
          .from("rm_bookings")
          .update({
            status: "expired",
            payment_status: "failed",
            updated_at: new Date().toISOString(),
          })
          .eq("id", bookingId)
          .eq("status", "pending")
          .eq("payment_status", "pending");
        break;
      }

      case "charge.refunded": {
        const charge = event.data.object as Stripe.Charge;
        const paymentIntentId =
          typeof charge.payment_intent === "string"
            ? charge.payment_intent
            : charge.payment_intent?.id;
        if (!paymentIntentId) break;

        const { data: booking } = await adminClient
          .from("rm_bookings")
          .select("id, organization_id, subtotal_cents, tax_cents, quoted_total_cents")
          .eq("stripe_payment_intent_id", paymentIntentId)
          .maybeSingle();

        if (!booking) break;

        await adminClient.from("rm_payments").upsert(
          {
            organization_id: booking.organization_id,
            booking_id: booking.id,
            stripe_event_id: event.id,
            stripe_account_id: event.account ?? "",
            stripe_payment_intent_id: paymentIntentId,
            subtotal_cents: booking.subtotal_cents,
            tax_cents: booking.tax_cents,
            total_cents: charge.amount_refunded ?? booking.quoted_total_cents,
            currency: charge.currency ?? "cad",
            status: "refunded",
            receipt_url: charge.receipt_url ?? null,
          },
          { onConflict: "stripe_event_id", ignoreDuplicates: true },
        );

        await adminClient
          .from("rm_bookings")
          .update({
            payment_status: "refunded",
            updated_at: new Date().toISOString(),
          })
          .eq("id", booking.id);
        break;
      }
    }

    return new Response(JSON.stringify({ received: true }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});
