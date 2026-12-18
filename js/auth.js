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
  const BACKGROUND_LOCK_DELAY_MS = 1000;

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
      SUPABASE_PUBLISHABLE_KEY
    );
    return supabaseClient;
  }

  function isReauthRequired() {
    try {
      return localStorage.getItem(REAUTH_LOCK_KEY) === "1";
    } catch (_) {
      return false;
    }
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
    if (isReauthRequired()) return null;
    const { data, error } = await getSupabaseClient().auth.getSession();
    if (error) throw error;
    return data.session || null;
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

  async function signOutLocalSession() {
    try {
      await getSupabaseClient().auth.signOut({ scope: "local" });
    } catch (error) {
      console.warn("Local session could not be cleared immediately:", error);
    }
  }

  async function requireAuth() {
    if (isReauthRequired()) {
      await signOutLocalSession();
      redirectToLoginPreservingReturn();
      return null;
    }
    try {
      const session = await getSession();
      if (!session) {
        redirectToLoginPreservingReturn();
        return null;
      }
      return session;
    } catch (error) {
      console.error("Session check failed:", error);
      redirectToLoginPreservingReturn();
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

  function isPublicAuthPage() {
    const path = window.location.pathname;
    return /\/(?:index|maintenance|login|register|forgot-password|reset-password)\.html$/i.test(path);
  }

  function installBackgroundLock() {
    document.addEventListener("visibilitychange", function () {
      if (document.visibilityState === "hidden") {
        if (backgroundLockTimer) clearTimeout(backgroundLockTimer);
        backgroundLockTimer = setTimeout(async function () {
          backgroundLockTimer = null;
          if (document.visibilityState !== "hidden") return;
          try {
            const { data, error } = await getSupabaseClient().auth.getSession();
            if (!error && data.session) {
              saveReturnPath(currentAppReturnPath());
              setReauthRequired(true);
            }
          } catch (error) {
            console.warn("Background session check could not complete:", error);
          }
        }, BACKGROUND_LOCK_DELAY_MS);
        return;
      }

      if (backgroundLockTimer) {
        clearTimeout(backgroundLockTimer);
        backgroundLockTimer = null;
      }

      if (document.visibilityState === "visible" && isReauthRequired() && !isPublicAuthPage()) {
        requireAuth();
      }
    });

    // Normal same-tab navigation unloads the page before the background timer
    // can lock the session. This prevents ordinary in-app links from locking it.
    window.addEventListener("pagehide", function () {
      if (backgroundLockTimer) {
        clearTimeout(backgroundLockTimer);
        backgroundLockTimer = null;
      }
    });
  }

  function enforceProtectedPage() {
    if (isPublicAuthPage()) return;
    // Every page that loads this central module gets the same session gate,
    // including pages whose feature script has no separate guard.
    requireAuth();
  }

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

  installBackgroundLock();

  window.YemzyAuth = Object.freeze({
    getSupabaseClient,
    getSession,
    requireAuth,
    logout,
    isReauthRequired,
    clearReauthLock,
    saveReturnPath,
    isValidEmail,
    isDeveloperEmail,
    isStrongPassword,
    getAuthErrorMessage,
    showMsg
  });

  enforceProtectedPage();
})();
