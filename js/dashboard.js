/*
 * YEMZY PAY — DASHBOARD
 * File: js/dashboard.js
 *
 * Uses the shared Supabase client from js/auth.js.
 * Does not create another Supabase client.
 * Does not read or decrypt employee bank details.
 * Does not modify the database.
 */

(() => {
  "use strict";

  const auth = window.YemzyAuth;

  if (!auth || typeof auth.getSupabaseClient !== "function") {
    console.error("YEMZY PAY: Authentication module is unavailable.");
    return;
  }

  const supabase = auth.getSupabaseClient();

  if (!supabase) {
    console.error("YEMZY PAY: Supabase client could not be created.");
    return;
  }

  // FIX 1: Elements are NOT captured here anymore.
  // They are captured inside init() after DOM is ready,
  // so querySelector will not return null if script loads early.
  let elements = {};

  function initElements() {
    elements = {
      greeting: document.querySelector(".welcome-copy h1"),
      avatar: document.querySelector(".profile-avatar"),
      logoutButton: document.querySelector("#logoutButton"),
      businessButton: document.querySelector("#businessSwitcher"),
      businessName: document.querySelector("#businessSwitcher .business-name"),
      businessSubmenu: document.querySelector("#businessSubmenu"),
      addBusinessButton: document.querySelector("#addBusinessButton"),
      businessRegistrationButton: document.querySelector("#businessRegistrationButton"),
      payrollNavLink: document.querySelector("#payrollNavLink"),
      payrollLockTitle: document.querySelector("#payrollLockTitle"),
      payrollLockMessage: document.querySelector("#payrollLockMessage"),
      payrollLockAction: document.querySelector("#payrollLockAction"),
      menuToggle: document.querySelector("#menuToggle"),
      sideMenu: document.querySelector("#sideMenu"),
      drawerOverlay: document.querySelector("#drawerOverlay"),
      drawerClose: document.querySelector("#drawerClose"),
      dashboardContent: document.querySelector("#dashboard-content"),
      bottomNav: document.querySelector(".bottom-nav"),
      verificationNotice: document.querySelector(".verification-notice"),
      employeeSection: document.querySelector("#employee-heading")?.closest("section"),
      employeeList: document.querySelector(".employee-list"),
      businessOverviewCard: document.querySelector("#businessOverviewCard"),
      notificationCountBadge: document.querySelector("#notificationCountBadge"),
      statValues: document.querySelectorAll(".stat-card .stat-value")
    };
  }

  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  const BUSINESS_MIGRATION_PREFIX = "yemzy_pay_selected_business_migrated_v1:";
  const LAST_BUSINESS_USER_KEY = "yemzy_pay_last_business_user_id";
  let currentUserId = null;
  let isDeveloperAccount = false;
  function userBusinessKey() {
    return currentUserId ? `${SELECTED_BUSINESS_KEY}:${currentUserId}` : SELECTED_BUSINESS_KEY;
  }
  function readSelectedBusinessId() {
    if (!currentUserId) return localStorage.getItem(SELECTED_BUSINESS_KEY);
    const scopedKey = userBusinessKey();
    let stored = localStorage.getItem(scopedKey);
    if (stored) return stored;
    const migrationKey = BUSINESS_MIGRATION_PREFIX + currentUserId;
    if (!localStorage.getItem(migrationKey)) {
      // Migrate the legacy shared value only for the account that last used it.
      // If ownership is unknown, preserve compatibility for the first upgrade.
      const lastBusinessUserId = localStorage.getItem(LAST_BUSINESS_USER_KEY);
      if (!lastBusinessUserId || lastBusinessUserId === currentUserId) {
        stored = localStorage.getItem(SELECTED_BUSINESS_KEY);
        if (stored) localStorage.setItem(scopedKey, stored);
      }
      localStorage.setItem(migrationKey, "1");
    }
    return stored || null;
  }
  function persistSelectedBusinessId(businessId) {
    if (!businessId) return;
    if (currentUserId) {
      localStorage.setItem(userBusinessKey(), businessId);
      localStorage.setItem(LAST_BUSINESS_USER_KEY, currentUserId);
    }
    // Other existing app pages still read this compatibility key.
    localStorage.setItem(SELECTED_BUSINESS_KEY, businessId);
  }
  let businesses = [];
  let selectedBusinessId = null;
  let dashboardRequestId = 0;
  let dashboardLogoPath = null;
  let dashboardLogoBusy = false;

  // Hide placeholder figures until real data has loaded.
  function showLoadingValues() {
    if (elements.statValues) {
      elements.statValues.forEach((element) => {
        element.textContent = "—";
      });
    }
    if (elements.employeeSection) {
      elements.employeeSection.hidden = true;
    }
  }

  function showMessage(message, isError = false) {
    let messageElement = document.getElementById(
      "dashboard-status-message"
    );
    if (!messageElement) {
      messageElement = document.createElement("p");
      messageElement.id = "dashboard-status-message";
      messageElement.setAttribute("role", "status");
      messageElement.setAttribute("aria-live", "polite");
      Object.assign(messageElement.style, {
        padding: "12px",
        marginBottom: "14px",
        borderRadius: "10px",
        fontSize: "13px",
        lineHeight: "1.5"
      });
      const stats = document.querySelector(".stats-grid");
      if (stats?.parentNode) {
        stats.parentNode.insertBefore(messageElement, stats);
      }
    }
    messageElement.textContent = message;
    messageElement.style.background = isError ? "#FFF1F1" : "#F4F7FA";
    messageElement.style.color = isError ? "#C62828" : "#263445";
    messageElement.hidden = !message;
  }

  function clearMessage() {
    const messageElement = document.getElementById(
      "dashboard-status-message"
    );
    if (messageElement) {
      messageElement.hidden = true;
      messageElement.textContent = "";
    }
  }

  // FIX 3: Verification notice handling
  function updateVerificationNotice() {
    if (!elements.verificationNotice) return;
    const selected = businesses.find((business) => business.business_id === selectedBusinessId);
    const noticeText = elements.verificationNotice.querySelector("span");
    if (!selected) {
      elements.verificationNotice.hidden = false;
      if (noticeText) noticeText.textContent = "Register your business before preparing payroll drafts.";
      updatePayrollAccess();
      return;
    }
    const isVerified = selected.verification_status === "verified";
    elements.verificationNotice.hidden = isVerified;
    if (!isVerified && noticeText) {
      noticeText.textContent = "Complete business verification to unlock Payroll. Your dashboard and employee records remain available while verification is pending.";
    }
    updatePayrollAccess();
  }

  let payrollAccessCheckId = 0;
  let payrollAccessGranted = false;

  async function updatePayrollAccess() {
    const checkId = ++payrollAccessCheckId;
    const selected = businesses.find((business) => business.business_id === selectedBusinessId);
    const verified = selected?.verification_status === "verified";
    let developerPreview = false;

    // This RPC exists only in the Development Supabase project.
    // It grants a UI preview to the authenticated developer-owner only.
    // It never changes verification status or authorises payroll execution.
    if (selected && !verified) {
      try {
        const { data, error } = await supabase.rpc("is_dev_payroll_preview", {
          p_business_id: selected.business_id
        });
        if (error) {
          console.warn("YEMZY PAY: Development payroll preview check failed.", error);
        } else {
          developerPreview = data === true;
        }
      } catch (error) {
        console.warn("YEMZY PAY: Development payroll preview is unavailable.", error);
      }
    }

    // Ignore stale checks if the user switched businesses while the RPC was running.
    if (checkId !== payrollAccessCheckId) return;

    // Only verified businesses (or the explicitly authorised Development
    // sandbox owner) may enter Payroll. Everyone else stays on the dashboard.
    const canOpenPayroll = !!selected && (verified || developerPreview);
    payrollAccessGranted = canOpenPayroll;

    if (elements.payrollNavLink) {
      elements.payrollNavLink.href = canOpenPayroll ? "payroll.html" : "#payroll-locked";
      elements.payrollNavLink.setAttribute("aria-disabled", canOpenPayroll ? "false" : "true");
    }

    // Apply the same gate to every Payroll entry point, including plan-specific
    // dashboard cards rendered dynamically after the initial page load.
    document.querySelectorAll('a[href="payroll.html"], a[data-payroll-link]').forEach((link) => {
      link.href = canOpenPayroll ? "payroll.html" : "#payroll-locked";
      link.setAttribute("aria-disabled", canOpenPayroll ? "false" : "true");
    });

    if (developerPreview && elements.verificationNotice) {
      const noticeText = elements.verificationNotice.querySelector("span");
      if (noticeText) {
        noticeText.textContent = "Development sandbox drafts are active. Approval, release and payment recording remain locked until business verification.";
      }
    }

    if (!canOpenPayroll) {
      if (elements.payrollLockTitle) {
        elements.payrollLockTitle.textContent = "Payroll is not available";
      }
      if (elements.payrollLockMessage) {
        elements.payrollLockMessage.textContent = "Business verification is not available yet. Please check back later.";
      }
      if (elements.payrollLockAction) {
        elements.payrollLockAction.href = "#dashboard";
        elements.payrollLockAction.textContent = "Cancel";
        elements.payrollLockAction.setAttribute("aria-label", "Cancel and return to dashboard.");
      }
    }
  }

  function setGreeting(fullName, userEmail) {
    let firstName = "";
    if (typeof fullName === "string" && fullName.trim()) {
      firstName = fullName.trim().split(/\s+/)[0];
    } else if (
      typeof userEmail === "string" &&
      userEmail.includes("@")
    ) {
      firstName = userEmail.split("@")[0];
    } else {
      firstName = "there";
    }
    const hour = new Date().getHours();
    let greeting;
    if (hour >= 5 && hour < 12) {
      greeting = "Good morning";
    } else if (hour >= 12 && hour < 17) {
      greeting = "Good afternoon";
    } else {
      greeting = "Good evening";
    }
    if (elements.greeting) {
      elements.greeting.textContent = `${greeting}, ${firstName} 👋`;
    }
    if (elements.avatar) {
      elements.avatar.textContent = firstName.charAt(0).toUpperCase();
      elements.avatar.setAttribute(
        "aria-label",
        `${firstName}'s profile`
      );
    }
  }

  async function loadProfile(user) {
    let fullName = "";
    const { data, error } = await supabase
      .from("profiles")
      .select("full_name")
      .eq("id", user.id)
      .maybeSingle();
    if (error) {
      console.warn("YEMZY PAY: Could not load profile name.", error);
    } else if (data && typeof data.full_name === "string") {
      fullName = data.full_name;
    }
    if (!fullName) {
      fullName =
        user.user_metadata?.full_name ||
        user.user_metadata?.name ||
        "";
    }
    setGreeting(fullName, user.email);
  }

  function formatNairaFromKobo(koboValue) {
    // Safe parse: avoid BigInt throw on decimal / invalid values
    let kobo;
    try {
      if (/^\d+$/.test(String(koboValue).trim())) {
        kobo = BigInt(String(koboValue).trim());
      } else {
        const n = Number(koboValue);
        if (!Number.isFinite(n)) return "₦0";
        kobo = BigInt(Math.trunc(n));
      }
    } catch {
      return "₦0";
    }
    const naira = kobo / 100n;
    const remainder = (kobo % 100n).toString().padStart(2, "0");
    const formattedNaira = new Intl.NumberFormat("en-NG", {
      maximumFractionDigits: 0
    }).format(naira);
    return remainder === "00"
      ? `₦${formattedNaira}`
      : `₦${formattedNaira}.${remainder}`;
  }

  function getInitials(fullName) {
    return fullName
      .trim()
      .split(/\s+/)
      .slice(0, 2)
      .map((part) => part.charAt(0).toUpperCase())
      .join("");
  }

  function createEmployeeCard(employee) {
    const card = document.createElement("article");
    card.className = "employee-card";
    // FIX 4: Card is no longer dead — tap goes to Coming Soon for now
    card.style.cursor = "pointer";
    card.setAttribute("role", "link");
    card.setAttribute("tabindex", "0");
    card.addEventListener("click", () => {
      window.location.hash = "coming-soon";
    });
    card.addEventListener("keydown", (e) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        window.location.hash = "coming-soon";
      }
    });

    const avatar = document.createElement("div");
    avatar.className = "employee-avatar";
    avatar.textContent = getInitials(employee.full_name);
    avatar.setAttribute("aria-hidden", "true");

    const details = document.createElement("div");
    details.className = "employee-details";

    const nameLine = document.createElement("div");
    nameLine.className = "employee-name-line";

    const name = document.createElement("span");
    name.className = "employee-name";
    name.textContent = employee.full_name;

    const status = document.createElement("span");
    status.className = `status ${employee.status}`;
    status.textContent =
      employee.status.charAt(0).toUpperCase() +
      employee.status.slice(1);

    nameLine.append(name, status);

    const role = document.createElement("div");
    role.className = "employee-role";
    const roleParts = [];
    if (employee.job_title) {
      roleParts.push(employee.job_title);
    }
    if (employee.department) {
      roleParts.push(employee.department);
    }
    role.textContent = roleParts.length
      ? roleParts.join(" · ")
      : employee.employment_type || "Employee";

    details.append(nameLine, role);

    const salary = document.createElement("div");
    salary.className = "employee-salary";
    const selectedBusiness = businesses.find(
      (business) => business.business_id === selectedBusinessId
    );
    const frequency = employee.pay_frequency === "custom"
      ? `every ${employee.custom_interval_value || 1} ${employee.custom_interval_unit || "interval"}`
      : (employee.pay_frequency || "pay period").replaceAll("_", " ");
    salary.textContent =
      selectedBusiness?.member_role === "owner"
        ? `${formatNairaFromKobo(employee.salary_kobo)} / ${frequency}`
        : "Salary private";

    const arrow = document.createElement("span");
    arrow.className = "employee-arrow";
    arrow.textContent = "›";
    arrow.setAttribute("aria-hidden", "true");

    card.append(avatar, details, salary, arrow);
    return card;
  }

  function updateStatistics(employees, summary) {
    const selectedBusiness = businesses.find((business) => business.business_id === selectedBusinessId);
    const available = summary && typeof summary === "object";
    const monthlySalaryKobo = available ? String(summary.monthly_salary_kobo || 0) : null;
    const totalEmployees = available ? Number(summary.total_count || 0) : null;
    const activeEmployees = available ? Number(summary.active_count || 0) : null;
    const inactiveEmployees = available ? Number(summary.inactive_count || 0) + Number(summary.archived_count || 0) : null;
    const values = [
      available ? totalEmployees.toLocaleString("en-NG") : "—",
      selectedBusiness?.member_role === "owner" ? (available ? formatNairaFromKobo(monthlySalaryKobo) : "—") : "Private",
      available ? activeEmployees.toLocaleString("en-NG") : "—",
      available ? inactiveEmployees.toLocaleString("en-NG") : "—"
    ];
    if (elements.statValues) elements.statValues.forEach((element,index)=>{if(values[index]!==undefined)element.textContent=values[index];});
  }

  function renderEmployees(employees) {
    if (!elements.employeeSection || !elements.employeeList) {
      console.error(
        "YEMZY PAY: Employee directory elements were not found."
      );
      return;
    }
    elements.employeeList.replaceChildren();
    if (employees.length === 0) {
      elements.employeeSection.hidden = true;
      return;
    }
    employees.slice(0, 3).forEach((employee) => {
      elements.employeeList.appendChild(
        createEmployeeCard(employee)
      );
    });
    elements.employeeSection.hidden = false;
  }

  function setBusinessMenuMessage(message, isError = false, retry = false) {
    if (!elements.businessSubmenu) return;
    elements.businessSubmenu.replaceChildren();
    const text = document.createElement("p");
    text.className = "business-menu-message";
    text.textContent = message;
    elements.businessSubmenu.appendChild(text);
    if (retry) {
      const button = document.createElement("button");
      button.type = "button";
      button.className = "business-menu-retry";
      button.textContent = "Retry";
      button.addEventListener("click", refreshBusinessesForMenu);
      elements.businessSubmenu.appendChild(button);
    }
    elements.businessSubmenu.hidden = false;
    if (isError) elements.businessSubmenu.setAttribute("data-state", "error");
    else elements.businessSubmenu.removeAttribute("data-state");
  }

  function renderBusinessMenu() {
    if (!elements.businessSubmenu) return;
    const selectedForRegistration = businesses.find((business) => business.business_id === selectedBusinessId);
    if (elements.businessRegistrationButton) {
      elements.businessRegistrationButton.hidden = businesses.length > 0 && selectedForRegistration?.member_role !== "owner";
    }
    if (elements.addBusinessButton) elements.addBusinessButton.hidden = businesses.length === 0;
    elements.businessSubmenu.replaceChildren();
    if (!businesses.length) {
      const empty = document.createElement("p");
      empty.className = "business-menu-message";
      empty.textContent = "No business registered yet";
      elements.businessSubmenu.appendChild(empty);
      elements.businessSubmenu.hidden = false;
      if (elements.businessName) elements.businessName.textContent = "No business registered";
      if (elements.businessButton) elements.businessButton.disabled = true;
      return;
    }
    if (elements.businessButton) elements.businessButton.disabled = false;
    const current = businesses.find((business) => business.business_id === selectedBusinessId);
    if (elements.businessName) elements.businessName.textContent = current?.business_name || "Select business";
    businesses.forEach((business) => {
      const option = document.createElement("button");
      option.type = "button";
      option.className = "business-option";
      option.textContent = business.business_name + (business.member_role === "owner" ? " · My business" : " · Member workspace");
      const isCurrent = business.business_id === selectedBusinessId;
      option.setAttribute("aria-current", String(isCurrent));
      option.disabled = isCurrent;
      option.addEventListener("click", () => switchBusiness(business.business_id));
      elements.businessSubmenu.appendChild(option);
    });
  }

  function createBusinessSelector() {
    if (!elements.businessButton || !elements.businessName) return;
    const current = businesses.find((business) => business.business_id === selectedBusinessId);
    elements.businessName.textContent = current?.business_name || (businesses.length ? "Select business" : "No business found");
    elements.businessButton.disabled = businesses.length === 0;
    updateVerificationNotice();
    renderBusinessMenu();
  }

  function switchBusiness(businessId) {
    const authorised = businesses.some((business) => business.business_id === businessId);
    if (!authorised || businessId === selectedBusinessId) return;
    selectedBusinessId = businessId;
    persistSelectedBusinessId(selectedBusinessId);
    closeDrawer();
    window.location.reload();
  }

  async function fetchAuthorisedBusinesses() {
    const { data, error } = await supabase.rpc("get_my_businesses");
    if (error) throw new Error("We couldn't load your businesses. Please try again.");
    if (!Array.isArray(data)) throw new Error("The business information returned was invalid.");
    return data.filter((business) =>
      typeof business.business_id === "string" &&
      typeof business.business_name === "string"
    );
  }

  async function applyAuthorisedBusinesses(data) {
    businesses = data;
    if (!businesses.length) {
      selectedBusinessId = null;
      if (currentUserId) localStorage.removeItem(`${SELECTED_BUSINESS_KEY}:${currentUserId}`);
      if (localStorage.getItem(LAST_BUSINESS_USER_KEY) === currentUserId) localStorage.removeItem(SELECTED_BUSINESS_KEY);
      if (elements.businessName) elements.businessName.textContent = "No business found";
      if (elements.businessButton) elements.businessButton.disabled = true;
      if (elements.statValues) elements.statValues.forEach((element) => element.textContent = "—");
      if (elements.employeeList) elements.employeeList.replaceChildren();
      if (elements.employeeSection) elements.employeeSection.hidden = true;
      showMessage("Your dashboard is ready. Use Business Registration in the menu to add your business details when you are ready.");
      renderBusinessMenu();
      updateVerificationNotice();
      updatePayrollAccess();
      return;
    }
    const storedBusinessId = readSelectedBusinessId();
    const storedIsAuthorised = businesses.some((business) => business.business_id === storedBusinessId);
    selectedBusinessId = storedIsAuthorised ? storedBusinessId : businesses[0].business_id;
    persistSelectedBusinessId(selectedBusinessId);
    createBusinessSelector();
  }

  async function renderMemberWorkspace(selectedBusiness) {
    const root = document.getElementById("dashboard-content");
    if (!root || !selectedBusiness || selectedBusiness.member_role === "owner") return false;

    const { data: permissionRows, error: permissionError } = await supabase.rpc(
      "get_my_business_permissions", { p_business_id: selectedBusiness.business_id }
    );
    if (permissionError) throw permissionError;
    const permissions = Array.isArray(permissionRows) ? permissionRows : [];
    const keys = new Set(permissions.map(item => item.permission_key));
    const has = key => keys.has(key) || (key.startsWith("employees.") && keys.has("employees.manage"));
    let planCode = "free";
    try {
      const { data: entitlement, error } = await supabase.rpc("get_business_entitlements", {
        p_business_id: selectedBusiness.business_id
      });
      if (!error && entitlement?.plan_code) planCode = String(entitlement.plan_code).toLowerCase();
    } catch (_) {}
    let personalPlanNote = "Your own YEMZY PAY account and subscription remain separate from this invitation.";
    const ownedBusiness = businesses.find(item => item.member_role === "owner");
    if (ownedBusiness) {
      try {
        const { data: personalEntitlement, error } = await supabase.rpc("get_business_entitlements", {
          p_business_id: ownedBusiness.business_id
        });
        if (!error && personalEntitlement?.plan_code) {
          const ownPlan = String(personalEntitlement.plan_code).toLowerCase();
          const ownLabel = ownPlan === "business" ? "Business/Enterprise" : ownPlan.charAt(0).toUpperCase()+ownPlan.slice(1);
          personalPlanNote = "Your own business plan: " + ownLabel + ". This invitation does not change it.";
        }
      } catch (_) {}
    }

    root.replaceChildren();
    root.classList.remove("tier-dashboard-active");
    if (elements.bottomNav) { elements.bottomNav.hidden = true; elements.bottomNav.style.display = "none"; }

    const shell = document.createElement("section");
    shell.className = "member-workspace";
    Object.assign(shell.style, {
      maxWidth: "980px", margin: "0 auto", padding: "8px 0 28px",
      color: "#263445"
    });

    const header = document.createElement("header");
    Object.assign(header.style, {
      padding: "22px", borderRadius: "18px", background: "#142B4A",
      color: "#FFFFFF", marginBottom: "18px"
    });
    const eyebrow = document.createElement("div");
    eyebrow.textContent = "YEMZY PAY · MEMBER WORKSPACE";
    Object.assign(eyebrow.style, {fontSize:"10px",fontWeight:"800",letterSpacing:"1.4px",color:"#9FE8CE"});
    const title = document.createElement("h1");
    title.textContent = "Your assigned workspace";
    Object.assign(title.style, {fontSize:"24px",margin:"10px 0 7px",lineHeight:"1.25"});
    const description = document.createElement("p");
    description.textContent = "Only the work and information granted to your role is available here.";
    Object.assign(description.style, {fontSize:"13px",lineHeight:"1.55",color:"#D7E2EF"});
    const workspaceLabel = document.createElement("div");
    workspaceLabel.textContent = (selectedBusiness.business_name || "Business") + " · " +
      (planCode === "business" ? "Business/Enterprise" : planCode.charAt(0).toUpperCase()+planCode.slice(1)) +
      " Workspace — Member access";
    Object.assign(workspaceLabel.style, {
      display:"inline-flex",marginTop:"15px",padding:"8px 11px",borderRadius:"9px",
      background:"rgba(255,255,255,.12)",fontSize:"11px",fontWeight:"700",color:"#FFFFFF"
    });
    const accountNote = document.createElement("p");
    accountNote.textContent = "This is the business owner's workspace. " + personalPlanNote;
    Object.assign(accountNote.style, {fontSize:"11px",lineHeight:"1.5",color:"#D7E2EF",marginTop:"10px"});
    header.append(eyebrow,title,description,workspaceLabel,accountNote);
    shell.appendChild(header);

    const roleNames = [...new Set(permissions.map(item => item.role_name).filter(Boolean))];
    const roleLine = document.createElement("p");
    roleLine.textContent = roleNames.length ? "Your assigned role: " + roleNames.join(", ") : "No role has been assigned to you yet.";
    Object.assign(roleLine.style, {fontSize:"12px",color:"#64748B",margin:"0 2px 16px"});
    shell.appendChild(roleLine);

    const tasks = [];
    if (has("employees.create")) tasks.push({
      title:"Register an employee",
      detail:"Add a new employee to the business. Existing employee records are not included.",
      href:"employee-add.html",
      icon:"+"
    });
    if (has("employees.view")) tasks.push({
      title:"Employee directory",
      detail:"View employee records within your assigned organisational scope.",
      href:"employees.html",
      icon:"👥"
    });
    if (has("payroll.view")) tasks.push({
      title:"Payroll workspace",
      detail:"View payroll information permitted by your role and the business plan.",
      href:"payroll.html",
      icon:"₦"
    });
    const activeBusiness = businesses.find(item => item.business_id === selectedBusinessId);
    if (activeBusiness?.member_role === "owner" && has("payroll.view")) tasks.push({
      title:"Pending payroll approvals",
      detail:"Review payrolls your team has submitted and approve or return them.",
      href:"payroll-approvals.html",
      icon:"✓"
    });
    if (has("payroll.prepare") && has("salary.view")) tasks.push({
      title:"Prepare payroll",
      detail:"Create and revise payroll drafts. Approval and payment actions require separate permissions.",
      href:"create-payroll.html",
      icon:"＋"
    });
    if (has("business.view") && has("employees.view")) tasks.push({
      title:"Business overview",
      detail:"View the business information your role is allowed to access.",
      href:"business-overview.html",
      icon:"▦"
    });
    if (has("reports.view")) tasks.push({
      title:"Business reports",
      detail:"Open reports available to your role.",
      href:"workforce-analytics.html",
      icon:"▤"
    });
    if (has("team.view") || has("team.manage") || has("roles.manage")) tasks.push({
      title:"Team & permissions",
      detail:"Open team administration within your granted permissions.",
      href:"team-management.html",
      icon:"♙"
    });

    if (!tasks.length) {
      const empty = document.createElement("section");
      Object.assign(empty.style, {
        padding:"24px",border:"1px solid #E2E8F0",borderRadius:"15px",
        background:"#FFFFFF",textAlign:"center"
      });
      const emptyTitle = document.createElement("h2");
      emptyTitle.textContent = permissions.length ? "No workspace tasks available" : "Waiting for your role";
      Object.assign(emptyTitle.style,{fontSize:"18px",color:"#142B4A",marginBottom:"8px"});
      const emptyText = document.createElement("p");
      emptyText.textContent = permissions.length
        ? "Your current role has no page-level tasks available. Contact the business owner if you need additional access."
        : "Your invitation has been accepted, but the business owner has not assigned a role yet. You will see your authorised work here once a role is assigned.";
      Object.assign(emptyText.style,{fontSize:"13px",lineHeight:"1.6",color:"#64748B"});
      empty.append(emptyTitle,emptyText);
      shell.appendChild(empty);
    } else {
      const heading = document.createElement("h2");
      heading.textContent = "Your available work";
      Object.assign(heading.style,{fontSize:"17px",color:"#142B4A",margin:"0 2px 12px"});
      shell.appendChild(heading);
      const grid = document.createElement("div");
      Object.assign(grid.style,{display:"grid",gridTemplateColumns:"repeat(auto-fit,minmax(230px,1fr))",gap:"12px"});
      tasks.forEach(task => {
        const link = document.createElement("a");
        link.href = task.href;
        Object.assign(link.style,{
          display:"block",padding:"19px",border:"1px solid #E2E8F0",borderRadius:"15px",
          background:"#FFFFFF",color:"#263445",textDecoration:"none",boxShadow:"0 4px 14px rgba(20,43,74,.045)"
        });
        const icon = document.createElement("span");
        icon.textContent = task.icon;
        Object.assign(icon.style,{display:"grid",placeItems:"center",width:"38px",height:"38px",borderRadius:"11px",background:"#E5F6EF",color:"#0F9D75",fontSize:"20px",fontWeight:"800",marginBottom:"13px"});
        const name = document.createElement("strong");
        name.textContent = task.title;
        Object.assign(name.style,{display:"block",fontSize:"14px",color:"#142B4A",marginBottom:"6px"});
        const detail = document.createElement("span");
        detail.textContent = task.detail;
        Object.assign(detail.style,{display:"block",fontSize:"12px",lineHeight:"1.55",color:"#64748B"});
        link.append(icon,name,detail);
        grid.appendChild(link);
      });
      shell.appendChild(grid);
    }

    const accountFooter = document.createElement("p");
    accountFooter.textContent = "To switch to another business or return to a business you own, open the menu above. Log out is always available there.";
    Object.assign(accountFooter.style,{fontSize:"11px",lineHeight:"1.5",color:"#64748B",margin:"18px 2px 0"});
    shell.appendChild(accountFooter);
    root.appendChild(shell);

    // Keep account controls available while removing links to unassigned modules.
    const sections = elements.sideMenu ? Array.from(elements.sideMenu.querySelectorAll(".drawer-section")) : [];
    sections.forEach(section => {
      const heading = section.querySelector("h2")?.textContent?.toLowerCase() || "";
      if (heading.includes("business management") || heading.includes("account & support") || heading.includes("account action")) return;
      if (heading.includes("workforce")) {
        const link = section.querySelector('a[href="employees.html"]');
        section.hidden = !has("employees.view");
        if (link) link.hidden = !has("employees.view");
      } else if (heading.includes("payroll")) {
        section.hidden = !has("payroll.view");
      } else if (heading.includes("business tools")) {
        section.hidden = true;
      } else if (heading.includes("administration")) {
        const settingsLink = section.querySelector('a[href="settings.html"]');
        if (settingsLink) settingsLink.hidden = true;
        section.hidden = !has("team.view") && !has("team.manage") && !has("roles.manage");
        if (has("team.view") || has("team.manage") || has("roles.manage")) {
          let teamLink = section.querySelector('a[href="team-management.html"]');
          if (!teamLink) {
            teamLink = document.createElement("a");
            teamLink.className = "drawer-item";
            teamLink.href = "team-management.html";
            teamLink.textContent = "Team & Permissions";
            section.appendChild(teamLink);
          }
          teamLink.hidden = false;
        }
      } else if (!heading) {
        section.hidden = false;
      }
    });
    const dashboardLink = elements.sideMenu?.querySelector('.drawer-section a[href="dashboard.html"]');
    if (dashboardLink) dashboardLink.querySelector(".drawer-label")?.replaceChildren(document.createTextNode("My workspace"));
    if (elements.businessName) elements.businessName.textContent = (selectedBusiness.business_name || "Business") + " · " + planCode.toUpperCase();
    if (elements.businessRegistrationButton) elements.businessRegistrationButton.hidden = true;
    return true;
  }

  async function loadBusinesses() {
    const data = await fetchAuthorisedBusinesses();
    await applyAuthorisedBusinesses(data);
    if (selectedBusinessId) {
      const selected = businesses.find(item => item.business_id === selectedBusinessId);
      if (selected && selected.member_role !== "owner") {
        await renderMemberWorkspace(selected);
        return;
      }
      try {
        const { data: promptState, error: promptError } = await supabase.rpc("get_my_subscription_prompt_state", { p_business_id: selectedBusinessId });
        if (!promptError && promptState?.should_show_first_prompt === true) {
          window.location.replace("subscription.html?source=onboarding");
          return;
        }
      } catch (promptError) {
        console.warn("YEMZY PAY: First-plan prompt check unavailable.", promptError);
      }
      await loadBusinessDashboard(selectedBusinessId);
    }
  }

  async function refreshBusinessesForMenu() {
    setBusinessMenuMessage("Loading businesses…");
    try {
      const data = await fetchAuthorisedBusinesses();
      const previousId = selectedBusinessId;
      businesses = data;
      if (!businesses.length) {
        await applyAuthorisedBusinesses(data);
        return;
      }
      const storedId = readSelectedBusinessId();
      const storedIsAuthorised = businesses.some((business) => business.business_id === storedId);
      selectedBusinessId = storedIsAuthorised ? storedId : businesses[0].business_id;
      persistSelectedBusinessId(selectedBusinessId);
      createBusinessSelector();
      if (previousId !== selectedBusinessId) {
        if (elements.employeeList) elements.employeeList.replaceChildren();
        if (elements.employeeSection) elements.employeeSection.hidden = true;
        await loadBusinessDashboard(selectedBusinessId);
      }
      renderBusinessMenu();
    } catch (error) {
      console.error("YEMZY PAY: Business list refresh failed.", error);
      setBusinessMenuMessage("Unable to load businesses. Try again.", true, true);
    }
  }

  function renderDashboardDailyQuote(){const quoteEl=document.getElementById("dashboardDailyQuote");if(!quoteEl)return;const quotes=[{text:"Consistency turns small decisions into lasting progress.",meaning:"Build steadily. The small things you do well today become the strength of tomorrow.",image:"https://images.unsplash.com/photo-1470252649378-9c29740c9fa8?auto=format&fit=crop&w=1400&q=85",alt:"Golden sunrise over a peaceful landscape"},{text:"Build the kind of business people can depend on.",meaning:"Trust grows through honest work, clear records and promises you keep.",image:"https://images.unsplash.com/photo-1500530855697-b586d89ba3ee?auto=format&fit=crop&w=1400&q=85",alt:"Open landscape stretching into the distance"},{text:"Clear records create room for confident decisions.",meaning:"Know where you stand, then take your next step with purpose.",image:"https://images.unsplash.com/photo-1464822759023-fed622ff2c3b?auto=format&fit=crop&w=1400&q=85",alt:"Mountain peaks above the clouds"},{text:"Progress is easier to sustain when the basics are done well.",meaning:"Strong foundations make room for lasting growth.",image:"https://images.unsplash.com/photo-1518837695005-2083093ee35b?auto=format&fit=crop&w=1400&q=85",alt:"Calm ocean meeting the horizon"},{text:"Discipline is doing the important work even when it is quiet.",meaning:"Consistency matters most when nobody is watching.",image:"https://images.unsplash.com/photo-1470770841072-f978cf4d019e?auto=format&fit=crop&w=1400&q=85",alt:"Still lake reflecting distant mountains"},{text:"A strong business is built one thoughtful decision at a time.",meaning:"Pause, consider the facts and choose what moves the business forward.",image:"https://images.unsplash.com/photo-1448375240586-882707db888b?auto=format&fit=crop&w=1400&q=85",alt:"Sunlight filtering through a green forest"},{text:"Lead with purpose. Measure with honesty. Improve with patience.",meaning:"Good leadership is clear about the present and committed to better.",image:"https://images.unsplash.com/photo-1490750967868-88aa4486c946?auto=format&fit=crop&w=1400&q=85",alt:"Flowers blooming in soft natural light"},{text:"Good systems make room for better work.",meaning:"Put dependable processes in place so your people can focus on what matters.",image:"https://images.unsplash.com/photo-1500534623283-312aade485b7?auto=format&fit=crop&w=1400&q=85",alt:"Warm sunlight over a wide open landscape"},{text:"Every well-managed detail strengthens the bigger picture.",meaning:"Care in the everyday work creates confidence in the long-term plan.",image:"https://images.unsplash.com/photo-1511497584788-876760111969?auto=format&fit=crop&w=1400&q=85",alt:"Tall trees in a peaceful woodland"},{text:"Keep your standards high and your next step clear.",meaning:"You do not need every answer today. You need a sound next move.",image:"https://images.unsplash.com/photo-1473448912268-2022ce9509d8?auto=format&fit=crop&w=1400&q=85",alt:"A woodland path in changing light"},{text:"Growth means little without the discipline to sustain it.",meaning:"Build success you can maintain, not pressure you cannot carry.",image:"https://images.unsplash.com/photo-1454496522488-7a8e488e8606?auto=format&fit=crop&w=1400&q=85",alt:"Snow-covered mountain summit"},{text:"Do the work carefully today; let the results speak tomorrow.",meaning:"Patient, consistent effort is a business advantage.",image:"https://images.unsplash.com/photo-1501785888041-af3ef285b470?auto=format&fit=crop&w=1400&q=85",alt:"Peaceful lake and mountain scenery"}];const now=new Date();const day=Math.floor(Date.UTC(now.getFullYear(),now.getMonth(),now.getDate())/86400000);const quote=quotes[((day%quotes.length)+quotes.length)%quotes.length];quoteEl.textContent=quote.text;const meaning=document.getElementById("dashboardQuoteMeaning");if(meaning)meaning.textContent=quote.meaning;const image=document.getElementById("dashboardDailyImage");if(image){image.src=quote.image;image.alt=quote.alt;}}
  function renderTierDashboard(plan, selectedBusiness, employees, summary, entitlements) {
    const root = document.getElementById("dashboard-content");
    if (!root) return;
    let workspace = document.getElementById("tierWorkspace");
    if (!workspace) {
      workspace = document.createElement("section");
      workspace.id = "tierWorkspace";
      workspace.className = "tier-workspace dashboard-shell";
      root.appendChild(workspace);
    }
    root.classList.add("tier-dashboard-active");document.documentElement.dataset.plan=plan;
    if (elements.verificationNotice) elements.verificationNotice.hidden = true;
    ["#businessOverviewCard", ".stats-grid", ".main-grid"].forEach(selector => {
      const node = root.querySelector(selector);
      if (node) node.hidden = true;
    });

    const planName = plan === "business" ? "Business / Enterprise" :
      plan.charAt(0).toUpperCase() + plan.slice(1);
    const total = summary && Number.isFinite(Number(summary.total_count)) ? Number(summary.total_count) : employees.length;
    const active = summary && Number.isFinite(Number(summary.active_count))
      ? Number(summary.active_count) : employees.filter(item => item.status === "active").length;
    const salary = summary && summary.monthly_salary_kobo !== undefined
      ? formatNairaFromKobo(summary.monthly_salary_kobo) : "Not available";
    const verification = selectedBusiness?.verification_status === "verified"
      ? "Verified" : (selectedBusiness?.verification_status || "Unverified").replaceAll("_", " ");
    const features = entitlements?.features || {};
    const overviewFeature = features["payroll.bulk_workspace"];
    const overviewConfig = overviewFeature?.config || {};
    const hasOverview = Boolean(
      overviewFeature?.enabled && overviewConfig.business_overview && overviewConfig.business_overview !== "none"
    );
    const canBrandDashboard = selectedBusiness?.member_role === "owner";
    const companyIdentityMarkup = (
      '<section class="dashboard-branding-hero" id="dashboardCompanyIdentity"><div class="dashboard-branding-visual"><img id="dashboardDailyImage" alt="" loading="lazy"><div class="dashboard-branding-visual-shade"></div></div><div class="dashboard-company-identity"><div class="dashboard-company-identity-main"><button class="dashboard-company-logo-frame" id="dashboardChooseLogo" type="button" aria-label="Open company logo options" aria-haspopup="menu" aria-expanded="false"><img id="dashboardCompanyLogo" alt="Company logo" hidden><span class="dashboard-logo-placeholder" id="dashboardLogoPlaceholder" aria-hidden="true"><svg viewBox="0 0 48 48" focusable="false"><path d="M24 7c-7 0-13 5.7-13 12.8 0 8.8 8.4 17.6 13 21.2 4.6-3.6 13-12.4 13-21.2C37 12.7 31 7 24 7Z" fill="none" stroke="currentColor" stroke-width="2.4"/><path d="M17 27c5.8-.2 10.7-4.4 13.2-11.1M17.2 27.2c.2-4.1 2.2-7.1 5.6-9.1" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"/></svg></span></button><span class="dashboard-company-copy"><strong id="dashboardCompanyName">Your business</strong><a class="dashboard-brand-settings" href="settings.html#company-branding">Brand settings</a></span></div>'+
      (canBrandDashboard ? '<input id="dashboardCompanyLogoFile" type="file" accept="image/png,image/jpeg,image/webp" hidden><div class="dashboard-logo-menu" id="dashboardLogoMenu" role="menu" hidden><button id="dashboardChangeLogo" type="button" role="menuitem">Add logo</button><button id="dashboardRemoveLogo" type="button" role="menuitem" hidden>Remove logo</button></div>' : '')+
      '</div><div class="dashboard-daily-quote"><span class="dashboard-quote-kicker">A THOUGHT FOR TODAY</span><p id="dashboardDailyQuote"></p><small id="dashboardQuoteMeaning"></small></div></section>'
    );
    const overviewMarkup = hasOverview
      ? '<a class="dashboard-overview-link" href="business-overview.html"><span><strong>Business Overview</strong><small>Open your business summary and dedicated analytics.</small></span><span class="dashboard-overview-action">View overview →</span></a>'
      : '<a class="dashboard-overview-link is-locked" href="subscription.html?source=locked-feature&amp;feature=business-overview" aria-label="Business Overview locked. View subscription plans."><span><strong>Business Overview <span class="dashboard-lock" aria-hidden="true">🔒</span></strong><small>Available on an eligible plan. View plans to unlock this area.</small></span><span class="dashboard-overview-action">View plans →</span></a>';

    workspace.innerHTML = `
      ${companyIdentityMarkup}
      <header class="dashboard-shell-heading">
        <div><span class="dashboard-eyebrow">${planName} WORKSPACE</span>
        <h1>Dashboard</h1>
        <p>Your payroll actions, current status and the information that needs your attention.</p></div>
        <span class="dashboard-plan-label">${planName}</span>
      </header>
      <section class="dashboard-actions-panel" aria-label="Quick actions">
        <div class="dashboard-panel-heading"><div><span class="dashboard-eyebrow">QUICK ACTIONS</span><h2>What would you like to do?</h2></div></div>
        <div class="dashboard-action-list">
          <a class="dashboard-action primary" href="employee-add.html"><span class="dashboard-action-icon" aria-hidden="true">＋</span><span><strong>Add employee</strong><small>Register a new employee</small></span></a>
          <a class="dashboard-action" data-payroll-link href="payroll.html"><span class="dashboard-action-icon" aria-hidden="true">₦</span><span><strong>Open payroll</strong><small>Prepare and manage payroll</small></span></a>
        </div>
      </section>
      <div class="dashboard-status-grid">
        <section class="dashboard-status-panel attention-panel" aria-labelledby="dashboardAttentionTitle">
          <div class="dashboard-panel-heading"><div><span class="dashboard-eyebrow">NEEDS ATTENTION</span><h2 id="dashboardAttentionTitle">${verification === "Verified" ? "Business verification complete" : "Complete business verification"}</h2></div><span class="dashboard-status-indicator ${verification === "Verified" ? "is-good" : "is-warning"}"></span></div>
          <p>${verification === "Verified" ? "Your business verification is complete. Payroll actions remain subject to your role and plan permissions." : "Your business is currently " + verification.toLowerCase() + ". Approval and release remain restricted until verification is complete."}</p>
          <a href="settings.html#business-verification">Review business status →</a>
        </section>
        <section class="dashboard-status-panel payroll-status-panel" aria-labelledby="dashboardPayrollTitle">
          <div class="dashboard-panel-heading"><div><span class="dashboard-eyebrow">PAYROLL STATUS</span><h2 id="dashboardPayrollTitle">Payroll workspace</h2></div><span class="dashboard-status-pill ${verification === "Verified" ? "is-good" : "is-warning"}">${verification === "Verified" ? "Ready for access checks" : "Verification required"}</span></div>
          <p>Open the payroll workspace to prepare drafts, review payroll records and follow the approval process available to your business.</p>
          <a data-payroll-link href="payroll.html">Go to payroll →</a>
        </section>
      </div>
      <section class="dashboard-kpi-section" aria-label="Key business numbers">
        <div class="dashboard-panel-heading"><div><span class="dashboard-eyebrow">KEY NUMBERS</span><h2>Your workforce at a glance</h2></div></div>
        <div class="dashboard-kpi-grid">
          <article class="dashboard-kpi"><span class="dashboard-kpi-label">Active employees</span><strong>${active.toLocaleString("en-NG")}</strong><small>Currently active workforce</small></article>
          <article class="dashboard-kpi"><span class="dashboard-kpi-label">Total employee records</span><strong>${total.toLocaleString("en-NG")}</strong><small>Including inactive records</small></article>
          <article class="dashboard-kpi"><span class="dashboard-kpi-label">Monthly salary estimate</span><strong class="dashboard-kpi-money">${salary}</strong><small>Based on current salary records, not payments made</small></article>
        </div>
      </section>
      ${overviewMarkup}
      <section class="dashboard-recent-panel" aria-labelledby="dashboardRecentTitle">
        <div class="dashboard-panel-heading"><div><span class="dashboard-eyebrow">RECENT ACTIVITY</span><h2 id="dashboardRecentTitle">Recent payroll</h2></div><a href="payroll-history.html">View history →</a></div>
        <div id="dashboardRecentPayroll" class="dashboard-recent-list"><p class="dashboard-empty">Loading recent payroll…</p></div>
      </section>`;
    renderDashboardDailyQuote();
  }

  async function loadDashboardBranding(businessId, selectedBusiness) {
    const identity = document.getElementById("dashboardCompanyIdentity");
    if (!identity || !businessId) return;
    const name = selectedBusiness?.business_name || selectedBusiness?.name || "Business";
    const nameNode = document.getElementById("dashboardCompanyName");
    const initialsNode = document.getElementById("dashboardCompanyInitials");
    const logoNode = document.getElementById("dashboardCompanyLogo");
    if (nameNode) nameNode.textContent = name;
    if (initialsNode) initialsNode.textContent = getInitials(name) || "B";
    if (logoNode) { logoNode.hidden = true; logoNode.removeAttribute("src"); }
    if (initialsNode) initialsNode.hidden = false;
    dashboardLogoPath = null;
    const removeButton = document.getElementById("dashboardRemoveLogo");
    if (removeButton) removeButton.hidden = true;
    try {
      const { data, error } = await supabase.from("business_branding")
        .select("logo_path").eq("business_id", businessId).maybeSingle();
      if (error) throw error;
      if (data?.logo_path && logoNode) {
        const { data: publicData } = supabase.storage.from("yemzy-business-logos").getPublicUrl(data.logo_path);
        logoNode.src = publicData.publicUrl;
        logoNode.hidden = false;
        dashboardLogoPath = data.logo_path;
        if (initialsNode) initialsNode.hidden = true;
        if (removeButton) removeButton.hidden = false;
      }
    } catch (error) {
      console.warn("YEMZY PAY: Company dashboard branding could not be loaded.", error);
      // Keep the neutral non-human brand placeholder visible.
    } finally {
      const addButton = document.getElementById("dashboardChangeLogo");
      if (addButton) addButton.textContent = dashboardLogoPath ? "Change logo" : "Add logo";
      if (removeButton) removeButton.hidden = !dashboardLogoPath;
    }
  }

  async function uploadDashboardCompanyLogo(file) {
    const selected=businesses.find(item=>item.business_id===selectedBusinessId);
    const button=document.getElementById("dashboardChooseLogo");
    const input=document.getElementById("dashboardCompanyLogoFile");
    if(!file||dashboardLogoBusy||selected?.member_role!=="owner")return;
    if(!["image/jpeg","image/png","image/webp"].includes(file.type)||file.size>2*1024*1024){if(input)input.value="";return;}
    dashboardLogoBusy=true;if(button)button.disabled=true;
    const ext=file.type==="image/jpeg"?"jpg":file.type==="image/png"?"png":"webp";
    const path=selectedBusinessId+"/"+Date.now()+"-"+Math.random().toString(36).slice(2,10)+"."+ext;
    try{
      const {error:uploadError}=await supabase.storage.from("yemzy-business-logos").upload(path,file,{cacheControl:"31536000",upsert:false,contentType:file.type});
      if(uploadError)throw uploadError;
      const {error:saveError}=await supabase.from("business_branding").upsert({business_id:selectedBusinessId,logo_path:path,updated_at:new Date().toISOString()},{onConflict:"business_id"});
      if(saveError){await supabase.storage.from("yemzy-business-logos").remove([path]);throw saveError;}
      const previous=dashboardLogoPath;
      await loadDashboardBranding(selectedBusinessId,selected);
      if(previous&&previous!==path){const {error}=await supabase.storage.from("yemzy-business-logos").remove([previous]);if(error)console.warn("Previous logo cleanup failed.",error);}
      const menu=document.getElementById("dashboardLogoMenu");if(menu)menu.hidden=true;
    }catch(error){console.error("Dashboard logo upload failed:",error);}
    finally{dashboardLogoBusy=false;if(button)button.disabled=false;if(input)input.value="";}
  }
  async function removeDashboardCompanyLogo(){
    const button=document.getElementById("dashboardRemoveLogo");
    const selected=businesses.find(item=>item.business_id===selectedBusinessId);
    if(!dashboardLogoPath||dashboardLogoBusy||selected?.member_role!=="owner")return;
    dashboardLogoBusy=true;if(button)button.disabled=true;
    try{
      const old=dashboardLogoPath;
      const {error}=await supabase.from("business_branding").update({logo_path:null,updated_at:new Date().toISOString()}).eq("business_id",selectedBusinessId);
      if(error)throw error;
      dashboardLogoPath=null;
      await loadDashboardBranding(selectedBusinessId,selected);
      const {error:cleanup}=await supabase.storage.from("yemzy-business-logos").remove([old]);
      if(cleanup)console.warn("Logo image cleanup failed.",cleanup);
    }catch(error){console.error("Dashboard logo removal failed:",error);}
    finally{dashboardLogoBusy=false;if(button)button.disabled=false;}
  }
  async function loadRecentPayroll(businessId) {
    const target = document.getElementById("dashboardRecentPayroll");
    if (!target || !businessId) return;
    try {
      const { data, error } = await supabase.rpc("get_payroll_history", {
        p_business_id: businessId, p_limit: 3, p_offset: 0
      });
      if (error) throw error;
      const rows = Array.isArray(data) ? data : [];
      target.replaceChildren();
      if (!rows.length) {
        const empty = document.createElement("p");
        empty.className = "dashboard-empty";
        empty.textContent = "No payroll runs have been recorded yet.";
        target.appendChild(empty);
        return;
      }
      rows.forEach(run => {
        const row = document.createElement("article");
        row.className = "dashboard-recent-row";
        const copy = document.createElement("div");
        copy.className = "dashboard-recent-copy";
        const title = document.createElement("strong");
        const dateLabel = value => {
          if (!value) return "—";
          const date = new Date(value + (String(value).length === 10 ? "T00:00:00" : ""));
          return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat("en-NG",{day:"numeric",month:"short",year:"numeric"}).format(date);
        };
        title.textContent = (run.pay_frequency || "Payroll") + " · " + dateLabel(run.period_start) + " – " + dateLabel(run.period_end);
        const meta = document.createElement("small");
        meta.textContent = "Created " + dateLabel(run.created_at);
        copy.append(title,meta);
        const amount = document.createElement("strong");
        amount.className = "dashboard-recent-amount";
        amount.textContent = run.is_sandbox ? "Development sandbox" :
          run.total_obligation_kobo == null ? "Salary details restricted" : formatNairaFromKobo(run.total_obligation_kobo);
        const status = document.createElement("span");
        status.className = "dashboard-recent-status";
        status.textContent = run.is_sandbox ? "Sandbox" : String(run.status || "Unknown").replaceAll("_"," ");
        const link = document.createElement("a");
        link.href = "payroll-detail.html?run=" + encodeURIComponent(run.id);
        link.textContent = "Open →";
        link.className = "dashboard-recent-open";
        row.append(copy,amount,status,link);
        target.appendChild(row);
      });
    } catch (error) {
      console.warn("YEMZY PAY: Recent payroll could not be loaded.", error);
      target.replaceChildren();
      const fallback = document.createElement("p");
      fallback.className = "dashboard-empty";
      fallback.textContent = "Recent payroll is temporarily unavailable. Open Payroll History to check your records.";
      target.appendChild(fallback);
    }
  }

  async function loadBusinessDashboard(businessId) {
    if (!businessId) {
      return;
    }
    const requestId = ++dashboardRequestId;
    showLoadingValues();
    if (elements.employeeList) elements.employeeList.replaceChildren();
    if (elements.employeeSection) elements.employeeSection.hidden = true;
    showMessage("Loading your business information...");
    try {
      const belongsToUser = businesses.some(
        (business) =>
          business.business_id === businessId
      );
      if (!belongsToUser) {
        throw new Error(
          "This business is not available to your account."
        );
      }
      const selectedBusiness = businesses.find((business) => business.business_id === businessId);
      const employeeRpc = selectedBusiness?.member_role === "owner"
        ? "list_employees_owner"
        : "list_employees_safe";
      const [employeeResult,summaryResult,entitlementResult,notificationResult]=await Promise.all([
        supabase.rpc(employeeRpc,{p_business_id:businessId}),
        supabase.rpc("get_employee_summary",{p_business_id:businessId}),
        supabase.rpc("get_business_entitlements",{p_business_id:businessId}),
        supabase.rpc("get_my_unread_notification_count",{p_business_id:businessId})
      ]);
      if(requestId!==dashboardRequestId)return;
      if(entitlementResult.error || !entitlementResult.data || !entitlementResult.data.plan_code) {
        throw new Error("We couldn't confirm this business subscription yet. Your dashboard is paused to avoid showing the wrong plan. Please refresh or try again.");
      }
      if(employeeResult.error)throw new Error("We couldn't load employees for this business. Please try again.");
      if(!Array.isArray(employeeResult.data))throw new Error("The employee information returned was invalid.");
      const employees=employeeResult.data.filter(employee=>employee.business_id===businessId&&typeof employee.full_name==="string"&&employee.full_name.trim().length>0&&(employee.status==="active"||employee.status==="inactive"));
      const summary=summaryResult.error?null:summaryResult.data;
      if(summaryResult.error)console.error("YEMZY PAY: Employee summary unavailable.",summaryResult.error);
      updateStatistics(employees,summary);
      const activePlan = String(entitlementResult.data?.plan_code || "free").toLowerCase();
      if (["free","starter","professional","business"].includes(activePlan)) {
        document.documentElement.dataset.plan = activePlan;
        document.documentElement.dataset.planSource = "server";
      }
      renderTierDashboard(activePlan, selectedBusiness, employees, summary, entitlementResult.data);
      await loadDashboardBranding(businessId, selectedBusiness);
      await loadRecentPayroll(businessId);
      const features=entitlementResult.data?.features||{};
      const overviewFeature=features["payroll.bulk_workspace"];
      const overviewConfig=overviewFeature?.config||{};
      const hasOverview=!entitlementResult.error&&!!overviewFeature?.enabled&&!!overviewConfig.business_overview&&overviewConfig.business_overview!=="none";
      if(elements.businessOverviewCard)elements.businessOverviewCard.hidden=!hasOverview;
      const canOpenBusinessTools=!!features["team.user_seats"]?.enabled||!!features["employees.bulk_import_export"]?.enabled||!!features["employees.bulk_approval_workflow"]?.enabled||!!features["employees.bulk_error_reports"]?.enabled||!!features["reports.executive_intelligence"]?.enabled||!!features["security.audit_trails"]?.enabled||!!features["enterprise.account_management"]?.enabled||hasOverview||!!overviewConfig.financial_reports&&overviewConfig.financial_reports!=="none";
      const businessToolsLink=document.getElementById("drawerBusinessTools");
      if(businessToolsLink)businessToolsLink.hidden=!canOpenBusinessTools;
      if(entitlementResult.error)console.error("YEMZY PAY: Business Overview entitlement unavailable.",entitlementResult.error);
      if(elements.notificationCountBadge){
        const unreadCount=Number(notificationResult.data||0);
        elements.notificationCountBadge.hidden=!!notificationResult.error||!Number.isFinite(unreadCount)||unreadCount<1;
        elements.notificationCountBadge.textContent=unreadCount>99?"99+":String(unreadCount);
      }
      if(notificationResult.error)console.error("YEMZY PAY: Notification count unavailable.",notificationResult.error);
      renderEmployees(employees);
      clearMessage();
    } catch (error) {
      if (requestId !== dashboardRequestId) {
        return;
      }
      console.error("YEMZY PAY dashboard error:", error);
      if (elements.statValues) {
        elements.statValues.forEach((element) => {
          element.textContent = "—";
        });
      }
      if (elements.employeeSection) {
        elements.employeeSection.hidden = true;
      }
      if (elements.employeeList) elements.employeeList.replaceChildren();
      showMessage(
        error.message ||
        "Something went wrong while loading your dashboard.",
        true
      );
    }
  }

  let previousBodyOverflow = "";
  let drawerInertState = null;

  function makeBackgroundInert(targets) {
    const previousStates = new Map();
    targets.filter(Boolean).forEach((target) => {
      previousStates.set(target, target.inert);
      target.inert = true;
    });
    return previousStates;
  }

  function restoreBackgroundInert(previousStates) {
    if (!previousStates) return;
    previousStates.forEach((wasInert, target) => {
      target.inert = wasInert;
    });
    previousStates.clear();
  }

  function getVisibleFocusable(container) {
    if (!container) return [];
    const selector = ["button", "a[href]", "input:not([type='hidden'])", "select", "textarea", "[tabindex]"].join(", ");
    return Array.from(container.querySelectorAll(selector)).filter((item) => {
      if (item.disabled || item.getAttribute("aria-disabled") === "true" || item.tabIndex < 0 || item.closest("[hidden], [aria-hidden='true']")) return false;
      const style = window.getComputedStyle(item);
      return style.display !== "none" && style.visibility !== "hidden" && item.getClientRects().length > 0;
    });
  }

  function getDrawerFocusable() {
    return getVisibleFocusable(elements.sideMenu);
  }

  function trapFocus(event, container, getFocusable, fallback) {
    const focusable = getFocusable();
    if (!focusable.length) {
      event.preventDefault();
      (fallback || container)?.focus();
      return;
    }
    const first = focusable[0];
    const last = focusable[focusable.length - 1];
    const activeIndex = focusable.indexOf(document.activeElement);
    if (focusable.length === 1) {
      event.preventDefault();
      first.focus();
    } else if (event.shiftKey && (document.activeElement === first || activeIndex === -1)) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && (document.activeElement === last || activeIndex === -1)) {
      event.preventDefault();
      first.focus();
    }
  }

  function openDrawer() {
    if (!elements.sideMenu || !elements.drawerOverlay) return;
    elements.sideMenu.hidden = false;
    elements.drawerOverlay.hidden = false;
    elements.sideMenu.setAttribute("aria-hidden", "false");
    elements.menuToggle?.setAttribute("aria-expanded", "true");
    elements.businessButton?.setAttribute("aria-expanded", "true");
    if (elements.businessSubmenu) elements.businessSubmenu.hidden = false;
    previousBodyOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    drawerInertState = makeBackgroundInert([elements.dashboardContent, elements.bottomNav]);
    const firstFocusable = getDrawerFocusable()[0];
    (firstFocusable || elements.sideMenu).focus();
    refreshBusinessesForMenu();
  }

  function closeDrawer(returnFocus = true) {
    if (!elements.sideMenu || elements.sideMenu.hidden) return;
    elements.sideMenu.hidden = true;
    elements.drawerOverlay.hidden = true;
    elements.sideMenu.setAttribute("aria-hidden", "true");
    elements.menuToggle?.setAttribute("aria-expanded", "false");
    elements.businessButton?.setAttribute("aria-expanded", "false");
    if (elements.businessSubmenu) elements.businessSubmenu.hidden = true;
    document.body.style.overflow = previousBodyOverflow;
    restoreBackgroundInert(drawerInertState);
    drawerInertState = null;
    if (returnFocus) elements.menuToggle?.focus();
  }

  function bindDashboardInteractions() {
    // Fail closed: never let a locked Payroll link navigate to payroll.html,
    // even while access checks are still running or a card was just rendered.
    document.addEventListener("click", (event) => {
      const link = event.target.closest('a[href="payroll.html"], a[data-payroll-link]');
      if (!link || payrollAccessGranted) return;
      event.preventDefault();
      event.stopPropagation();
      window.location.hash = "payroll-locked";
    }, true);

    document.addEventListener("click",event=>{const logoButton=event.target.closest("#dashboardChooseLogo");const menu=document.getElementById("dashboardLogoMenu");if(logoButton&&menu){menu.hidden=!menu.hidden;logoButton.setAttribute("aria-expanded",String(!menu.hidden));}else if(event.target.closest("#dashboardChangeLogo")){if(menu)menu.hidden=true;document.getElementById("dashboardChooseLogo")?.setAttribute("aria-expanded","false");document.getElementById("dashboardCompanyLogoFile")?.click();}else if(event.target.closest("#dashboardRemoveLogo")){if(menu)menu.hidden=true;document.getElementById("dashboardChooseLogo")?.setAttribute("aria-expanded","false");removeDashboardCompanyLogo();}else if(!event.target.closest("#dashboardLogoMenu")){if(menu)menu.hidden=true;document.getElementById("dashboardChooseLogo")?.setAttribute("aria-expanded","false");}});
    document.addEventListener("change",event=>{if(event.target?.id==="dashboardCompanyLogoFile")uploadDashboardCompanyLogo(event.target.files?.[0]);});
    elements.menuToggle?.addEventListener("click", () => {
      if (elements.sideMenu && !elements.sideMenu.hidden) closeDrawer();
      else openDrawer();
    });
    elements.drawerClose?.addEventListener("click", () => closeDrawer());
    elements.drawerOverlay?.addEventListener("click", () => closeDrawer());
    elements.businessButton?.addEventListener("click", () => {
      const expanded = elements.businessButton.getAttribute("aria-expanded") === "true";
      elements.businessButton.setAttribute("aria-expanded", String(!expanded));
      elements.businessSubmenu.hidden = expanded;
      if (!expanded && !businesses.length) refreshBusinessesForMenu();
    });
    elements.businessRegistrationButton?.addEventListener("click", () => {
      closeDrawer(false);
      window.location.href = "setup.html?mode=registration";
    });
    elements.addBusinessButton?.addEventListener("click", () => {
      closeDrawer(false);
      window.location.href = "setup.html?mode=add";
    });
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape") {
        closeDrawer();
        return;
      }
      if (event.key !== "Tab") return;
      if (elements.sideMenu && !elements.sideMenu.hidden) {
        trapFocus(event, elements.sideMenu, getDrawerFocusable, elements.drawerClose);
      }
    });
  }

  async function init() {
    initElements();
    showLoadingValues();
    bindDashboardInteractions();

    if (elements.logoutButton) {
      elements.logoutButton.addEventListener("click", async () => {
        elements.logoutButton.disabled = true;
        elements.logoutButton.textContent = "Logging out...";
        closeDrawer(false);
        try {
          await auth.logout();
        } catch (logoutError) {
          console.error("YEMZY PAY: Logout failed.", logoutError);
          elements.logoutButton.disabled = false;
          elements.logoutButton.textContent = "Log out";
          showMessage("We couldn't log you out. Please check your connection and try again.", true);
        }
      });
    }

    try {
      const session = await auth.requireAuth();
      if (!session) return;
      const { data: { user }, error } = await supabase.auth.getUser();
      if (error || !user) {
        showMessage("We couldn't verify your session. Please log in again.", true);
        return;
      }
      currentUserId = user.id;
      isDeveloperAccount = auth.isDeveloperEmail?.(user.email) === true;
      await loadProfile(user);
      await loadBusinesses();
    } catch (error) {
      console.error("YEMZY PAY dashboard initialisation error:", error);
      showMessage(error.message || "We couldn't load your dashboard. Please try again.", true);
      if (elements.businessSubmenu) setBusinessMenuMessage("Unable to load businesses. Try again.", true, true);
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener(
      "DOMContentLoaded",
      init,
      { once: true }
    );
  } else {
    init();
  }
})();
