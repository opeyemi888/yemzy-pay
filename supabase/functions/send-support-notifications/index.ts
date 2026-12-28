import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function escapeHtml(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[char] ?? char);
}

function planLabel(code: string): string {
  if (code === "business" || code === "enterprise") return "Business/Enterprise";
  if (code === "professional") return "Professional";
  if (code === "starter") return "Starter";
  return "Free";
}

async function sendResendEmail(
  apiKey: string,
  from: string,
  to: string,
  subject: string,
  html: string,
  text: string,
  idempotencyKey: string,
) {
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${apiKey}`,
      "Content-Type": "application/json",
      "Idempotency-Key": idempotencyKey,
    },
    body: JSON.stringify({ from, to: [to], subject, html, text }),
  });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) {
    const detail = typeof result?.message === "string" ? result.message : "Email provider rejected the message.";
    throw new Error(detail.slice(0, 400));
  }
  return result;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const resendKey = Deno.env.get("RESEND_API_KEY");
  if (!supabaseUrl || !anonKey) return json({ error: "Support email service is not configured." }, 503);
  if (!resendKey) return json({
    error: "Support request saved. Email delivery is waiting for the Resend API key.",
    support_notification_status: "pending",
    customer_ack_status: "pending",
  }, 503);

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const { data: authData, error: authError } = await supabase.auth.getUser();
    if (authError || !authData.user) return json({ error: "Invalid or expired session." }, 401);

    const body = await req.json().catch(() => ({}));
    const requestId = typeof body?.request_id === "string" ? body.request_id : "";
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId)) {
      return json({ error: "A valid support request reference is required." }, 400);
    }

    const { data: ticket, error: ticketError } = await supabase.rpc(
      "get_support_request_email_payload",
      { p_request_id: requestId },
    );
    if (ticketError || !ticket) return json({ error: "Support request not found." }, 404);

    const inbox = Deno.env.get("SUPPORT_INBOX_EMAIL") ?? "yemzycare@outlook.com";
    const from = Deno.env.get("SUPPORT_FROM_EMAIL") ?? "YEMZY PAY Support <onboarding@resend.dev>";
    const reference = String(ticket.support_reference ?? "YEMZY PAY support");
    const plan = planLabel(String(ticket.plan_code ?? "free"));
    const priority = String(ticket.priority ?? "normal").toUpperCase();
    const customer = String(ticket.submitter_name ?? "YEMZY PAY customer");
    const business = String(ticket.business_name ?? "Business not provided");
    const category = String(ticket.category ?? "other").replaceAll("_", " ");
    const subject = String(ticket.subject ?? "Support request");
    const description = String(ticket.description ?? "");
    const createdAt = new Date(String(ticket.created_at ?? Date.now())).toLocaleString("en-NG", {
      dateStyle: "medium", timeStyle: "short", timeZone: "Africa/Lagos",
    });

    let supportStatus = String(ticket.support_notification_status ?? "pending");
    let acknowledgementStatus = String(ticket.customer_ack_status ?? "pending");
    const errors: string[] = [];

    if (supportStatus !== "sent") {
      try {
        const html = `<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6"><h2 style="color:#142B4A">New YEMZY PAY support request</h2><p><strong>Ticket:</strong> ${escapeHtml(reference)}</p><p><strong>Customer:</strong> ${escapeHtml(customer)}<br><strong>Email:</strong> ${escapeHtml(ticket.submitter_email)}<br><strong>Business:</strong> ${escapeHtml(business)}<br><strong>Plan:</strong> ${escapeHtml(plan)}<br><strong>Priority:</strong> ${escapeHtml(priority)}<br><strong>Category:</strong> ${escapeHtml(category)}<br><strong>Submitted:</strong> ${escapeHtml(createdAt)}</p><hr><h3>${escapeHtml(subject)}</h3><p style="white-space:pre-wrap">${escapeHtml(description)}</p></div>`;
        const text = [
          "New YEMZY PAY support request", `Ticket: ${reference}`, `Customer: ${customer}`,
          `Email: ${ticket.submitter_email}`, `Business: ${business}`, `Plan: ${plan}`,
          `Priority: ${priority}`, `Category: ${category}`, `Submitted: ${createdAt}`,
          "", subject, "", description,
        ].join("\n");
        await sendResendEmail(resendKey, from, inbox, `[${plan} · ${priority}] ${reference} — ${subject}`, html, text, `${requestId}-support-notification`);
        const { error } = await supabase.rpc("record_support_email_delivery", {
          p_request_id: requestId, p_email_kind: "support_notification", p_status: "sent", p_error: null,
        });
        if (error) throw error;
        supportStatus = "sent";
      } catch (error) {
        const detail = error instanceof Error ? error.message : "Support notification failed.";
        errors.push(detail);
        await supabase.rpc("record_support_email_delivery", {
          p_request_id: requestId, p_email_kind: "support_notification", p_status: "failed", p_error: detail,
        });
        supportStatus = "failed";
      }
    }

    if (acknowledgementStatus !== "sent") {
      try {
        const ackHtml = `<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6"><h2 style="color:#142B4A">We've received your request</h2><p>Hello ${escapeHtml(customer)},</p><p>Thank you for contacting YEMZY PAY. Your support request has been recorded successfully.</p><p><strong>Ticket reference:</strong> ${escapeHtml(reference)}<br><strong>Subject:</strong> ${escapeHtml(subject)}</p><p>Our team will review your request and respond as soon as possible. Response times may vary depending on the nature and volume of requests.</p><p>Thank you for your patience,<br>YEMZY PAY Support</p></div>`;
        const ackText = `Hello ${customer},\n\nWe've received your YEMZY PAY support request.\nTicket reference: ${reference}\nSubject: ${subject}\n\nOur team will review your request and respond as soon as possible. Response times may vary depending on the nature and volume of requests.\n\nYEMZY PAY Support`;
        await sendResendEmail(resendKey, from, String(ticket.submitter_email), `We received your YEMZY PAY request — ${reference}`, ackHtml, ackText, `${requestId}-customer-acknowledgement`);
        const { error } = await supabase.rpc("record_support_email_delivery", {
          p_request_id: requestId, p_email_kind: "customer_acknowledgement", p_status: "sent", p_error: null,
        });
        if (error) throw error;
        acknowledgementStatus = "sent";
      } catch (error) {
        const detail = error instanceof Error ? error.message : "Customer acknowledgement failed.";
        errors.push(detail);
        await supabase.rpc("record_support_email_delivery", {
          p_request_id: requestId, p_email_kind: "customer_acknowledgement", p_status: "failed", p_error: detail,
        });
        acknowledgementStatus = "failed";
      }
    }

    return json({
      support_reference: reference,
      support_notification_status: supportStatus,
      customer_ack_status: acknowledgementStatus,
      ...(errors.length ? { email_errors: errors } : {}),
    }, supportStatus === "sent" ? 200 : 502);
  } catch (error) {
    console.error("Support notification processing failed:", error);
    return json({ error: "The support request is saved, but email delivery could not be completed." }, 500);
  }
});
