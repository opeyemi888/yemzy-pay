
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
  let toastStyle = null;

  function ensureToastStyles() {
    if (toastStyle && toastStyle.isConnected) return;
    toastStyle = document.createElement("style");
    toastStyle.id = "yemzy-toast-styles";
    toastStyle.textContent = `
      #yemzy-toast-container {
        position: fixed;
        top: max(16px, env(safe-area-inset-top));
        right: max(16px, env(safe-area-inset-right));
        z-index: 10000;
        display: grid;
        gap: 10px;
        width: min(390px, calc(100vw - 32px));
        pointer-events: none;
      }
      .yemzy-toast {
        display: flex;
        align-items: flex-start;
        gap: 12px;
        padding: 14px 15px;
        border: 1px solid var(--yp-toast-border, #D7E2EC);
        border-left: 4px solid var(--yp-toast-accent, #2563EB);
        border-radius: 13px;
        background: var(--yp-toast-bg, #FFFFFF);
        color: var(--yp-toast-text, #263445);
        box-shadow: 0 12px 32px rgba(15, 35, 58, .16);
        font: 500 14px/1.5 Arial, Helvetica, sans-serif;
        pointer-events: auto;
        animation: yemzy-toast-in .18s ease-out both;
      }
      .yemzy-toast[data-type="success"] { --yp-toast-accent:#0F9D75; }
      .yemzy-toast[data-type="error"] { --yp-toast-accent:#C62828; }
      .yemzy-toast[data-type="warning"] { --yp-toast-accent:#D97706; }
      .yemzy-toast[data-type="info"] { --yp-toast-accent:#2563EB; }
      .yemzy-toast-message { flex: 1; min-width: 0; overflow-wrap: anywhere; }
      .yemzy-toast-close {
        flex: 0 0 auto;
        width: 28px;
        height: 28px;
        margin: -4px -5px 0 0;
        border: 0;
        border-radius: 7px;
        background: transparent;
        color: inherit;
        font-size: 20px;
        line-height: 1;
        cursor: pointer;
        opacity: .68;
      }
      .yemzy-toast-close:hover { background: rgba(100,116,139,.12); opacity: 1; }
      html[data-theme="dark"] .yemzy-toast {
        --yp-toast-bg: #17283D;
        --yp-toast-text: #F1F5F9;
        --yp-toast-border: #34465B;
      }
      @keyframes yemzy-toast-in {
        from { opacity: 0; transform: translateY(-6px); }
        to { opacity: 1; transform: translateY(0); }
      }
      @media (prefers-reduced-motion: reduce) {
        .yemzy-toast { animation: none; }
      }
      @media (max-width: 480px) {
        #yemzy-toast-container { right: 12px; width: calc(100vw - 24px); }
      }
    `;
    document.head.appendChild(toastStyle);
  }

  function getToastContainer() {
    if (toastContainer && toastContainer.isConnected) {
      return toastContainer;
    }

    ensureToastStyles();
    toastContainer = document.createElement("div");
    toastContainer.id = "yemzy-toast-container";
    toastContainer.setAttribute("role", "region");
    toastContainer.setAttribute("aria-label", "Notifications");
    toastContainer.setAttribute("aria-live", "polite");
    toastContainer.setAttribute("aria-relevant", "additions");
    document.body.appendChild(toastContainer);
    return toastContainer;
  }

  function showToast(message, type, duration) {
    if (typeof message !== "string" || !message.trim()) {
      return;
    }

    const container = getToastContainer();
    const toast = document.createElement("div");
    const toastType = ["success", "error", "warning", "info"].includes(type)
      ? type
      : "info";

    toast.className = "yemzy-toast";
    toast.dataset.type = toastType;
    toast.setAttribute("role", toastType === "error" ? "alert" : "status");

    const messageElement = document.createElement("span");
    messageElement.className = "yemzy-toast-message";
    messageElement.textContent = message;

    const closeButton = document.createElement("button");
    closeButton.className = "yemzy-toast-close";
    closeButton.type = "button";
    closeButton.setAttribute("aria-label", "Dismiss notification");
    closeButton.textContent = "×";

    let timeoutId = null;
    function dismiss() {
      if (timeoutId !== null) {
        clearTimeout(timeoutId);
        timeoutId = null;
      }
      toast.remove();
      if (container.childElementCount === 0) {
        container.remove();
        if (toastContainer === container) toastContainer = null;
      }
    }

    closeButton.addEventListener("click", dismiss);
    toast.append(messageElement, closeButton);
    container.appendChild(toast);

    const displayDuration = Number.isFinite(duration) && duration > 0
      ? duration
      : 4500;
    timeoutId = setTimeout(dismiss, displayDuration);

    // Keep the notification area useful without allowing an old burst to grow forever.
    while (container.children.length > 5) {
      const oldest = container.firstElementChild;
      if (oldest) oldest.remove();
    }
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
        
