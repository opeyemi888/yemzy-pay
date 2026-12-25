(function () {
  "use strict";

  const FOUNDER = "f8c089b9-dfdc-4c85-a4fb-13cbfca621c1";
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  const LAST_USER_KEY = "yemzy_pay_last_user_id";
  const authPage = /\/(login|register|forgot-password|reset-password)\.html$/.test(location.pathname);
  const allowed = new Set(["free", "starter", "professional", "business"]);
  let activeUser = null;

  function selectedBusiness(userId, list) {
    const saved = localStorage.getItem(SELECTED_BUSINESS_KEY + ":" + userId) ||
      localStorage.getItem(SELECTED_BUSINESS_KEY);
    return list.find(item => item.business_id === saved) || list[0] || null;
  }

  function setPlan(plan) {
    const value = String(plan || "").toLowerCase();
    if (!allowed.has(value)) return;
    document.documentElement.dataset.plan = value;
    document.documentElement.dataset.planSource = "server";
  }

  function addMenuLinks() {
    const drawer = document.getElementById("sideMenu");
    if (!drawer) return;
    const account = Array.from(drawer.querySelectorAll(".drawer-section"))
      .find(item => /ACCOUNT & SUPPORT/i.test(item.textContent));
    if (!account) return;

    if (!account.querySelector("[data-yp-subscription-link]")) {
      const link = document.createElement("a");
      link.className = "drawer-item";
      link.href = "subscription.html?source=settings";
      link.dataset.ypSubscriptionLink = "1";
      link.innerHTML = '<span class="drawer-label">✦ Subscription & Plans</span>';
      const anchor = account.querySelector(".notification-drawer-link");
      account.insertBefore(link, anchor || account.firstChild);
    }

    if (activeUser === FOUNDER && !account.querySelector("[data-yp-preview-link]")) {
      const link = document.createElement("a");
      link.className = "drawer-item";
      link.href = "plan-preview.html";
      link.dataset.ypPreviewLink = "1";
      link.innerHTML = '<span class="drawer-label">◈ Plan Design Preview</span>';
      const subscription = account.querySelector("[data-yp-subscription-link]");
      account.insertBefore(link, subscription ? subscription.nextSibling : null);
    }
  }

  function loadPremiumUiStyles() {
    [
      ["polish", "./assets/plan-ui-polish.css"],
      ["workspace", "./assets/premium-workspace.css"]
    ].forEach(([name, href]) => {
      if (document.querySelector('link[data-yp-premium-ui="' + name + '"]')) return;
      const link = document.createElement("link");
      link.rel = "stylesheet";
      link.href = href;
      link.dataset.ypPremiumUi = name;
      document.head.appendChild(link);
    });
  }

  function loadSharedVisualFoundation() {
    const page = location.pathname.split("/").pop() || "";
    // The billing page and bulk-import workspace are deliberately protected
    // from this shared presentation rollout.
    if (/^(subscription|bulk-registration|bulk-registration-workspace|bulk-import-reports|dev-admin-bootstrap|dev-business-plan-assignment|dev-plan-entitlements)\.html$/i.test(page)) return;
    if (document.querySelector('link[data-yp-visual-foundation]')) return;
    const link = document.createElement("link");
    link.rel = "stylesheet";
    link.href = "./assets/global-visual-foundation.css?v=20261225-foundation-1";
    link.dataset.ypVisualFoundation = "1";
    document.head.appendChild(link);
  }

  function loadPremiumStylesForActivePlan() {
    const plan = document.documentElement.dataset.plan;
    if (plan === "professional" || plan === "business") loadPremiumUiStyles();
  }

  async function init() {
    // Never paint a plan from a previous visit or previously selected business.
    // The visual plan is applied only after this page's server entitlement check.
    delete document.documentElement.dataset.plan;
    delete document.documentElement.dataset.planSource;

    if (authPage) {
      // Authentication screens use only the last server-confirmed plan for the
      // most recently signed-in account; this is presentation, never access control.
      try {
        const lastUserId = localStorage.getItem(LAST_USER_KEY);
        const cachedPlan = localStorage.getItem("yemzy_pay_last_plan_display") ||
          (lastUserId && localStorage.getItem("yemzy_pay_last_plan:" + lastUserId));
        if (cachedPlan) {
          setPlan(cachedPlan);
          loadPremiumStylesForActivePlan();
        }
      } catch (_) {}
      loadSharedVisualFoundation();
      return;
    }
    if (!window.YemzyAuth || typeof window.YemzyAuth.getSession !== "function") return;

    try {
      const session = await window.YemzyAuth.getSession();
      const user = session && session.user;
      if (!user) return;

      activeUser = user.id;
      try { localStorage.setItem(LAST_USER_KEY, user.id); } catch (_) {}

      const client = window.YemzyAuth.getSupabaseClient();
      if (!client) return;

      const { data: businesses, error: businessesError } = await client.rpc("get_my_businesses");
      if (businessesError || !Array.isArray(businesses) || !businesses.length) return;

      const business = selectedBusiness(user.id, businesses);
      if (!business) return;

      const { data: entitlements, error: entitlementError } = await client.rpc(
        "get_business_entitlements",
        { p_business_id: business.business_id }
      );
      if (entitlementError || !entitlements) return;

      setPlan(entitlements.plan_code);
      try {
        const confirmedPlan = String(entitlements.plan_code).toLowerCase();
        localStorage.setItem("yemzy_pay_last_plan:" + user.id, confirmedPlan);
        localStorage.setItem("yemzy_pay_last_plan_display", confirmedPlan);
      } catch (_) {}
      loadPremiumStylesForActivePlan();
      loadSharedVisualFoundation();
      addMenuLinks();

      const drawer = document.getElementById("sideMenu");
      if (drawer) new MutationObserver(addMenuLinks).observe(drawer, {
        childList: true,
        subtree: true
      });
    } catch (error) {
      console.warn("YEMZY PAY appearance: the current plan could not be confirmed.", error);
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }

  window.YemzyPlanAppearance = {
    refresh: init,
    setPreview: setPlan,
    clearPreview: function () {
      delete document.documentElement.dataset.plan;
      delete document.documentElement.dataset.planSource;
      init();
    }
  };
})();
