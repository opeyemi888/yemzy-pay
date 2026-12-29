import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization,x-client-info,apikey,content-type",
  "Access-Control-Allow-Methods": "POST,OPTIONS"
};
function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
}
function maskEmail(email: string) {
  const [name, domain] = email.split("@");
  if (!name || !domain) return "your registered email";
  return (name.length < 3 ? name[0] + "*" : name.slice(0, 2) + "***") + "@" + domain;
}
function escapeHtml(value: string) {
  return value.replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c] ?? c));
}
function makeCode() {
  const bytes = new Uint32Array(1);
  crypto.getRandomValues(bytes);
  return String(bytes[0] % 1_000_000).padStart(6, "0");
}
async function sendRecoveryCode(apiKey: string, secretKey: string, email: string, code: string) {
  const html = `<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6;max-width:560px">
    <h2 style="color:#142B4A">YEMZY PAY Owner Security PIN recovery</h2>
    <p>Use this one-time code to reset the Owner Security PIN for your business:</p>
    <div style="font-size:30px;letter-spacing:8px;font-weight:800;color:#142B4A;padding:18px 20px;background:#F4F7FA;border-radius:12px;text-align:center">${escapeHtml(code)}</div>
    <p><strong>This code expires in 10 minutes</strong> and can only be used once.</p>
    <p>If you did not request this reset, ignore this email and review your account security.</p>
    <p>YEMZY PAY Support</p>
  </div>`;
  const text = `YEMZY PAY Owner Security PIN recovery\n\nYour one-time recovery code is: ${code}\n\nIt expires in 10 minutes and can only be used once. If you did not request this reset, ignore this email.\n\nYEMZY PAY Support`;
  const response = await fetch("https://api.mailjet.com/v3.1/send", {
    method: "POST",
    headers: { "Authorization": "Basic " + btoa(apiKey + ":" + secretKey), "Content-Type": "application/json" },
    body: JSON.stringify({ Messages: [{
      From: { Email: "yemzycare@outlook.com", Name: "YEMZY PAY Support" },
      To: [{ Email: email }],
      ReplyTo: { Email: "yemzycare@outlook.com", Name: "YEMZY PAY Support" },
      Subject: "Your YEMZY PAY PIN recovery code",
      TextPart: text, HTMLPart: html, CustomID: "YEMZY-PAY-Owner-PIN-Recovery"
    }] })
  });
  const result = await response.json().catch(() => ({}));
  const message = result?.Messages?.[0];
  if (!response.ok || message?.Status !== "success") {
    const detail = message?.Errors?.map((item: any) => item?.ErrorMessage).filter(Boolean).join("; ");
    throw new Error(String(detail || result?.ErrorMessage || "Mailjet did not accept the recovery email.").slice(0, 300));
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401);
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const apiKey = Deno.env.get("MAILJET_API_KEY");
  const secretKey = Deno.env.get("MAILJET_SECRET_KEY");
  if (!supabaseUrl || !anonKey || !apiKey || !secretKey) return json({ error: "Secure email delivery is temporarily unavailable." }, 503);
  const client = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false }
  });
  try {
    const { data: authData, error: authError } = await client.auth.getUser();
    if (authError || !authData.user) return json({ error: "Your session has expired. Sign in again." }, 401);
    const body = await req.json().catch(() => ({}));
    const action = String(body?.action ?? "");
    const businessId = String(body?.business_id ?? "");
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(businessId)) {
      return json({ error: "Select a valid business workspace." }, 400);
    }
    if (action === "start") {
      const code = makeCode();
      const { data, error } = await client.rpc("begin_owner_pin_recovery", { p_business_id: businessId, p_code: code });
      if (error) return json({ error: error.message }, 400);
      if (data?.status !== "sent") return json(data ?? { error: "Recovery could not be started." }, 429);
      const email = String(data.email ?? "");
      if (!email) return json({ error: "The registered owner email could not be verified." }, 422);
      try {
        await sendRecoveryCode(apiKey, secretKey, email, code);
      } catch (mailError) {
        await client.rpc("cancel_owner_pin_recovery", { p_business_id: businessId });
        console.error("Owner PIN recovery email delivery failed:", mailError);
        return json({ error: "We couldn't send the recovery code. Please try again shortly." }, 502);
      }
      return json({ status: "sent", destination: maskEmail(email), expires_in_seconds: 600 });
    }
    if (action === "complete") {
      const { data, error } = await client.rpc("complete_owner_pin_recovery", {
        p_business_id: businessId,
        p_code: String(body?.code ?? ""),
        p_new_pin: String(body?.new_pin ?? ""),
        p_confirm_pin: String(body?.confirm_pin ?? "")
      });
      if (error) return json({ error: error.message }, 400);
      return json(data ?? { status: "error" }, data?.status === "reset" ? 200 : 400);
    }
    return json({ error: "Unsupported recovery action." }, 400);
  } catch (error) {
    console.error("Owner PIN recovery request failed:", error);
    return json({ error: "The PIN recovery request could not be completed. Please try again." }, 500);
  }
});
