import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-yemzy-api-key",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
  "Cache-Control": "no-store",
};

function respond(body: unknown, status = 200, extraHeaders: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", ...extraHeaders },
  });
}

function getApiKey(request: Request): string | null {
  const customHeader = request.headers.get("x-yemzy-api-key");
  if (customHeader?.trim()) return customHeader.trim();

  const authorization = request.headers.get("authorization") || "";
  const match = authorization.match(/^Bearer\s+(yp_live_[a-f0-9]{64})$/i);
  return match ? match[1] : null;
}

function hasScopes(scopes: unknown, required: string[]): boolean {
  if (!Array.isArray(scopes)) return false;
  return required.every((scope) => scopes.includes(scope));
}

Deno.serve(async (request: Request) => {
  const requestId = crypto.randomUUID();

  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }

  if (request.method !== "GET") {
    return respond({ error: "method_not_allowed", message: "This API currently supports GET requests only.", request_id: requestId }, 405, { Allow: "GET, OPTIONS" });
  }

  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Business API configuration is incomplete", { requestId });
    return respond({ error: "service_unavailable", request_id: requestId }, 503);
  }

  const apiKey = getApiKey(request);
  if (!apiKey) {
    return respond({ error: "unauthorized", message: "Provide a valid YEMZY API key.", request_id: requestId }, 401);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: authentication, error: authenticationError } = await supabase.rpc(
    "authenticate_business_api_key",
    { p_api_key: apiKey, p_required_scope: null },
  );

  if (authenticationError) {
    console.error("Business API key verification failed", { requestId, code: authenticationError.code });
    return respond({ error: "authentication_service_unavailable", request_id: requestId }, 503);
  }

  if (!authentication) {
    return respond({ error: "unauthorized", message: "The API key is invalid, expired, or revoked.", request_id: requestId }, 401);
  }

  if (authentication.rate_limited === true) {
    const retryAfter = Number(authentication.retry_after_seconds) || 60;
    return respond({ error: "rate_limit_exceeded", retry_after_seconds: retryAfter, request_id: requestId }, 429, {
      "Retry-After": String(retryAfter),
    });
  }

  const businessId = authentication.business_id as string | undefined;
  const scopes = authentication.scopes;

  if (!businessId || !Array.isArray(scopes)) {
    return respond({ error: "invalid_api_key_context", request_id: requestId }, 401);
  }

  const pathname = new URL(request.url).pathname;
  const functionPathIndex = pathname.indexOf("/business-api");
  const route = functionPathIndex >= 0
    ? pathname.slice(functionPathIndex + "/business-api".length) || "/"
    : pathname;

  try {
    if (route === "/v1/business") {
      if (!hasScopes(scopes, ["business.view"])) {
        return respond({ error: "insufficient_scope", required_scopes: ["business.view"], request_id: requestId }, 403);
      }

      const { data, error } = await supabase.rpc("api_get_business_profile", { p_business_id: businessId });
      if (error) throw error;
      if (!data) return respond({ error: "business_not_found", request_id: requestId }, 404);
      return respond({ data, request_id: requestId }, 200, {
        "X-RateLimit-Limit": String(authentication.rate_limit_per_minute ?? 60),
        "X-RateLimit-Remaining": String(authentication.rate_limit_remaining ?? 0),
      });
    }

    if (route === "/v1/employees") {
      if (!hasScopes(scopes, ["employees.view"])) {
        return respond({ error: "insufficient_scope", required_scopes: ["employees.view"], request_id: requestId }, 403);
      }

      const url = new URL(request.url);
      const limitValue = url.searchParams.get("limit") ?? "100";
      const offsetValue = url.searchParams.get("offset") ?? "0";
      if (!/^\\d+$/.test(limitValue) || !/^\\d+$/.test(offsetValue)) {
        return respond({ error: "invalid_pagination", message: "limit and offset must be whole numbers.", request_id: requestId }, 400);
      }
      const limit = Number(limitValue);
      const offset = Number(offsetValue);
      if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500 || !Number.isSafeInteger(offset) || offset < 0 || offset > 100000) {
        return respond({ error: "invalid_pagination", message: "limit must be 1-500 and offset 0-100000.", request_id: requestId }, 400);
      }

      const { data, error } = await supabase.rpc("api_list_business_employees", {
        p_business_id: businessId,
        p_limit: limit,
        p_offset: offset,
      });
      if (error) throw error;
      return respond({
        data: data?.items ?? [],
        total: data?.total ?? 0,
        limit,
        offset,
        request_id: requestId,
      }, 200, {
        "X-RateLimit-Limit": String(authentication.rate_limit_per_minute ?? 60),
        "X-RateLimit-Remaining": String(authentication.rate_limit_remaining ?? 0),
      });
    }

    if (route === "/v1/payroll/summary") {
      const requiredScopes = ["payroll.view", "salary.view"];
      if (!hasScopes(scopes, requiredScopes)) {
        return respond({ error: "insufficient_scope", required_scopes: requiredScopes, request_id: requestId }, 403);
      }

      const url = new URL(request.url);
      const periodStart = url.searchParams.get("from");
      const periodEnd = url.searchParams.get("to");
      const datePattern = /^\d{4}-\d{2}-\d{2}$/;
      if (!periodStart || !periodEnd || !datePattern.test(periodStart) || !datePattern.test(periodEnd)) {
        return respond({ error: "invalid_period", message: "Provide from and to dates in YYYY-MM-DD format.", request_id: requestId }, 400);
      }

      const { data, error } = await supabase.rpc("api_get_payroll_summary", {
        p_business_id: businessId,
        p_period_start: periodStart,
        p_period_end: periodEnd,
      });
      if (error) {
        if (error.code === "22023") {
          return respond({ error: "invalid_period", message: error.message, request_id: requestId }, 400);
        }
        throw error;
      }
      return respond({ data, request_id: requestId }, 200, {
        "X-RateLimit-Limit": String(authentication.rate_limit_per_minute ?? 60),
        "X-RateLimit-Remaining": String(authentication.rate_limit_remaining ?? 0),
      });
    }

    return respond({
      error: "not_found",
      available_endpoints: ["GET /v1/business", "GET /v1/employees", "GET /v1/payroll/summary?from=YYYY-MM-DD&to=YYYY-MM-DD"],
      request_id: requestId,
    }, 404);
  } catch (error) {
    console.error("Business API request failed", {
      requestId,
      message: error instanceof Error ? error.message : "Unknown error",
    });
    return respond({ error: "internal_error", request_id: requestId }, 500);
  }
});
