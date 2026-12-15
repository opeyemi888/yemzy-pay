(function () {
  "use strict";

  const search = document.getElementById("settingsSearch");
  const sections = Array.from(document.querySelectorAll(".settings-section"));
  const features = Array.from(document.querySelectorAll(".settings-feature"));

  sections.forEach(section => {
    section.addEventListener("toggle", () => {
      if (!section.open) return;
      sections.forEach(other => { if (other !== section) other.open = false; });
    });
  });

  features.forEach(feature => {
    feature.addEventListener("toggle", () => {
      if (!feature.open) return;
      const parent = feature.closest(".settings-section");
      if (parent) {
        parent.open = true;
        parent.querySelectorAll(".settings-feature").forEach(other => {
          if (other !== feature) other.open = false;
        });
      }
    });
  });

  if (search) {
    search.addEventListener("input", () => {
      const query = search.value.trim().toLowerCase();
      sections.forEach(section => {
        const items = Array.from(section.querySelectorAll(".settings-feature"));
        let visible = 0;
        items.forEach(feature => {
          const text = (feature.textContent + " " + (feature.dataset.search || "")).toLowerCase();
          const match = !query || text.includes(query);
          feature.hidden = !match;
          if (match) visible++;
        });
        section.hidden = query.length > 0 && visible === 0;
        if (query.length > 0 && visible > 0) section.open = true;
      });
      if (!query) sections.forEach(section => { section.open = false; });
    });
  }

  async function protectPage() {
    if (!window.YemzyAuth || typeof window.YemzyAuth.requireAuth !== "function") {
      document.body.innerHTML = '<main class="settings-page"><section class="settings-section"><div class="section-content"><strong>Unable to verify your session.</strong><p class="detail-note">Please return to login and try again.</p><a class="settings-back" href="login.html">Go to login</a></div></section></main>';
      return;
    }
    try {
      await window.YemzyAuth.requireAuth();
    } catch (error) {
      console.error("YEMZY PAY settings auth check failed:", error);
    }
  }

  protectPage();
})();