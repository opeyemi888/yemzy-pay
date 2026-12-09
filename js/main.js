
/*
 * YEMZY PAY — Shared Site Behaviour
 * File: js/main.js
 *
 * Handles shared frontend functionality:
 * - Mobile navigation
 * - Footer year
 * - Reusable toast notifications
 *
 * Vanilla JavaScript. No framework or build step.
 */

(function () {
  "use strict";

  // ----------------------------------------
  // 1. MOBILE NAVIGATION
  // ----------------------------------------

  function initMobileNav() {
    const toggle = document.querySelector(
      "[data-mobile-menu-toggle]"
    );

    const menu = document.querySelector(
      "[data-mobile-menu]"
    );

    // Do nothing if the page has no mobile menu.
    if (!toggle || !menu) {
      return;
    }

    toggle.addEventListener("click", function () {
      const isExpanded =
        toggle.getAttribute("aria-expanded") === "true";

      toggle.setAttribute(
        "aria-expanded",
        String(!isExpanded)
      );

      menu.hidden = isExpanded;
    });

    // Close the menu when a navigation link is selected.
    menu.querySelectorAll("a").forEach(function (link) {
      link.addEventListener("click", function () {
        menu.hidden = true;
        toggle.setAttribute("aria-expanded", "false");
      });
    });
  }

  // ----------------------------------------
  // 2. AUTOMATIC FOOTER YEAR
  // ----------------------------------------

  function initFooterYear() {
    const yearElements = document.querySelectorAll(
      "[data-current-year]"
    );

    const currentYear = new Date().getFullYear();

    yearElements.forEach(function (element) {
      element.textContent = currentYear;
    });
  }

  // ----------------------------------------
  // 3. TOAST NOTIFICATIONS
  // ----------------------------------------

  let toastContainer = null;
  let toastTimeout = null;

  function getToastContainer() {
    if (toastContainer && toastContainer.isConnected) {
      return toastContainer;
    }

    toastContainer = document.createElement("div");

    toastContainer.setAttribute("role", "status");
    toastContainer.setAttribute("aria-live", "polite");
    toastContainer.setAttribute("aria-atomic", "true");

    toastContainer.style.position = "fixed";
    toastContainer.style.top = "20px";
    toastContainer.style.right = "20px";
    toastContainer.style.zIndex = "9999";
    toastContainer.style.maxWidth = "min(360px, calc(100% - 40px))";

    document.body.appendChild(toastContainer);

    return toastContainer;
  }

  function showToast(message, type, duration) {
    if (typeof message !== "string" || !message.trim()) {
      return;
    }

    const container = getToastContainer();

    const toast = document.createElement("div");

    const toastType = [
      "success",
      "error",
      "warning",
      "info"
    ].includes(type) ? type : "info";

    const backgrounds = {
      success: "#ECFDF5",
      error: "#FEF2F2",
      warning: "#FFFBEB",
      info: "#EFF6FF"
    };

    const textColors = {
      success: "#047857",
      error: "#B91C1C",
      warning: "#92400E",
      info: "#1D4ED8"
    };

    toast.textContent = message;

    toast.style.backgroundColor = backgrounds[toastType];
    toast.style.color = textColors[toastType];
    toast.style.padding = "14px 18px";
    toast.style.marginBottom = "10px";
    toast.style.borderRadius = "8px";
    toast.style.border = "1px solid #E2E8F0";
    toast.style.boxShadow = "0 4px 12px rgba(0,0,0,0.08)";
    toast.style.fontSize = "14px";
    toast.style.fontWeight = "500";
    toast.style.lineHeight = "1.5";

    container.appendChild(toast);

    const displayDuration =
      Number.isFinite(duration) && duration > 0
        ? duration
        : 4000;

    if (toastTimeout) {
      clearTimeout(toastTimeout);
    }

    toastTimeout = setTimeout(function () {
      toast.remove();

      if (container.childElementCount === 0) {
        container.remove();
        toastContainer = null;
      }

      toastTimeout = null;
    }, displayDuration);
  }

  // ----------------------------------------
  // 4. INITIALIZE SHARED SITE BEHAVIOUR
  // ----------------------------------------

  function init() {
    initMobileNav();
    initFooterYear();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }

  // ----------------------------------------
  // 5. PUBLIC YEMZY MAIN API
  // ----------------------------------------

  window.YemzyMain = Object.freeze({
    init,
    initMobileNav,
    initFooterYear,
    showToast
  });

})();
        
