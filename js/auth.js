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
  const BACKGROUND_AT_KEY = "yemzy_pay_backgrounded_at";
  const BACKGROUND_TIMEOUT_MS = 10 * 60 * 1000;

  let supabaseClient = null;
  let redirectInProgress = false;
  let expiryCheckInProgress = false;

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

  async function getSession() {
    const client = getSupabaseClient();
    let lastError = null;

    // Retry once for brief browser storage/lock contention.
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

  function isReauthRequired() {
    try {
      const backgroundedAt = Number(localStorage.getItem(BACKGROUND_AT_KEY));
      return Number.isFinite(backgroundedAt) &&
        backgroundedAt > 0 &&
        Date.now() - backgroundedAt >= BACKGROUND_TIMEOUT_MS;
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
    try {
      sessionStorage.removeItem(RETURN_PATH_KEY);
      localStorage.removeItem(BACKGROUND_AT_KEY);
    } catch (_) {}
  }

  async function expireBackgroundSession() {
    if (expiryCheckInProgress) return;
    expiryCheckInProgress = true;
    setReauthRequired(true);
    clearUserScopedCache();
    try {
      await getSupabaseClient().auth.signOut({ scope: "local" });
    } catch (error) {
      console.warn("Expired local session could not be cleared immediately:", error);
    }
    try { localStorage.removeItem(BACKGROUND_AT_KEY); } catch (_) {}
    redirectToLoginPreservingReturn();
  }

  async function checkBackgroundSession() {
    if (!isReauthRequired()) {
      try { localStorage.removeItem(BACKGROUND_AT_KEY); } catch (_) {}
      return true;
    }
    await expireBackgroundSession();
    return false;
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

  let invitationPromptUserId = null;
  let invitationPromptInFlight = false;
  function dismissedInvitationIds(userId) {
    try { return new Set(JSON.parse(sessionStorage.getItem("yemzy_team_invite_dismissed:" + userId) || "[]")); } catch (_) { return new Set(); }
  }
  function saveDismissedInvitationIds(userId, ids) {
    try { sessionStorage.setItem("yemzy_team_invite_dismissed:" + userId, JSON.stringify(Array.from(ids))); } catch (_) {}
  }
  async function showPendingTeamInvitationPrompt(session) {
    const user=session&&session.user;
    if(!user||!user.id||invitationPromptInFlight||invitationPromptUserId===user.id)return;
    invitationPromptInFlight=true;invitationPromptUserId=user.id;
    try{
      const client=getSupabaseClient();
      const {data,error}=await client.rpc("get_my_pending_business_invitations");
      if(error)throw error;
      const dismissed=dismissedInvitationIds(user.id);
      const pending=(Array.isArray(data)?data:[]).filter(item=>!dismissed.has(item.invitation_id));
      if(!pending.length||!document.body)return;
      const overlay=document.createElement("div");overlay.setAttribute("role","presentation");
      overlay.style.cssText="position:fixed;inset:0;z-index:100000;background:rgba(8,20,36,.68);display:flex;align-items:center;justify-content:center;padding:18px;overflow:auto";
      const panel=document.createElement("section");panel.setAttribute("role","dialog");panel.setAttribute("aria-modal","true");panel.setAttribute("aria-labelledby","yemzyTeamInviteTitle");
      panel.style.cssText="width:min(520px,100%);max-height:min(88vh,760px);overflow:auto;background:var(--surface,#fff);color:var(--text,#263445);border:1px solid #dce5ee;border-radius:20px;padding:22px;box-shadow:0 24px 80px rgba(0,0,0,.28);font-family:Inter,system-ui,sans-serif";
      const title=document.createElement("h2");title.id="yemzyTeamInviteTitle";title.textContent="You have a team invitation";title.style.cssText="margin:0 0 6px;font-size:22px;color:var(--heading,#142B4A)";
      const intro=document.createElement("p");intro.textContent="A business has invited you to join its YEMZY PAY team. Review the details below.";intro.style.cssText="margin:0 0 16px;line-height:1.5;color:var(--muted,#64748b)";
      const list=document.createElement("div");list.style.cssText="display:grid;gap:12px";
      let acceptedAny=false;
      const later=document.createElement("button");later.type="button";later.textContent="Not now — keep it in Notifications";later.style.cssText="width:100%;margin-top:16px;border:1px solid #cbd5e1;border-radius:10px;padding:12px;background:transparent;color:inherit;font-weight:700";
      const close=()=>overlay.remove();
      pending.forEach(invite=>{
        const card=document.createElement("article");card.style.cssText="border:1px solid #dce5ee;border-radius:14px;padding:15px;display:grid;gap:8px";
        const business=document.createElement("strong");business.textContent=invite.business_name||"YEMZY PAY business";business.style.cssText="font-size:17px;color:var(--heading,#142B4A)";
        const detail=document.createElement("p");detail.textContent="Invited by "+(invite.inviter_name||"Business owner")+" · "+(invite.display_name||"Team member");detail.style.cssText="margin:0;line-height:1.45";
        const role=document.createElement("p");role.textContent="Assigned role: "+(invite.role_name||"Role to be confirmed")+(invite.branch_name?" · "+invite.branch_name:"")+(invite.department_name?" · "+invite.department_name:"");role.style.cssText="margin:0;color:var(--muted,#64748b);font-size:14px";
        const actions=document.createElement("div");actions.style.cssText="display:flex;gap:10px;flex-wrap:wrap;margin-top:4px";
        const respond=async(decision,button)=>{
          button.disabled=true;
          try{
            const {data:result,error:responseError}=await client.rpc("respond_to_business_invitation_v1",{p_invitation_id:invite.invitation_id,p_decision:decision});
            if(responseError)throw responseError;
            if(result&&result.status==="accepted"){acceptedAny=true;try{localStorage.setItem("yemzy_pay_selected_business_id:"+user.id,invite.business_id);localStorage.setItem("yemzy_pay_selected_business_id",invite.business_id);}catch(_){}}
            dismissed.add(invite.invitation_id);saveDismissedInvitationIds(user.id,dismissed);card.remove();
            if(!list.children.length){close();if(acceptedAny)window.location.reload();}
          }catch(e){button.disabled=false;button.textContent=decision==="accepted"?"Try accepting again":"Try declining again";console.warn("YEMZY PAY invitation response failed:",e);}
        };
        const accept=document.createElement("button");accept.type="button";accept.textContent="Accept invitation";accept.style.cssText="flex:1;min-width:130px;border:0;border-radius:10px;padding:12px;background:#0F9D75;color:#fff;font-weight:700";accept.addEventListener("click",()=>respond("accepted",accept));
        const reject=document.createElement("button");reject.type="button";reject.textContent="Reject";reject.style.cssText="border:1px solid #d7a3a3;border-radius:10px;padding:12px;background:transparent;color:#a12d2d;font-weight:700";reject.addEventListener("click",()=>respond("rejected",reject));
        actions.append(accept,reject);card.append(business,detail,role,actions);list.appendChild(card);
      });
      later.addEventListener("click",()=>{pending.forEach(item=>dismissed.add(item.invitation_id));saveDismissedInvitationIds(user.id,dismissed);close();if(acceptedAny)window.location.reload();});
      panel.append(title,intro,list,later);overlay.appendChild(panel);document.body.appendChild(overlay);
    }catch(error){console.warn("YEMZY PAY team invitations could not be checked:",error);}
    finally{invitationPromptInFlight=false;}
  }

  async function requireAuth() {
    try {
      if (!(await checkBackgroundSession())) return null;
      const session = await getSession();
      if (!session) {
        redirectToPublicLanding();
        return null;
      }
      showPendingTeamInvitationPrompt(session).catch(error => console.warn("Team invitation prompt failed:", error));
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
    clearReauthLock();
    clearUserScopedCache();
    window.location.replace("./login.html");
  }

  async function signInWithGoogle() {
    const client = getSupabaseClient();
    const current = new URL(window.location.href);
    const returnTo = current.searchParams.get("returnTo");
    const isInstalledApp =
      (window.matchMedia && window.matchMedia("(display-mode: standalone)").matches) ||
      window.navigator.standalone === true;

    // Installed YEMZY PAY keeps its OAuth return inside its own PWA scope.
    // A normal website tab returns through the sibling callback page, which
    // is deliberately outside /dev/ so Android cannot route that callback
    // straight into the development WebAPK.
    const callbackUrl = isInstalledApp
      ? new URL("./login.html", current)
      : new URL("../auth-callback.html", current);

    if (returnTo) callbackUrl.searchParams.set("returnTo", returnTo);
    if (!isInstalledApp) {
      callbackUrl.searchParams.set("next", current.pathname);
    }

    return await client.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: callbackUrl.toString(),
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

  function enforceProtectedPage() {
    if (isPublicAuthPage()) return;
    // Every page that loads this central module gets the same session gate,
    // including pages whose feature script has no separate guard.
    requireAuth();
  }

  // A backgrounded/closed app gets a 10-minute grace period. Ordinary
  // navigation inside YEMZY PAY does not start the timer; the document must
  // actually become hidden (for example, app switch or app close).
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "hidden") {
      try {
        if (!localStorage.getItem(BACKGROUND_AT_KEY)) {
          localStorage.setItem(BACKGROUND_AT_KEY, String(Date.now()));
        }
      } catch (_) {}
      return;
    }
    if (document.visibilityState === "visible") {
      checkBackgroundSession().then(valid => {
        if (valid && !isPublicAuthPage()) requireAuth();
      }).catch(error => console.warn("Background session check failed:", error));
    }
  });

  // Re-check protected pages when the app is resumed or restored from bfcache.
  window.addEventListener("pageshow", () => {
    if (!isPublicAuthPage()) {
      checkBackgroundSession().then(valid => {
        if (valid) requireAuth();
      }).catch(error => console.warn("Resume session check failed:", error));
    }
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
    if (code === "popup_blocked") {
      return "Allow pop-ups for YEMZY PAY in Chrome to continue Google sign-in without opening the installed app.";
    }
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
