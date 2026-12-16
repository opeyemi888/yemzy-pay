
/*
 * YEMZY PAY — Central Authentication Module
 * File: js/auth.js
 *
 * Uses Supabase Auth and the public publishable key.
 * Never place a Supabase service-role or secret key here.
 *
 * IMPORTANT:
 * Frontend redirects are for user experience only.
 * They are NOT authorization or security boundaries.
 * Supabase Row Level Security (RLS) must enforce
 * access to protected data.
 */

(function () {
  "use strict";

  // ----------------------------------------
  // 1. SUPABASE CONFIGURATION
  // ----------------------------------------

  const SUPABASE_URL =
    "https://ufvgojmafmmwgfuohxph.supabase.co";

  const SUPABASE_PUBLISHABLE_KEY =
    "sb_publishable_YQsPwqtX1uoPExxo3kY0fw_Sp7HHMxy";

  // Development-only allowlist for the founder and the second controlled test account.
  // This grants developer-mode UI access only; database permissions still apply.
  const DEVELOPER_EMAILS = new Set([
    "opeyemirufai884@gmail.com",
    "rufaimuhammed234@gmail.com"
  ]);

  // Keep in sync with js/setup.js and js/dashboard.js.
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";

  let supabaseClient = null;

  // ----------------------------------------
  // 2. CENTRAL SUPABASE CLIENT
  // ----------------------------------------

  function getSupabaseClient() {
    if (supabaseClient) {
      return supabaseClient;
    }

    if (
      !window.supabase ||
      typeof window.supabase.createClient !== "function"
    ) {
      throw new Error(
        "Supabase library is not loaded. Load Supabase JS v2 before auth.js."
      );
    }

    supabaseClient = window.supabase.createClient(
      SUPABASE_URL,
      SUPABASE_PUBLISHABLE_KEY
    );

    return supabaseClient;
  }

  // ----------------------------------------
  // 3. SESSION MANAGEMENT
  // ----------------------------------------

  async function getSession() {
    const client = getSupabaseClient();

    const { data, error } = await client.auth.getSession();

    if (error) {
      throw error;
    }

    return data.session || null;
  }

  // ----------------------------------------
  // 4. PROTECTED PAGE CHECK
  // ----------------------------------------

  function redirectToLoginPreservingInvitation() {
    const current = new URL(window.location.href);
    const isInvitationPage = /\/team-invitation\.html$/i.test(current.pathname);
    const loginUrl = new URL("./login.html", current);
    if (isInvitationPage) {
      loginUrl.searchParams.set("returnTo", current.pathname + current.search);
    }
    window.location.replace(loginUrl.toString());
  }

  async function requireAuth() {
    try {
      const session = await getSession();

      if (!session) {
        redirectToLoginPreservingInvitation();
        return null;
      }

      if (!isDeveloperEmail(session.user?.email)) {
        try {
          await getSupabaseClient().auth.signOut({ scope: "local" });
        } catch (signOutError) {
          console.warn("Could not clear the local restricted session:", signOutError);
        }

        window.location.replace("maintenance.html");
        return null;
      }

      return session;
    } catch (error) {
      console.error("Session check failed:", error);

      window.location.replace("login.html");
      return null;
    }
  }

  // ----------------------------------------
  // 5. LOGOUT
  // ----------------------------------------

  async function logout() {
    const client = getSupabaseClient();

    const { error } = await client.auth.signOut();

    if (error) {
      throw error;
    }

    // Keep the last selected business so this user returns to the same workspace after login.
    window.location.replace("login.html");
  }

  // ----------------------------------------
  // 6. INPUT VALIDATION
  // ----------------------------------------

  function isDeveloperEmail(email) {
    return typeof email === "string" &&
      DEVELOPER_EMAILS.has(email.trim().toLowerCase());
  }

  function isValidEmail(email) {
    if (typeof email !== "string") {
      return false;
    }

    const normalizedEmail = email.trim();

    return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(
      normalizedEmail
    );
  }

  function isStrongPassword(password) {
    if (typeof password !== "string") {
      return false;
    }

    // Minimum 8 characters, at least one letter
    // and at least one number.
    return (
      password.length >= 8 &&
      /[A-Za-z]/.test(password) &&
      /[0-9]/.test(password)
    );
  }

  // ----------------------------------------
  // 7. AUTH ERROR MESSAGES
  // ----------------------------------------

  function getAuthErrorMessage(error) {
    if (!error) {
      return "Something went wrong. Please try again.";
    }

    const errorCode = String(error.code || "").toLowerCase();
    const errorMessage = String(error.message || "").toLowerCase();

    // Email sending rate limit.
    if (
      errorCode === "over_email_send_rate_limit" ||
      errorMessage.includes("email rate limit exceeded") ||
      errorMessage.includes("over_email_send_rate_limit")
    ) {
      return "Too many emails sent. Please wait and check your spam folder.";
    }

    // Never reveal whether an account exists.
    if (
      errorCode === "invalid_credentials" ||
      errorMessage.includes("invalid login credentials") ||
      errorMessage.includes("invalid credentials")
    ) {
      return "Invalid email or password. Please try again.";
    }

    return "Something went wrong. Please try again.";
  }

  // ----------------------------------------
  // 8. SHARED MESSAGE HELPER
  // ----------------------------------------

  function showMsg(element, message, type) {
    if (!element) return;

    element.textContent = message || "";
    element.className = "msg msg-" + (type || "error");
    element.setAttribute("role", "alert");
  }

  // ----------------------------------------
  // 9. PUBLIC YEMZY AUTH API
  // ----------------------------------------

  window.YemzyAuth = Object.freeze({
    getSupabaseClient,
    getSession,
    requireAuth,
    logout,
    isValidEmail,
    isDeveloperEmail,
    isStrongPassword,
    getAuthErrorMessage,
    showMsg
  });

})();
