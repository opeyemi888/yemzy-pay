(function () {
  "use strict";

  const KEY = "yemzy_pay_appearance";
  const LEGACY_MIGRATION_KEY = "yemzy_pay_appearance_migrated_v1";
  const LAST_USER_KEY = "yemzy_pay_last_user_id";
  const valid = value => value === "dark" || value === "light";
  const authPage = /\/(login|register|forgot-password|reset-password)\.html$/.test(location.pathname);
  const loginPage = /\/login\.html$/.test(location.pathname);
  let currentUserId = null;

  function userThemeKey(userId = currentUserId) {
    return userId ? KEY + ":" + userId : null;
  }
  function pendingChoiceKey(userId) {
    return "yemzy_pay_theme_onboarding_pending:" + userId;
  }
  function read() {
    if (!currentUserId) return null;
    try {
      const value = localStorage.getItem(userThemeKey());
      return valid(value) ? value : null;
    } catch (_) { return null; }
  }
  function savedLoginTheme() {
    // Auth/onboarding pages honour the last account's saved appearance.
    // First-time visitors without a saved account preference remain in Light mode.
    try {
      const lastUserId = localStorage.getItem(LAST_USER_KEY);
      if (!lastUserId) return "light";
      const saved = localStorage.getItem(userThemeKey(lastUserId));
      return valid(saved) ? saved : "light";
    } catch (_) { return "light"; }
  }
  function apply(theme) {
    const selected = valid(theme) ? theme : "light";
    document.documentElement.setAttribute("data-theme", selected);
    document.documentElement.style.colorScheme = selected;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute("content", selected === "dark" ? "#0B1422" : "#FFFFFF");
    document.querySelectorAll("img[data-theme-logo]").forEach(img => {
      const lightLogo = img.getAttribute("data-light-src");
      const darkLogo = img.getAttribute("data-dark-src");
      const fixedTheme = img.getAttribute("data-theme-fixed");
      const logoSource = fixedTheme === "dark" ? darkLogo
        : fixedTheme === "light" ? lightLogo
        : selected === "dark" ? darkLogo : lightLogo;
      if (logoSource && img.getAttribute("src") !== logoSource) img.setAttribute("src", logoSource);
    });
    document.querySelectorAll("[data-appearance-choice]").forEach(button => {
      button.setAttribute("aria-pressed", String(button.dataset.appearanceChoice === selected));
    });
  }
  function save(theme) {
    if (!valid(theme) || !currentUserId) return false;
    try { localStorage.setItem(userThemeKey(), theme); } catch (_) {}
    apply(theme);
    return true;
  }

  // Authentication screens stay light for new accounts. Returning users see
  // the last authenticated account's saved theme on the login screen.
  apply(savedLoginTheme());

  function buildMenuControls() {
    const drawer = document.getElementById("sideMenu");
    if (!drawer || drawer.querySelector(".appearance-section")) return;
    const section = document.createElement("section");
    section.className = "appearance-section";
    section.setAttribute("aria-label", "Appearance");
    section.innerHTML = '<h2>APPEARANCE</h2><div class="appearance-controls"><button type="button" class="appearance-choice" data-appearance-choice="light" aria-pressed="false">☀ Light</button><button type="button" class="appearance-choice" data-appearance-choice="dark" aria-pressed="false">☾ Dark</button></div>';
    const account = Array.from(drawer.querySelectorAll(".drawer-section")).find(el => /ACCOUNT & SUPPORT/i.test(el.textContent));
    if (account) account.parentNode.insertBefore(section, account);
    else drawer.appendChild(section);
    section.addEventListener("click", event => {
      const button = event.target.closest("[data-appearance-choice]");
      if (button) save(button.dataset.appearanceChoice);
    });
    apply(read() || "light");
  }

  function showFirstChoiceIfNeeded() {
    if (!/dashboard\.html$/.test(location.pathname) || !currentUserId) return;
    let pending = false;
    try { pending = localStorage.getItem(pendingChoiceKey(currentUserId)) === "1"; } catch (_) {}
    if (!pending) return;

    const backdrop = document.createElement("div");
    backdrop.className = "appearance-modal-backdrop";
    backdrop.setAttribute("role", "dialog");
    backdrop.setAttribute("aria-modal", "true");
    backdrop.setAttribute("aria-labelledby", "appearanceTitle");
    backdrop.innerHTML = '<div class="appearance-modal"><h1 id="appearanceTitle">Make YEMZY yours.</h1><p>Choose how you would like YEMZY PAY to look. You can change this anytime from the menu.</p><div class="appearance-modal-options"><button type="button" class="appearance-choice" data-first-choice="light" aria-pressed="false">☀ Light mode<span>Bright, clean and familiar</span></button><button type="button" class="appearance-choice" data-first-choice="dark" aria-pressed="false">☾ Dark mode<span>Easy on the eyes</span></button></div><button type="button" class="appearance-continue" disabled>Continue to dashboard</button></div>';
    document.body.appendChild(backdrop);
    let chosen = null;
    const continueButton = backdrop.querySelector(".appearance-continue");
    backdrop.addEventListener("click", event => {
      const choice = event.target.closest("[data-first-choice]");
      if (!choice) return;
      chosen = choice.dataset.firstChoice;
      backdrop.querySelectorAll("[data-first-choice]").forEach(button => {
        button.setAttribute("aria-pressed", String(button === choice));
      });
      apply(chosen);
      continueButton.disabled = false;
    });
    continueButton.addEventListener("click", () => {
      if (!chosen) return;
      save(chosen);
      try { localStorage.removeItem(pendingChoiceKey(currentUserId)); } catch (_) {}
      backdrop.remove();
      buildMenuControls();
    });
  }

  async function initialiseForUser() {
    if (authPage) return;
    try {
      const session = window.YemzyAuth ? await window.YemzyAuth.getSession() : null;
      currentUserId = session && session.user ? session.user.id : null;
    } catch (_) {
      currentUserId = null;
    }

    if (!currentUserId) {
      apply("light");
      return;
    }

    try { localStorage.setItem(LAST_USER_KEY, currentUserId); } catch (_) {}

    let theme = read();
    let isNewAccountAwaitingChoice = false;
    try {
      isNewAccountAwaitingChoice =
        localStorage.getItem(pendingChoiceKey(currentUserId)) === "1";
    } catch (_) {}

    if (!theme) {
      const migrationKey = LEGACY_MIGRATION_KEY + ":" + currentUserId;
      try {
        if (!localStorage.getItem(migrationKey)) {
          // A new account must not inherit another account's old global theme.
          if (!isNewAccountAwaitingChoice && !localStorage.getItem(LEGACY_MIGRATION_KEY)) {
            const legacy = localStorage.getItem(KEY);
            if (valid(legacy)) {
              localStorage.setItem(userThemeKey(), legacy);
              theme = legacy;
              localStorage.removeItem(KEY);
              localStorage.setItem(LEGACY_MIGRATION_KEY, "1");
            }
          }
          localStorage.setItem(migrationKey, "1");
        }
      } catch (_) {}
    }

    apply(theme || "light");
    buildMenuControls();
    showFirstChoiceIfNeeded();
    const observer = new MutationObserver(buildMenuControls);
    const drawer = document.getElementById("sideMenu");
    if (drawer) observer.observe(drawer, { childList: true, subtree: true });
  }

  function init() { initialiseForUser(); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init, { once: true });
  else init();
})();
