(function () {
  "use strict";

  const byId = id => document.getElementById(id);
  const sidebar = document.querySelector(".sidebar");
  const overlay = byId("mobileOverlay");
  const menuButton = byId("mobileMenuButton");
  const toast = byId("noticeToast");
  let toastTimer = null;

  function showNotice(message) {
    if (!toast) return;
    toast.textContent = message;
    toast.classList.add("show");
    window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => toast.classList.remove("show"), 3200);
  }

  function openMenu() {
    if (!sidebar || !overlay || !menuButton) return;
    sidebar.classList.add("open");
    overlay.hidden = false;
    menuButton.setAttribute("aria-expanded", "true");
  }

  function closeMenu() {
    if (!sidebar || !overlay || !menuButton) return;
    sidebar.classList.remove("open");
    overlay.hidden = true;
    menuButton.setAttribute("aria-expanded", "false");
  }

  async function protectPage() {
    if (!window.YemzyAuth || typeof window.YemzyAuth.requireAuth !== "function") {
      window.location.replace("login.html");
      return false;
    }

    const session = await window.YemzyAuth.requireAuth();
    if (!session) return false;

    try {
      const client = window.YemzyAuth.getSupabaseClient();
      const { data: businesses, error: businessesError } = await client.rpc("get_my_businesses");

      if (businessesError || !Array.isArray(businesses) || businesses.length === 0) {
        window.location.replace("dashboard.html#payroll-locked");
        return false;
      }

      const selectedId = window.localStorage.getItem("yemzy_pay_selected_business_id");
      const selectedBusiness = businesses.find(item => item.business_id === selectedId) || businesses[0];

      // The server confirms this account is the authorised Development owner.
      // This permission is preview-only and never authorises payroll execution.
      const { data: previewAllowed, error: previewError } = await client.rpc("is_dev_payroll_preview", {
        p_business_id: selectedBusiness.business_id
      });

      if (previewError || previewAllowed !== true) {
        console.warn("YEMZY PAY: Development payroll preview access was not granted.", previewError);
        window.location.replace("dashboard.html#payroll-locked");
        return false;
      }

      return true;
    } catch (error) {
      console.error("YEMZY PAY: Could not verify Development payroll preview access.", error);
      window.location.replace("dashboard.html#payroll-locked");
      return false;
    }
  }

  async function init() {
    const allowed = await protectPage();
    if (!allowed) return;

    menuButton?.addEventListener("click", () => {
      sidebar?.classList.contains("open") ? closeMenu() : openMenu();
    });
    overlay?.addEventListener("click", closeMenu);
    document.addEventListener("keydown", event => {
      if (event.key === "Escape") closeMenu();
    });

    [byId("createPayrollButton"), byId("emptyCreatePayroll")].forEach(button => {
      button?.addEventListener("click", () => {
        showNotice("The Create Payroll screen is the next design stage. No payroll has been created.");
      });
    });

    document.querySelectorAll("[data-tool]").forEach(link => {
      link.addEventListener("click", event => {
        event.preventDefault();
        const tool = link.dataset.tool;
        const messages = {
          drafts: "Payroll drafts will be available when the payroll workflow is built.",
          history: "Payroll history will appear after payroll records are connected.",
          reports: "Payroll reports will be designed after the core payroll workflow."
        };
        if (tool === "create") {
          showNotice("The Create Payroll screen is the next design stage.");
        } else {
          showNotice(messages[tool] || "This payroll tool is coming in a later stage.");
        }
      });
    });

    document.querySelector(".global-search input")?.addEventListener("keydown", event => {
      if (event.key === "Enter" && event.currentTarget.value.trim()) {
        showNotice("Search will be connected when employee and payroll records are integrated.");
      }
    });

    byId("periodSelect")?.addEventListener("change", event => {
      const label = event.currentTarget.value === "previous" ? "Previous period selected" : "Current period selected";
      showNotice(label + ". Payroll figures will appear when real records are connected.");
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
})();