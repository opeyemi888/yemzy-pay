(() => {
  "use strict";
  const tabs = Array.from(document.querySelectorAll("[data-payment-tab]"));
  const panels = Array.from(document.querySelectorAll("[data-payment-panel]"));
  const dialog = document.getElementById("paymentInfoDialog");
  const messages = {
    bank: {
      title: "Business bank connection",
      body: "The bank connection journey is being designed. A live connection will require a supported bank or approved open-banking integration, explicit business-owner consent and backend verification. No bank account is connected from this prototype."
    },
    provider: {
      title: "Payment provider connection",
      body: "Provider onboarding is not active yet. YEMZY PAY will only enable a provider after confirming its approved funding, transfer, webhook and reconciliation capabilities. No funds can be moved from this prototype."
    }
  };

  function showTab(name) {
    tabs.forEach(tab => {
      const active = tab.dataset.paymentTab === name;
      tab.classList.toggle("active", active);
      if (active) tab.setAttribute("aria-current", "page");
      else tab.removeAttribute("aria-current");
    });
    panels.forEach(panel => { panel.hidden = panel.dataset.paymentPanel !== name; });
    const target = document.querySelector('[data-payment-panel="' + name + '"]');
    if (target) target.scrollIntoView({behavior:"smooth",block:"start"});
  }

  tabs.forEach(tab => tab.addEventListener("click", () => showTab(tab.dataset.paymentTab)));
  document.querySelectorAll("[data-open-payment-info]").forEach(button => {
    button.addEventListener("click", () => {
      const item = messages[button.dataset.openPaymentInfo];
      if (!item || !dialog) return;
      document.getElementById("paymentInfoTitle").textContent = item.title;
      document.getElementById("paymentInfoMessage").textContent = item.body;
      if (typeof dialog.showModal === "function") dialog.showModal();
    });
  });
  ["paymentInfoClose","paymentInfoDone"].forEach(id => {
    const button = document.getElementById(id);
    if (button) button.addEventListener("click", () => dialog && dialog.close());
  });
  document.querySelectorAll("[data-payment-panel='overview'] [data-payment-tab]").forEach(button => {
    button.addEventListener("click", () => showTab(button.dataset.paymentTab));
  });

  if (window.YemzyAuth) {
    window.YemzyAuth.requireAuth().catch(error => console.warn("Payments session check failed:", error));
  }
})();
