(function () {
  "use strict";

  const search = document.getElementById("settingsSearch");
  const cards = Array.from(document.querySelectorAll(".settings-card"));
  const details = Array.from(document.querySelectorAll(".settings-detail"));

  if (search) {
    search.addEventListener("input", () => {
      const query = search.value.trim().toLowerCase();
      cards.forEach(card => {
        const text = (card.textContent + " " + (card.dataset.search || "")).toLowerCase();
        card.hidden = query.length > 0 && !text.includes(query);
      });
      document.querySelectorAll(".settings-group").forEach(group => {
        group.hidden = query.length > 0 && group.querySelectorAll(".settings-card:not([hidden])").length === 0;
      });
      details.forEach(detail => {
        const text = detail.textContent.toLowerCase();
        detail.hidden = query.length > 0 && !text.includes(query);
      });
    });
  }

  document.querySelectorAll(".settings-card[href^='#']").forEach(card => {
    card.addEventListener("click", event => {
      const target = document.querySelector(card.getAttribute("href"));
      if (!target) return;
      event.preventDefault();
      details.forEach(detail => { if (detail !== target) detail.open = false; });
      target.hidden = false;
      target.open = true;
      target.scrollIntoView({ behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth", block: "start" });
      history.replaceState(null, "", card.getAttribute("href"));
    });
  });

  details.forEach(detail => {
    detail.addEventListener("toggle", () => {
      if (!detail.open) return;
      details.forEach(other => { if (other !== detail) other.open = false; });
    });
  });

  async function protectPage() {
    if (!window.YemzyAuth || typeof window.YemzyAuth.requireAuth !== "function") {
      document.body.innerHTML = '<main class="settings-page"><section class="settings-detail"><div class="detail-content"><strong>Unable to verify your session.</strong><p class="detail-note">Please return to login and try again.</p><a class="settings-back" href="login.html">Go to login</a></div></section></main>';
      return;
    }
    try {
      const session = await window.YemzyAuth.requireAuth();
      if (!session) return;
    } catch (error) {
      console.error("YEMZY PAY settings auth check failed:", error);
    }
  }

  protectPage();
})();