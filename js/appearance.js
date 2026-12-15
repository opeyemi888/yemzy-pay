(function () {
  "use strict";
  const KEY = "yemzy_pay_appearance";
  const valid = value => value === "dark" || value === "light";
  function read() {
    try { const value = localStorage.getItem(KEY); return valid(value) ? value : null; }
    catch (_) { return null; }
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
      if (logoSource && img.getAttribute("src") !== logoSource) {
        img.setAttribute("src", logoSource);
      }
    });
    document.querySelectorAll("[data-appearance-choice]").forEach(button => {
      button.setAttribute("aria-pressed", String(button.dataset.appearanceChoice === selected));
    });
  }
  function save(theme) {
    if (!valid(theme)) return false;
    try { localStorage.setItem(KEY, theme); } catch (_) {}
    apply(theme);
    return true;
  }
  apply(read() || "light");
  // Load the shared premium motion layer on every page without changing page logic.
  if (!document.querySelector("script[data-yemzy-premium]")) {
    const premiumScript = document.createElement("script");
    premiumScript.src = "./js/premium.js";
    premiumScript.defer = true;
    premiumScript.dataset.yemzyPremium = "true";
    document.head.appendChild(premiumScript);
  }
  window.YemzyAppearance = { get: read, set: save, apply };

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
    if (!/dashboard\.html$/.test(location.pathname)) return;
    if (read()) return;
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
      backdrop.remove();
      buildMenuControls();
    });
  }

  function init() {
    buildMenuControls();
    showFirstChoiceIfNeeded();
    const observer = new MutationObserver(() => buildMenuControls());
    const drawer = document.getElementById("sideMenu");
    if (drawer) observer.observe(drawer, { childList: true, subtree: true });
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
  else init();
})();