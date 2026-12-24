(function () {
  "use strict";

  const byId = id => document.getElementById(id);
  const sidebar = document.querySelector(".sidebar");
  const overlay = byId("mobileOverlay");
  const menuButton = byId("mobileMenuButton");
  const toast = byId("noticeToast");
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  let toastTimer = null;
  let client = null;
  let business = null;
  let isSandboxPreview = false;
  let isDevWorkflowTest = false;
  let isOwnPayrollWorkspace = false;
  let canPreparePayroll = false;
  let visibleRuns = [];

  function showNotice(message) {
    if (!toast) return;
    toast.textContent = message;
    toast.classList.add("show");
    window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => toast.classList.remove("show"), 3500);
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

  function money(kobo) {
    const amount = Number(kobo || 0) / 100;
    return new Intl.NumberFormat("en-NG", {
      style: "currency", currency: "NGN", maximumFractionDigits: 2
    }).format(amount);
  }

  function localDate(date) {
    const y = date.getFullYear();
    const m = String(date.getMonth() + 1).padStart(2, "0");
    const d = String(date.getDate()).padStart(2, "0");
    return y + "-" + m + "-" + d;
  }

  function selectedPeriod() {
    const now = new Date();
    if (byId("periodSelect")?.value === "previous") {
      const first = new Date(now.getFullYear(), now.getMonth() - 1, 1);
      const last = new Date(now.getFullYear(), now.getMonth(), 0);
      return { start: localDate(first), end: localDate(last) };
    }
    return {
      start: localDate(new Date(now.getFullYear(), now.getMonth(), 1)),
      end: localDate(now)
    };
  }

  async function protectPage() {
    if (!window.YemzyAuth || typeof window.YemzyAuth.requireAuth !== "function") {
      window.location.replace("login.html");
      return false;
    }
    const session = await window.YemzyAuth.requireAuth();
    if (!session) return false;

    try {
      client = window.YemzyAuth.getSupabaseClient();
      const { data: businesses, error } = await client.rpc("get_my_businesses");
      if (error) throw error;
      if (!Array.isArray(businesses) || businesses.length === 0) {
        window.location.replace("dashboard.html#payroll-locked");
        return false;
      }

      const userId = session.user?.id;
      const scopedKey = userId ? SELECTED_BUSINESS_KEY + ":" + userId : null;
      const savedId = (scopedKey && localStorage.getItem(scopedKey)) || localStorage.getItem(SELECTED_BUSINESS_KEY);
      business = businesses.find(item => item.business_id === savedId) || businesses[0];
      if (scopedKey && business?.business_id) localStorage.setItem(scopedKey, business.business_id);

      if (business.member_role !== "owner") {
        const { data: permissionRows, error: permissionError } = await client.rpc(
          "get_my_business_permissions", { p_business_id: business.business_id }
        );
        if (permissionError) throw permissionError;
        const permissionKeys = new Set((permissionRows || []).map(item => item.permission_key));
        canPreparePayroll=permissionKeys.has("payroll.prepare");
        isOwnPayrollWorkspace=!permissionKeys.has("payroll.view")&&canPreparePayroll&&permissionKeys.has("salary.view");
        if (!permissionKeys.has("payroll.view")&&!isOwnPayrollWorkspace) {
          showNotice("You don't have permission to view this payroll workspace. Contact your business owner if you need access.");
          window.location.replace("dashboard.html?access=restricted");
          return false;
        }
        [byId("createPayrollButton"),byId("emptyCreatePayroll")].forEach(button=>{if(button)button.hidden=!canPreparePayroll;});
        document.querySelectorAll('[data-tool="create"]').forEach(link=>{link.hidden=!canPreparePayroll;});
        document.querySelectorAll('[data-tool="reports"]').forEach(link=>{link.hidden=!permissionKeys.has("payroll.view");});
      }

      isSandboxPreview = false;
      if (business.verification_status !== "verified") {
        // Unverified Payroll access is allowed only for the exact Development
        // workflow-test workspace. The backend checks membership and workspace ID.
        const { data: workflowTestAllowed, error: workflowTestError } = await client.rpc("is_dev_payroll_workflow_test", {
          p_business_id: business.business_id
        });
        if (workflowTestError) throw workflowTestError;
        if (workflowTestAllowed !== true) {
          window.location.replace("dashboard.html#payroll-locked");
          return false;
        }
        isSandboxPreview = false;
        isDevWorkflowTest = true;
      }
      return true;
    } catch (error) {
      console.error("YEMZY PAY: Could not verify Payroll access.", error);
      showNotice("We couldn't verify Payroll access just now. Your business verification has not changed. Please retry.");
      return false;
    }
  }

  function renderRuns(runs) {
    const target = document.querySelector(".table-empty");
    if (!target) return;
    target.replaceChildren();

    if (!runs.length) {
      const strong = document.createElement("strong");
      strong.textContent = "No payroll activity yet";
      const p = document.createElement("p");
      p.textContent = "Your payroll runs will appear here after you prepare them.";
      target.append(strong, p);
      return;
    }

    runs.slice(0, 5).forEach(run => {
      const row = document.createElement("div");
      row.className = "payroll-activity-row";
      const info = document.createElement("div");
      const title = document.createElement("strong");
      title.textContent = new Date(run.period_start + "T00:00:00").toLocaleDateString("en-NG", {month:"long",year:"numeric"}) + " payroll";
      const meta = document.createElement("small");
      meta.textContent = run.is_sandbox ? "Development sandbox · not a real payroll" : String(run.status).replaceAll("_", " ");
      info.append(title, meta);
      const amount = document.createElement("strong");
      amount.textContent = run.is_sandbox ? "Sandbox" : money(run.total_obligation_kobo);
      const view = document.createElement("a");
      view.href = "payroll-detail.html?run=" + encodeURIComponent(run.id);
      view.className = "payroll-run-view";
      view.textContent = "View details";
      row.append(info, amount, view);
      target.append(row);
    });
  }

  function renderTrend(points) {
    const target = document.querySelector(".chart-empty");
    if (!target) return;
    target.replaceChildren();
    if (!points.length) {
      const strong = document.createElement("strong");
      strong.textContent = "Your payroll trend will appear here";
      const p = document.createElement("p");
      p.textContent = "Complete real payroll runs to build a history of salary obligations and payments.";
      target.append(strong, p);
      return;
    }
    const max = Math.max(...points.map(point => Number(point.obligation_kobo) || 0), 1);
    points.forEach(point => {
      const line = document.createElement("div");
      line.className = "payroll-trend-row";
      const label = document.createElement("span");
      label.textContent = new Date(point.month + "T00:00:00").toLocaleDateString("en-NG", {month:"short",year:"2-digit"});
      const track = document.createElement("div");
      track.className = "payroll-trend-track";
      const bar = document.createElement("div");
      bar.className = "payroll-trend-bar";
      bar.style.width = Math.max(2, (Number(point.obligation_kobo) || 0) / max * 100) + "%";
      track.append(bar);
      const amount = document.createElement("strong");
      amount.textContent = money(point.obligation_kobo);
      line.append(label, track, amount);
      target.append(line);
    });
  }

  async function loadWorkspace() {
    if (!client || !business) return;
    if(isOwnPayrollWorkspace){
      const {data,error}=await client.rpc("get_payroll_history",{p_business_id:business.business_id,p_limit:5,p_offset:0});
      if(error)throw error;
      visibleRuns=Array.isArray(data)?data:[];
      renderRuns(visibleRuns);
      renderTrend([]);
      const metrics=document.querySelector(".metrics-grid");
      if(metrics)metrics.hidden=true;
      const chart=document.querySelector(".chart-empty");
      if(chart)chart.hidden=true;
      const banner=document.querySelector(".verification-banner small");
      if(banner)banner.textContent="You are viewing payroll work you prepared. Other team members' payroll remains private unless the owner grants payroll viewing permission.";
      return;
    }
    const period = selectedPeriod();
    const { data, error } = await client.rpc("get_payroll_workspace", {
      p_business_id: business.business_id,
      p_period_start: period.start,
      p_period_end: period.end
    });
    if (error) throw error;

    const summary = data?.summary || {};
    if (byId("totalObligation")) byId("totalObligation").textContent = money(summary.total_obligation_kobo);
    if (byId("totalPaid")) byId("totalPaid").textContent = money(summary.total_paid_kobo);
    if (byId("totalOutstanding")) byId("totalOutstanding").textContent = money(summary.total_outstanding_kobo);
    if (byId("employeesIncluded")) byId("employeesIncluded").textContent = String(summary.employees_included || 0);

    visibleRuns = Array.isArray(data?.runs) ? data.runs : [];
    renderRuns(visibleRuns);
    renderTrend(Array.isArray(data?.trend) ? data.trend : []);

    const banner = document.querySelector(".verification-banner small");
    if (banner && isSandboxPreview) {
      banner.textContent = "Development sandbox access is active. You can prepare test drafts, but approval, payment release and payment recording remain locked. No funds can move.";
    } else if (banner && isDevWorkflowTest) {
      banner.textContent = "Development workflow test is active for this workspace. Team payroll preparation and owner approval can be tested; verification remains pending and no real payment can be made.";
    } else if (banner && business?.verification_status !== "verified") {
      banner.textContent = "Business verification is pending. Payroll access is locked until the owner completes verification.";
    } else if (banner) {
      banner.textContent = "Your business is verified. Payroll actions remain subject to business permissions and server-side checks.";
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
        window.location.href = "create-payroll.html";
      });
    });

    document.querySelectorAll("[data-tool]").forEach(link => {
      link.addEventListener("click", event => {
        const tool = link.dataset.tool;
        if (tool === "create") {
          event.preventDefault();
          window.location.href = "create-payroll.html";
        } else if (tool === "drafts") {
          event.preventDefault();
          window.location.href = "payroll-history.html?status=draft";
        } else if (tool === "history") {
          event.preventDefault();
          window.location.href = "payroll-history.html";
        } else if (tool === "reports") {
          event.preventDefault();
          window.location.href = "payroll-reports.html";
        }
      });
    });

    document.querySelector(".global-search input")?.addEventListener("input", event => {
      const query = event.currentTarget.value.trim().toLowerCase();
      const filtered = visibleRuns.filter(run =>
        String(run.status).toLowerCase().includes(query) ||
        String(run.period_start).includes(query) ||
        String(run.period_end).includes(query)
      );
      renderRuns(query ? filtered : visibleRuns);
    });

    byId("periodSelect")?.addEventListener("change", () => {
      loadWorkspace().catch(error => {
        console.error("YEMZY PAY: Payroll summary could not be loaded.", error);
        showNotice("We couldn't load this payroll period. Please try again.");
      });
    });

    try {
      await loadWorkspace();
      const createdId = new URLSearchParams(window.location.search).get("created");
      if (createdId) {
        showNotice(isSandboxPreview ? "Development payroll draft created successfully. It is a sandbox record only." : "Payroll draft created successfully.");
        window.history.replaceState({}, "", "payroll.html");
      }
    } catch (error) {
      console.error("YEMZY PAY: Payroll workspace could not be loaded.", error);
      showNotice("Payroll summary could not be loaded. Please refresh the page.");
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
})();