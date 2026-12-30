import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabase = createClient(
  supabaseUrl,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const mailtrapToken = Deno.env.get("MAILTRAP_API_TOKEN")!;
const mailtrapSandboxInboxId = (Deno.env.get("MAILTRAP_SANDBOX_INBOX_ID") ?? "").trim();
const webhookSecret = (Deno.env.get("NOTIFICATION_WEBHOOK_SECRET") ?? "").trim();
const fromEmail = Deno.env.get("MAILTRAP_FROM_EMAIL") ?? "noreply@roomly.local";
const fromName = Deno.env.get("MAILTRAP_FROM_NAME") ?? "Roomly";
const roomlyLogoUrl = (Deno.env.get("ROOMLY_LOGO_URL") ?? "").trim();
const appUrl = (Deno.env.get("ROOMLY_APP_URL") ?? "http://localhost:5000")
  .replace(/\/+$/, "");

function escapeHtml(value: unknown): string {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function money(cents: unknown): string {
  const amount = Number(cents ?? 0) / 100;
  return new Intl.NumberFormat("en-CA", {
    style: "currency",
    currency: "CAD",
  }).format(amount);
}

function bookingTime(value: string, timezone: string) {
  return new Intl.DateTimeFormat("en-CA", {
    dateStyle: "full",
    timeStyle: "short",
    timeZone: timezone,
  }).format(new Date(value));
}

function orgLink(payload: Record<string, unknown>): string {
  const slug = payload.organization_slug as string | undefined;
  return slug ? `${appUrl}/o/${slug}` : appUrl;
}

function resolveLogoUrl(rawPath: string): string {
  const trimmed = rawPath.trim();
  if (!trimmed) return "";
  if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) {
    return trimmed;
  }
  const clean = trimmed.replace(/^\/+/, "");
  return `${supabaseUrl.replace(/\/+$/, "")}/storage/v1/object/public/organization-media/${clean}`;
}

function emailHeaderHtml(
  organizationName: string,
  logoUrl: string,
): string {
  if (logoUrl) {
    return `
      <div style="margin-bottom:20px; padding-bottom:16px; border-bottom:1px solid #e6e3db; display:flex; align-items:center; gap:12px;">
        <img src="${escapeHtml(logoUrl)}" alt="${escapeHtml(organizationName)}" style="max-height:56px; max-width:180px; width:auto; height:auto; display:block;" />
        <div style="font-size:18px; font-weight:700; color:#1f1e1b;">${escapeHtml(organizationName)}</div>
      </div>
    `;
  }
  return `
    <div style="margin-bottom:20px; padding-bottom:12px; border-bottom:1px solid #e6e3db;">
      <h2 style="margin:0; color:#01696F;">${escapeHtml(organizationName)}</h2>
    </div>
  `;
}

function emailFooterHtml(): string {
  const badge = roomlyLogoUrl
    ? `<img src="${escapeHtml(roomlyLogoUrl)}" alt="Roomly" style="height:24px; width:auto; vertical-align:middle; margin-right:6px;" />`
    : `<span style="display:inline-block; width:22px; height:22px; line-height:22px; text-align:center; border-radius:6px; background:#01696F; color:#ffffff; font-weight:700; font-size:13px; vertical-align:middle; margin-right:6px;">R</span>`;

  return `
    <div style="margin-top:28px; padding-top:16px; border-top:1px solid #e6e3db; text-align:center; color:#6b6963; font-size:12px;">
      <div style="margin-bottom:4px;">
        ${badge}
        <span style="vertical-align:middle; font-weight:600; color:#01696F; font-size:13px;">Roomly</span>
      </div>
      <div>Powered by Roomly</div>
    </div>
  `;
}

function adminContactHtml(
  payload: Record<string, unknown>,
  label = "For further contact or queries, please email the organization administrator at",
): string {
  const email = String(
    payload.organization_admin_email ?? payload.organization_email ?? "",
  ).trim();
  if (!email) return "";
  return `<p style="font-size:13px; color:#5c5a55;">${escapeHtml(label)} <a href="mailto:${escapeHtml(email)}" style="color:#01696F;">${escapeHtml(email)}</a>.</p>`;
}

function termsSectionHtml(payload: Record<string, unknown>): string {
  const termsText = String(payload.terms_snapshot ?? "").trim();
  if (!termsText) return "";

  const timezone = (payload.timezone as string | undefined) ?? "America/Edmonton";
  const acceptedAt = payload.terms_accepted_at as string | undefined;
  const contactEmail = String(
    payload.terms_contact_email ?? payload.organization_email ?? "",
  ).trim();

  return `
    <div style="margin:16px 0; padding:14px 16px; border:1px solid #dedad0; border-radius:8px; background:#f4f3ee;">
      <h3 style="margin:0 0 8px 0; font-size:14px; color:#1f1e1b;">Terms &amp; Conditions</h3>
      <div style="font-size:12.5px; line-height:1.5; color:#33312d; white-space:pre-wrap; max-height:none;">${escapeHtml(termsText)}</div>
      ${
        acceptedAt
          ? `<p style="margin:10px 0 0 0; font-size:11.5px; color:#5c5a55;">Agreed on ${escapeHtml(bookingTime(acceptedAt, timezone))} (${escapeHtml(timezone)}).</p>`
          : ""
      }
      ${
        contactEmail
          ? `<p style="margin:6px 0 0 0; font-size:12px; color:#1f1e1b;">Questions regarding these Terms &amp; Conditions? Contact <a href="mailto:${escapeHtml(contactEmail)}" style="color:#01696F;">${escapeHtml(contactEmail)}</a>.</p>`
          : ""
      }
    </div>
  `;
}

function invoiceTableHtml(
  payload: Record<string, unknown>,
  { heading, totalLabel }: { heading: string; totalLabel: string },
): string {
  const roomName = escapeHtml(payload.room_name ?? "Room");
  const roomCents = Number(payload.room_total_cents ?? 0);
  const equipmentTotalCents = Number(payload.equipment_total_cents ?? 0);
  const equipment = Array.isArray(payload.equipment)
    ? (payload.equipment as Array<Record<string, unknown>>)
    : [];
  const subtotalCents = Number(
    payload.subtotal_cents ?? payload.quoted_total_cents ?? 0,
  );
  const originalSubtotalCents = Number(
    payload.original_subtotal_cents ?? subtotalCents,
  );
  const hasAdminOverride =
    payload.admin_override_subtotal_cents !== null &&
    payload.admin_override_subtotal_cents !== undefined;
  const adminPriceNote = String(payload.admin_price_note ?? "").trim();
  const feeWaived = payload.fee_waived === true;

  const taxCents = Number(payload.tax_cents ?? 0);
  const taxLabel = escapeHtml(payload.tax_label ?? "GST");
  const taxBps = Number(payload.tax_rate_bps ?? 0);
  const taxNumber = String(payload.tax_number ?? "").trim();
  const pstCents = Number(payload.pst_cents ?? 0);
  const pstLabel = escapeHtml(payload.pst_label ?? "PST");
  const pstBps = Number(payload.pst_rate_bps ?? 0);
  const pstNumber = String(payload.pst_number ?? "").trim();
  const province = escapeHtml(payload.province ?? "");
  const totalCents = Number(payload.quoted_total_cents ?? subtotalCents);

  if (totalCents <= 0 && !feeWaived && !hasAdminOverride) return "";

  const bookingId = escapeHtml(payload.booking_id ?? "");
  const orgAddress = String(payload.organization_address ?? "").trim();
  const orgEmail = String(payload.organization_email ?? "").trim();

  const row = (label: string, amount: string, bold = false) => `
    <tr>
      <td style="padding:6px 0; border-bottom:1px solid #eceae4; ${bold ? "font-weight:700;" : ""}">${label}</td>
      <td style="padding:6px 0; border-bottom:1px solid #eceae4; text-align:right; ${bold ? "font-weight:700;" : ""}">${amount}</td>
    </tr>
  `;

  let lines = "";
  if (hasAdminOverride) {
    if (originalSubtotalCents > 0 && originalSubtotalCents !== subtotalCents) {
      lines += row(
        `Original calculated subtotal (${roomName})`,
        `<span style="text-decoration:line-through; color:#77746d;">${money(originalSubtotalCents)}</span>`,
      );
    }
    const noteSuffix = adminPriceNote
      ? ` <span style="font-size:12px; color:#5c5a55;">(${escapeHtml(adminPriceNote)})</span>`
      : "";
    lines += row(
      `Adjusted booking subtotal${noteSuffix}`,
      money(subtotalCents),
    );
  } else if (feeWaived && totalCents === 0) {
    lines += row(
      `${roomName} booking (Internal member — fee waived)`,
      money(0),
    );
  } else {
    if (roomCents > 0) {
      lines += row(`${roomName} rental`, money(roomCents));
    }
    if (equipment.length > 0) {
      for (const eq of equipment) {
        lines += row(
          `Equipment: ${escapeHtml(eq.name ?? "Item")}`,
          money(eq.line_total_cents ?? 0),
        );
      }
    } else if (equipmentTotalCents > 0) {
      lines += row("Equipment rental", money(equipmentTotalCents));
    }
  }

  if (taxCents > 0 || pstCents > 0) {
    lines += row("Subtotal", money(subtotalCents));
  }
  if (taxCents > 0) {
    const pct = taxBps > 0 ? ` (${taxBps / 100}%${province ? ` · ${province}` : ""})` : "";
    lines += row(`${taxLabel}${pct}`, money(taxCents));
  }
  if (pstCents > 0) {
    const pct = pstBps > 0 ? ` (${pstBps / 100}%${province ? ` · ${province}` : ""})` : "";
    lines += row(`${pstLabel}${pct}`, money(pstCents));
  }
  lines += row(totalLabel, money(totalCents), true);

  const metaParts: string[] = [];
  if (bookingId) metaParts.push(`Reference: ${bookingId}`);
  if (taxNumber) metaParts.push(`${taxLabel} #: ${escapeHtml(taxNumber)}`);
  if (pstNumber) metaParts.push(`${pstLabel} #: ${escapeHtml(pstNumber)}`);
  if (orgAddress) metaParts.push(escapeHtml(orgAddress));
  if (orgEmail) metaParts.push(escapeHtml(orgEmail));

  return `
    <div style="margin:16px 0; padding:16px; border:1px solid #dedad0; border-radius:8px; background:#faf9f5;">
      <h3 style="margin:0 0 10px 0; font-size:15px;">${escapeHtml(heading)}</h3>
      <table style="width:100%; border-collapse:collapse; font-size:14px;">
        ${lines}
      </table>
      ${metaParts.length > 0 ? `<p style="margin:10px 0 0 0; font-size:12px; color:#5c5a55;">${metaParts.join(" · ")}</p>` : ""}
    </div>
  `;
}

function subjectFor(eventType: string, payload: Record<string, unknown>) {
  const organization = payload.organization_name ?? "Roomly";

  switch (eventType) {
    case "membership_request_submitted":
      return `New membership request · ${organization}`;
    case "membership_request_approved":
      return `Your ${organization} membership was approved`;
    case "membership_request_rejected":
      return `Your ${organization} membership request was not approved`;
    case "booking_requested":
      return `Booking request received · ${organization}`;
    case "booking_approved":
      return payload.payment_status === "unpaid" || payload.payment_status === "pending"
        ? `Booking approved (payment due) · ${organization}`
        : `Booking confirmed · ${organization}`;
    case "booking_declined":
      return `Booking request declined · ${organization}`;
    case "booking_cancelled":
      return `Booking cancelled · ${organization}`;
    case "booking_updated":
      return `Booking updated · ${organization}`;
    case "booking_expired":
      return `Booking request expired · ${organization}`;
    case "booking_reminder":
      return `Upcoming booking reminder · ${organization}`;
    case "payment_received":
      return `Payment receipt & booking confirmed · ${organization}`;
    case "payment_refunded":
      return `Payment refunded · ${organization}`;
    case "welcome_external_customer":
      return `Welcome to Roomly!`;
    case "internal_member_added":
      return `Welcome to ${organization} · Internal member account ready`;
    case "org_application_submitted":
      return payload.is_admin_alert === true
        ? `New venue listing application · ${organization}`
        : `Venue application received · ${organization}`;
    case "org_application_reviewed": {
      const status = String(payload.status ?? "");
      if (status === "approved") return `Your venue application was approved · ${organization}`;
      if (status === "needs_info") return `More info needed for your venue application · ${organization}`;
      return `Update on your venue application · ${organization}`;
    }
    default:
      return `Roomly update · ${organization}`;
  }
}

function bodyFor(eventType: string, payload: Record<string, unknown>) {
  const organization = escapeHtml(payload.organization_name ?? "Roomly");
  const room = escapeHtml(payload.room_name ?? "your reserved room");
  const title = escapeHtml(payload.booking_title ?? "Your booking");
  const startsAt = payload.starts_at as string | undefined;
  const endsAt = payload.ends_at as string | undefined;
  const timezone = (payload.timezone as string | undefined) ?? "America/Edmonton";
  const link = orgLink(payload);

  const schedule = startsAt && endsAt
    ? `<p><strong>${bookingTime(startsAt, timezone)}</strong> to <strong>${bookingTime(endsAt, timezone)}</strong></p>`
    : "";

  switch (eventType) {
    case "membership_request_submitted":
      return `
        <p>A new membership request was submitted for <strong>${organization}</strong>.</p>
        <p><strong>Name:</strong> ${escapeHtml(payload.applicant_name ?? "Not provided")}</p>
        <p><strong>Email:</strong> ${escapeHtml(payload.applicant_email ?? "")}</p>
        <p>Open <strong>Manage members → Pending requests</strong> to review it.</p>
      `;

    case "membership_request_approved":
      return `
        <p>Your membership request for <strong>${organization}</strong> was approved.</p>
        <p>You can now sign in and book available rooms.</p>
        <p><a href="${link}">Open ${organization}</a></p>
      `;

    case "membership_request_rejected":
      return `
        <p>Your membership request for <strong>${organization}</strong> was not approved.</p>
        ${payload.review_note ? `<p><strong>Note:</strong> ${escapeHtml(payload.review_note)}</p>` : ""}
        <p>You may submit a new request later if circumstances change.</p>
        ${adminContactHtml(payload)}
      `;

    case "booking_requested":
      return `
        <p>Your booking request for <strong>${title}</strong> was received.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${invoiceTableHtml(payload, { heading: "Booking Quote", totalLabel: "Estimated total (CAD)" })}
        <p>The organization administrator will review the request.</p>
        ${adminContactHtml(payload)}
        ${termsSectionHtml(payload)}
      `;

    case "booking_approved": {
      const needsPayment =
        payload.payment_status === "unpaid" || payload.payment_status === "pending";
      return `
        <p>Your booking for <strong>${title}</strong> is ${needsPayment ? "approved and awaiting payment" : "confirmed"}.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${invoiceTableHtml(payload, {
          heading: needsPayment ? "Invoice" : "Booking Confirmation Summary",
          totalLabel: needsPayment ? "Total due (CAD)" : "Total (CAD)",
        })}
        ${needsPayment ? `<p>Open <strong>My bookings</strong> in Roomly and click <strong>Pay with Stripe</strong> to complete payment: <a href="${link}">${link}</a></p>` : ""}
        ${adminContactHtml(payload)}
        ${termsSectionHtml(payload)}
      `;
    }

    case "payment_received": {
      const paidAt = payload.paid_at as string | undefined;
      return `
        <p>Thank you! Your payment has been received and your booking for <strong>${title}</strong> is confirmed.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${paidAt ? `<p><strong>Paid on:</strong> ${bookingTime(paidAt, timezone)}</p>` : ""}
        ${invoiceTableHtml(payload, { heading: "Payment Receipt", totalLabel: "Total paid (CAD)" })}
        <p><a href="${link}">View in My bookings</a></p>
        ${adminContactHtml(payload)}
        ${termsSectionHtml(payload)}
      `;
    }

    case "payment_refunded":
      return `
        <p>A refund has been processed for your booking <strong>${title}</strong> at <strong>${organization}</strong>.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${invoiceTableHtml(payload, { heading: "Refund Summary", totalLabel: "Total (CAD)" })}
      `;

    case "booking_declined":
      return `
        <p>Your booking request for <strong>${title}</strong> was declined.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${adminContactHtml(payload)}
      `;

    case "booking_cancelled":
      return `
        <p>Your booking for <strong>${title}</strong> was cancelled.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${adminContactHtml(payload)}
      `;

    case "booking_expired":
      return `
        <p>Your pending booking for <strong>${title}</strong> expired before payment or approval was completed.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        <p>You can submit a new booking anytime at <a href="${link}">${link}</a>.</p>
        ${adminContactHtml(payload)}
      `;

    case "booking_updated":
      return `
        <p>Your booking for <strong>${title}</strong> was updated.</p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
        ${invoiceTableHtml(payload, { heading: "Updated Booking Summary", totalLabel: "Total (CAD)" })}
        ${adminContactHtml(payload)}
        ${termsSectionHtml(payload)}
      `;

    case "booking_reminder":
      return `
        <p>This is a reminder for your upcoming booking.</p>
        <p><strong>${title}</strong></p>
        <p><strong>Room:</strong> ${room}</p>
        ${schedule}
      `;

    case "welcome_external_customer": {
      const customerName = escapeHtml(payload.customer_name ?? "");
      return `
        <p>${customerName ? `Hi <strong>${customerName}</strong>,` : "Welcome!"}</p>
        <p>Your <strong>Roomly</strong> account has been created successfully.</p>
        <p>With your account, you can browse participating venues, explore available room time slots, select optional equipment, and book rooms across any public organization on Roomly.</p>
        <p><a href="${appUrl}" style="display:inline-block; padding:10px 18px; background:#01696F; color:#ffffff; text-decoration:none; border-radius:6px; font-weight:600;">Explore venues on Roomly</a></p>
      `;
    }

    case "internal_member_added": {
      const memberName = escapeHtml(payload.member_name ?? "");
      const feeWaived = payload.fee_waived === true;
      const isNew = payload.created_new_account === true;
      const setupMode = String(payload.setup_mode ?? "password");

      return `
        <p>${memberName ? `Hi <strong>${memberName}</strong>,` : "Hello,"}</p>
        <p>An administrator has added you as an <strong>internal member</strong> of <strong>${organization}</strong> on Roomly.</p>
        <div style="margin:14px 0; padding:12px 16px; border:1px solid #dedad0; border-radius:8px; background:#faf9f5; font-size:14px;">
          <div><strong>Organization:</strong> ${organization}</div>
          <div><strong>Email:</strong> ${escapeHtml(payload.member_email ?? "")}</div>
          <div><strong>Booking fee policy:</strong> ${feeWaived ? "Fees waived (CA$0.00 default)" : "Charged per booking"}</div>
        </div>
        ${
          isNew
            ? (setupMode === "invite"
                ? `<p>Please check for your invitation email link to set your password and activate your sign-in.</p>`
                : `<p>Your account is ready immediately. Sign in using your email and the initial password provided by your administrator (we recommend changing it after signing in).</p>`)
            : `<p>Your existing Roomly account now has internal member access to <strong>${organization}</strong>.</p>`
        }
        <p><a href="${link}" style="display:inline-block; padding:10px 18px; background:#01696F; color:#ffffff; text-decoration:none; border-radius:6px; font-weight:600;">Open ${organization}</a></p>
        ${adminContactHtml(payload)}
      `;
    }

    case "org_application_submitted": {
      const isAdminAlert = payload.is_admin_alert === true;
      const platformEmail = String(payload.platform_contact_email ?? "").trim();
      if (isAdminAlert) {
        return `
          <p>A new organization has applied to list their room/venue on <strong>Roomly</strong>.</p>
          <div style="margin:14px 0; padding:12px 16px; border:1px solid #dedad0; border-radius:8px; background:#faf9f5; font-size:14px;">
            <div><strong>Organization:</strong> ${organization}</div>
            <div><strong>Type:</strong> ${escapeHtml(payload.organization_type ?? "")}</div>
            <div><strong>Address:</strong> ${escapeHtml(payload.venue_address ?? "")}</div>
            <div><strong>Applicant:</strong> ${escapeHtml(payload.applicant_name ?? "")} (${escapeHtml(payload.applicant_role ?? "")})</div>
            <div><strong>Email:</strong> ${escapeHtml(payload.applicant_email ?? "")}</div>
            <div><strong>Verification document attached:</strong> ${payload.has_document === true ? "Yes" : "No"}</div>
          </div>
          <p><a href="${appUrl}/platform" style="display:inline-block; padding:10px 18px; background:#01696F; color:#ffffff; text-decoration:none; border-radius:6px; font-weight:600;">Review in Platform dashboard</a></p>
        `;
      }
      return `
        <p>Hi <strong>${escapeHtml(payload.applicant_name ?? "")}</strong>,</p>
        <p>Thank you for applying to list <strong>${organization}</strong> on Roomly.</p>
        <p>Our team will review your application and verification details, then email you with next steps.</p>
        ${platformEmail ? `<p style="font-size:13px; color:#5c5a55;">Questions? Contact us at <a href="mailto:${escapeHtml(platformEmail)}" style="color:#01696F;">${escapeHtml(platformEmail)}</a>.</p>` : ""}
      `;
    }

    case "org_application_reviewed": {
      const status = String(payload.status ?? "");
      const reviewNote = String(payload.review_note ?? "").trim();
      const platformEmail = String(payload.platform_contact_email ?? "").trim();
      const heading = status === "approved"
        ? `Your application to list <strong>${organization}</strong> has been <strong>approved</strong>!`
        : status === "needs_info"
          ? `We need a bit more information to verify <strong>${organization}</strong>.`
          : `Your application to list <strong>${organization}</strong> was not approved.`;
      return `
        <p>Hi <strong>${escapeHtml(payload.applicant_name ?? "")}</strong>,</p>
        <p>${heading}</p>
        ${reviewNote ? `<div style="margin:14px 0; padding:12px 16px; border:1px solid #dedad0; border-radius:8px; background:#faf9f5; font-size:14px;"><strong>Reviewer note:</strong> ${escapeHtml(reviewNote)}</div>` : ""}
        ${
          status === "approved"
            ? `<p>Sign in to Roomly to set up your rooms, equipment, rates, and Stripe Connect onboarding. Your venue will stay unlisted on the public marketplace until you enable it.</p>
               <p><a href="${appUrl}" style="display:inline-block; padding:10px 18px; background:#01696F; color:#ffffff; text-decoration:none; border-radius:6px; font-weight:600;">Open Roomly</a></p>`
            : ""
        }
        ${platformEmail ? `<p style="font-size:13px; color:#5c5a55;">Questions? Contact us at <a href="mailto:${escapeHtml(platformEmail)}" style="color:#01696F;">${escapeHtml(platformEmail)}</a>.</p>` : ""}
      `;
    }

    default:
      return `<p>You have a Roomly update for ${organization}.</p>`;
  }
}

async function sendEmail(
  to: string,
  eventType: string,
  payload: Record<string, unknown>,
  logoUrl: string,
) {
  const endpoint = mailtrapSandboxInboxId
    ? `https://sandbox.api.mailtrap.io/api/send/${mailtrapSandboxInboxId}`
    : "https://send.api.mailtrap.io/api/send";

  const orgName = String(payload.organization_name ?? fromName);

  const response = await fetch(endpoint, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${mailtrapToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: {
        email: fromEmail,
        name: orgName,
      },
      to: [{ email: to }],
      subject: subjectFor(eventType, payload),
      html: `
        <div style="font-family: Arial, sans-serif; max-width: 600px; margin:0 auto; color:#1f1e1b;">
          ${emailHeaderHtml(orgName, logoUrl)}
          ${bodyFor(eventType, payload)}
          ${emailFooterHtml()}
        </div>
      `,
      category: eventType,
    }),
  });

  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`Mailtrap request failed: ${response.status} ${detail}`);
  }
}

function timingSafeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

Deno.serve(async (req: Request) => {
  if (!webhookSecret) {
    console.error("NOTIFICATION_WEBHOOK_SECRET is not configured.");
    return new Response(
      JSON.stringify({ error: "Notification webhook secret is not configured." }),
      {
        status: 500,
        headers: { "Content-Type": "application/json" },
      },
    );
  }

  const provided = req.headers.get("x-webhook-secret") ?? "";
  if (!provided || !timingSafeEqual(provided, webhookSecret)) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  const batchLimit = mailtrapSandboxInboxId ? 10 : 25;

  const { data: queued, error: queueError } = await supabase
    .from("rm_notification_queue")
    .select("*")
    .eq("status", "queued")
    .order("created_at")
    .limit(batchLimit);

  if (queueError) {
    return new Response(JSON.stringify({ error: queueError.message }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }

  // Cache organization logo paths and contact/admin emails for queued notifications.
  const orgIds = Array.from(
    new Set((queued ?? []).map((n) => n.organization_id).filter(Boolean)),
  );
  const logoByOrg = new Map<string, string>();
  const contactByOrg = new Map<string, { contact: string; admin: string }>();
  if (orgIds.length > 0) {
    const [{ data: brandingRows }, { data: contactRows }] = await Promise.all([
      supabase
        .from("rm_branding")
        .select("organization_id, logo_path")
        .in("organization_id", orgIds),
      supabase.rpc("rm_service_get_org_contact_emails", {
        p_org_ids: orgIds,
      }),
    ]);
    for (const row of brandingRows ?? []) {
      if (row.logo_path) {
        logoByOrg.set(row.organization_id, resolveLogoUrl(row.logo_path));
      }
    }
    for (const row of (contactRows ?? []) as Array<Record<string, unknown>>) {
      const id = String(row.organization_id ?? "");
      if (id) {
        contactByOrg.set(id, {
          contact: String(row.contact_email ?? "").trim(),
          admin: String(row.admin_email ?? "").trim(),
        });
      }
    }
  }

  let sent = 0;
  let failed = 0;

  for (const notification of queued ?? []) {
    try {
      const basePayload = (notification.payload ?? {}) as Record<string, unknown>;
      const orgEmails = contactByOrg.get(notification.organization_id);
      const payload: Record<string, unknown> = {
        ...basePayload,
        organization_email: String(basePayload.organization_email ?? "").trim() ||
          orgEmails?.contact ||
          orgEmails?.admin ||
          "",
        organization_admin_email:
          String(basePayload.organization_admin_email ?? "").trim() ||
          orgEmails?.admin ||
          orgEmails?.contact ||
          "",
      };
      const rawLogo = String(payload.organization_logo_path ?? "").trim();
      const logoUrl = rawLogo
        ? resolveLogoUrl(rawLogo)
        : (logoByOrg.get(notification.organization_id) ?? "");

      await sendEmail(
        notification.recipient_email,
        notification.event_type,
        payload,
        logoUrl,
      );

      await supabase
        .from("rm_notification_queue")
        .update({
          status: "sent",
          sent_at: new Date().toISOString(),
          last_error: null,
        })
        .eq("id", notification.id);

      sent += 1;

      if (mailtrapSandboxInboxId) {
        await new Promise((resolve) => setTimeout(resolve, 4500));
      }
    } catch (error) {
      const errMsg = error instanceof Error ? error.message : String(error);
      const isRateLimited = errMsg.includes("429");

      await supabase
        .from("rm_notification_queue")
        .update({
          status: isRateLimited ? "queued" : "failed",
          attempts: (notification.attempts ?? 0) + 1,
          last_error: errMsg,
        })
        .eq("id", notification.id);

      failed += 1;

      if (isRateLimited) {
        await new Promise((resolve) => setTimeout(resolve, 6000));
      }
    }
  }

  return new Response(
    JSON.stringify({ queued: queued?.length ?? 0, sent, failed }),
    { headers: { "Content-Type": "application/json" } },
  );
});
