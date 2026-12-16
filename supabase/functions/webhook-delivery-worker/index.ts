import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const encoder = new TextEncoder();

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function isPublicIPv4(value: string): boolean {
  const parts = value.split(".").map(Number);
  if (parts.length !== 4 || parts.some((x) => !Number.isInteger(x) || x < 0 || x > 255)) return false;
  const [a, b, c] = parts;
  if (a === 0 || a === 10 || a === 127 || a >= 224) return false;
  if (a === 100 && b >= 64 && b <= 127) return false;
  if (a === 169 && b === 254) return false;
  if (a === 172 && b >= 16 && b <= 31) return false;
  if (a === 192 && (b === 0 || b === 168)) return false;
  if (a === 192 && b === 0 && c === 2) return false;
  if (a === 198 && (b === 18 || b === 19)) return false;
  if (a === 198 && b === 51 && c === 100) return false;
  if (a === 203 && b === 0 && c === 113) return false;
  return true;
}

function isPublicIPv6(value: string): boolean {
  const ip = value.toLowerCase();
  if (ip.startsWith("::ffff:")) {
    const mapped = ip.slice(7);
    return mapped.includes(".") ? isPublicIPv4(mapped) : false;
  }
  const firstHextet = Number.parseInt(ip.split(":")[0] || "0", 16);
  if (!Number.isFinite(firstHextet) || firstHextet < 0x2000 || firstHextet > 0x3fff) return false;
  if (ip.startsWith("2001:0:") || ip.startsWith("2001:20:") ||
      ip.startsWith("2001:db8:") || ip.startsWith("2002:")) return false;
  return true;
}

async function validatePublicHttpsUrl(rawUrl: string): Promise<URL> {
  const url = new URL(rawUrl);
  if (url.protocol !== "https:" || url.username || url.password || (url.port && url.port !== "443")) {
    throw new Error("Endpoint must use public HTTPS on port 443 without credentials.");
  }
  const host = url.hostname.toLowerCase();
  if (!host || host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") ||
      host.endsWith(".internal") || host.endsWith(".test") || host.includes("[") || /^[0-9.]+$/.test(host)) {
    throw new Error("Local, internal and IP-literal webhook destinations are not allowed.");
  }
  const results = await Promise.allSettled([Deno.resolveDns(host, "A"), Deno.resolveDns(host, "AAAA")]);
  const addresses: string[] = [];
  for (const result of results) if (result.status === "fulfilled") addresses.push(...result.value);
  if (addresses.length === 0) throw new Error("Webhook host did not resolve to a public address.");
  for (const address of addresses) {
    const publicAddress = address.includes(":") ? isPublicIPv6(address) : isPublicIPv4(address);
    if (!publicAddress) throw new Error("Webhook host resolves to a non-public network address.");
  }
  return url;
}

async function signPayload(secret: string, timestamp: string, body: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(timestamp + "." + body));
  return Array.from(new Uint8Array(signature)).map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  if (!supabaseUrl || !serviceRoleKey) return json({ error: "service_unavailable" }, 503);
  const supabase = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });

  const timestampHeader = request.headers.get("x-yemzy-timestamp") || "";
  const nonce = request.headers.get("x-yemzy-nonce") || "";
  const signature = request.headers.get("x-yemzy-signature") || "";
  const timestamp = Number(timestampHeader);
  if (!/^\\d{10}$/.test(timestampHeader) || !Number.isSafeInteger(timestamp) ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(nonce) ||
      !/^[a-f0-9]{64}$/i.test(signature)) {
    return json({ error: "unauthorized" }, 401);
  }

  const { data: authenticated, error: verificationError } = await supabase.rpc(
    "verify_webhook_worker_request",
    { p_timestamp: timestamp, p_nonce: nonce, p_signature: signature },
  );
  if (verificationError || authenticated !== true) {
    return json({ error: "unauthorized" }, 401);
  }
  const { data: deliveries, error: claimError } = await supabase.rpc("claim_business_webhook_deliveries", { p_limit: 25 });
  if (claimError) {
    console.error("Webhook delivery claim failed", { code: claimError.code });
    return json({ error: "delivery_claim_failed" }, 503);
  }

  let delivered = 0;
  let failed = 0;
  const claimed = Array.isArray(deliveries) ? deliveries : [];

  for (const delivery of claimed) {
    let httpStatus: number | null = null;
    let success = false;
    let failureReason = "Delivery failed";
    try {
      const url = await validatePublicHttpsUrl(delivery.endpoint_url);
      const { data: secret, error: secretError } = await supabase.rpc("get_business_webhook_signing_secret", { p_secret_id: delivery.signing_secret_id });
      if (secretError || typeof secret !== "string" || !secret) throw new Error("Webhook signing secret is unavailable.");

      const timestamp = Math.floor(Date.now() / 1000).toString();
      const envelope = { id: delivery.delivery_id, event: delivery.event_type, created_at: new Date().toISOString(), data: delivery.payload };
      const body = JSON.stringify(envelope);
      const signature = await signPayload(secret, timestamp, body);

      // Do not follow redirects: a redirect could bypass destination validation.
      const response = await fetch(url.toString(), {
        method: "POST", redirect: "manual", signal: AbortSignal.timeout(10000),
        headers: {
          "Content-Type": "application/json",
          "User-Agent": "Yemzy-Pay-Webhooks/1.0",
          "X-Yemzy-Event": delivery.event_type,
          "X-Yemzy-Delivery": delivery.delivery_id,
          "X-Yemzy-Timestamp": timestamp,
          "X-Yemzy-Signature": "t=" + timestamp + ",v1=" + signature,
        },
        body,
      });
      httpStatus = response.status;
      success = response.status >= 200 && response.status < 300;
      if (!success) failureReason = response.status >= 300 && response.status < 400
        ? "Redirect responses are not followed."
        : "Receiver returned HTTP " + response.status + ".";
      await response.body?.cancel();
    } catch (error) {
      failureReason = error instanceof Error ? error.message.slice(0, 900) : "Webhook delivery failed.";
    }

    const { error: completionError } = await supabase.rpc("complete_business_webhook_delivery", {
      p_delivery_id: delivery.delivery_id, p_success: success, p_http_status: httpStatus, p_error: success ? null : failureReason,
    });
    if (completionError) {
      console.error("Webhook delivery completion update failed", { deliveryId: delivery.delivery_id, code: completionError.code });
      failed++;
    } else if (success) delivered++;
    else failed++;
  }

  return json({ claimed: claimed.length, delivered, failed });
});
