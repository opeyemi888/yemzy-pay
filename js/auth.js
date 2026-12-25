/*
 * YEMZY PAY — Central Authentication Module
 * File: js/auth.js
 *
 * Uses Supabase Auth and the public publishable key.
 * Never place a Supabase service-role or secret key here.
 *
 * Frontend redirects are for user experience only.
 * Supabase Row Level Security (RLS) remains the data-security boundary.
 */
(function () {
  "use strict";

  const SUPABASE_URL = "https://ufvgojmafmmwgfuohxph.supabase.co";
  const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_YQsPwqtX1uoPExxo3kY0fw_Sp7HHMxy";

  // Development-only allowlist for founder preview UI.
  const DEVELOPER_EMAILS = new Set([
    "opeyemirufai884@gmail.com",
    "rufaimuhammed234@gmail.com"
  ]);

  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  const REAUTH_LOCK_KEY = "yemzy_pay_reauth_required";
  const RETURN_PATH_KEY = "yemzy_pay_auth_return_path";

  let supabaseClient = null;
  let backgroundLockTimer = null;
  let redirectInProgress = false;

  function getSupabaseClient() {
    if (supabaseClient) return supabaseClient;
    if (!window.supabase || typeof window.supabase.createClient !== "function") {
      throw new Error("Supabase library is not loaded. Load Supabase JS v2 before auth.js.");
    }
    supabaseClient = window.supabase.createClient(
      SUPABASE_URL,
      SUPABASE_PUBLISHABLE_KEY,
      { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } }
    );
    return supabaseClient;
  }

  // Background re-authentication has been retired. A valid Supabase session
  // remains active while the user navigates normally inside YEMZY PAY.
  function isReauthRequired() {
    return false;
  }

  function setReauthRequired(value) {
    try {
      if (value) localStorage.setItem(REAUTH_LOCK_KEY, "1");
      else localStorage.removeItem(REAUTH_LOCK_KEY);
    } catch (_) {}
  }

  function clearReauthLock() {
    setReauthRequired(false);
    try { sessionStorage.removeItem(RETURN_PATH_KEY); } catch (_) {}
  }

  async function getSession() {
    const client = getSupabaseClient();
    let lastError = null;

    // A brief storage/lock hiccup must not be mistaken for a signed-out user.
    for (let attempt = 0; attempt < 2; attempt += 1) {
      try {
        const { data, error } = await client.auth.getSession();
        if (error) throw error;
        return data.session || null;
      } catch (error) {
        lastError = error;
        if (attempt === 0) {
          await new Promise(resolve => setTimeout(resolve, 250));
        }
      }
    }

    throw lastError || new Error("Unable to read the current session.");
  }

  function appBasePath() {
    return new URL("./", window.location.href).pathname;
  }

  function currentAppReturnPath() {
    return window.location.pathname + window.location.search + window.location.hash;
  }

  function saveReturnPath(path) {
    try {
      const target = new URL(path, window.location.origin);
      const base = appBasePath();
      if (target.origin !== window.location.origin || !target.pathname.startsWith(base)) return;
      sessionStorage.setItem(RETURN_PATH_KEY, target.pathname + target.search + target.hash);
    } catch (_) {}
  }

  function redirectToLoginPreservingReturn() {
    if (redirectInProgress) return;
    redirectInProgress = true;
    const current = new URL(window.location.href);
    const path = current.pathname + current.search + current.hash;
    const loginUrl = new URL("./login.html", current);
    const isLogin = /\/login\.html$/i.test(current.pathname);
    if (!isLogin) {
      saveReturnPath(path);
      loginUrl.searchParams.set("returnTo", path);
    }
    window.location.replace(loginUrl.toString());
  }

  // Visitors without an account/session should be returned to the public
  // landing page, not forced into the login form just for browsing.
  // Protected app data remains behind the session check and Supabase RLS.
  function redirectToPublicLanding() {
    if (redirectInProgress) return;
    redirectInProgress = true;
    const current = new URL(window.location.href);
    const path = current.pathname + current.search + current.hash;
    saveReturnPath(path);
    const landingUrl = new URL("./index.html", current);
    landingUrl.searchParams.set("signin", "available");
    window.location.replace(landingUrl.toString());
  }

  async function signOutLocalSession() {
    try {
      await getSupabaseClient().auth.signOut({ scope: "local" });
    } catch (error) {
      console.warn("Local session could not be cleared immediately:", error);
    }
  }

  async function requireAuth() {
    try {
      const session = await getSession();
      if (!session) {
        redirectToPublicLanding();
        return null;
      }
      return session;
    } catch (error) {
      // A network/storage read failure is not proof that the user signed out.
      // Keep the current page in place; feature RPCs remain protected by RLS.
      console.error("Session check temporarily unavailable:", error);
      return null;
    }
  }

  async function logout() {
    const { error } = await getSupabaseClient().auth.signOut();
    if (error) throw error;
    setReauthRequired(false);
    try { sessionStorage.removeItem(RETURN_PATH_KEY); } catch (_) {}
    window.location.replace("./login.html");
  }

  async function signInWithGoogle() {
    const client = getSupabaseClient();
    const current = new URL(window.location.href);
    const loginUrl = new URL("./login.html", current);
    const returnTo = current.searchParams.get("returnTo");
    if (returnTo) loginUrl.searchParams.set("returnTo", returnTo);

    return client.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: loginUrl.toString(),
        queryParams: { prompt: "select_account" },
        scopes: "openid email profile"
      }
    });
  }

  function clearUserScopedCache() {
    try {
      localStorage.removeItem(SELECTED_BUSINESS_KEY);
      localStorage.removeItem("yemzy_pay_last_plan");
      localStorage.removeItem("yemzy_pay_last_user_id");
      sessionStorage.removeItem(RETURN_PATH_KEY);
    } catch (_) {}
  }

  let observedUserId = null;
  try { observedUserId = localStorage.getItem("yemzy_pay_last_user_id"); } catch (_) {}
  try {
    getSupabaseClient().auth.onAuthStateChange((event, session) => {
      const nextUserId = session && session.user ? session.user.id : null;
      if (observedUserId && nextUserId && observedUserId !== nextUserId) {
        clearUserScopedCache();
      }
      if (event === "SIGNED_OUT") clearUserScopedCache();
      observedUserId = nextUserId;
    });
  } catch (error) {
    console.warn("Auth state cache listener could not start:", error);
  }

  function isPublicAuthPage() {
    const path = window.location.pathname;
    return /\/(?:index|maintenance|login|register|forgot-password|reset-password)\.html$/i.test(path);
  }

  // Kept as a compatibility shim for existing page scripts. Navigation no
  // longer needs to be marked because it cannot trigger a re-authentication.
  function markInternalNavigation() {
    clearReauthLock();
  }

  // No visibilitychange/freeze lock: page navigation and app backgrounding
  // must not invalidate an otherwise valid signed-in session.

  function enforceProtectedPage() {
    if (isPublicAuthPage()) return;
    // Every page that loads this central module gets the same session gate,
    // including pages whose feature script has no separate guard.
    requireAuth();
  }

  // Re-check protected pages restored from the browser back/forward cache.
  window.addEventListener("pageshow", event => {
    if (event.persisted && !isPublicAuthPage()) requireAuth();
  });

  function isDeveloperEmail(email) {
    return typeof email === "string" && DEVELOPER_EMAILS.has(email.trim().toLowerCase());
  }

  function isValidEmail(email) {
    return typeof email === "string" && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim());
  }

  function isStrongPassword(password) {
    return typeof password === "string" &&
      password.length >= 8 && /[A-Za-z]/.test(password) && /[0-9]/.test(password);
  }

  function getAuthErrorMessage(error) {
    if (!error) return "Something went wrong. Please try again.";
    const code = String(error.code || "").toLowerCase();
    const message = String(error.message || "").toLowerCase();
    if (code === "over_email_send_rate_limit" ||
        message.includes("email rate limit exceeded") ||
        message.includes("over_email_send_rate_limit")) {
      return "Too many emails sent. Please wait and check your spam folder.";
    }
    if (code === "invalid_credentials" ||
        message.includes("invalid login credentials") ||
        message.includes("invalid credentials")) {
      return "Invalid email or password. Please try again.";
    }
    return "Something went wrong. Please try again.";
  }

  function showMsg(element, message, type) {
    if (!element) return;
    element.textContent = message || "";
    element.className = "msg msg-" + (type || "error");
    element.setAttribute("role", "alert");
  }

  // Authentication is enforced by real Supabase session checks on protected pages.

  window.YemzyAuth = Object.freeze({
    getSupabaseClient,
    getSession,
    signInWithGoogle,
    requireAuth,
    logout,
    isReauthRequired,
    clearReauthLock,
    saveReturnPath,
    markInternalNavigation,
    isValidEmail,
    isDeveloperEmail,
    isStrongPassword,
    getAuthErrorMessage,
    showMsg
  });

  enforceProtectedPage();
})();
