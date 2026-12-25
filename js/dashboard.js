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
    let messageElement = document.getElementById("dashboard-status-message");
    if (!messageElement) {
      messageElement = document.createElement("p");
      messageElement.id = "dashboard-status-message";
      messageElement.className = "dashboard-status-message";
      messageElement.setAttribute("role", "status");
      messageElement.setAttribute("aria-live", "polite");
      const content = document.getElementById("dashboard-content");
      const dashboard = document.getElementById("dashboard");
      if (content?.parentNode) {
        content.parentNode.insertBefore(messageElement, content);
      } else if (dashboard) {
        dashboard.appendChild(messageElement);
      }
    }
    messageElement.textContent = message;
    messageElement.classList.toggle("error", !!isError);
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

  function dashboardProfitLossGraph(data){
    const values=Array.isArray(data?.trend)?data.trend:[];
    if(!values.length)return '<div class="dashboard-profit-empty">Your income and expenses graph will appear here when financial transactions are recorded.</div>';
    let running=0;
    const points=values.map((item,index)=>({item,index,daily:Number(item.net_kobo||0),value:(running+=Number(item.net_kobo||0))}));
    const low=Math.min(0,...points.map(p=>p.value)),high=Math.max(0,...points.map(p=>p.value)),range=Math.max(1,high-low),min=low-range*.12,max=high+range*.12;
    const left=52,right=664,top=14,bottom=112,w=right-left,h=bottom-top;
    const x=i=>points.length>1?left+i*w/(points.length-1):(left+right)/2;
    const y=v=>bottom-(v-min)/(max-min)*h;
    points.forEach(p=>{p.x=x(p.index);p.y=y(p.value)});
    let path="M "+points[0].x+" "+points[0].y;
    for(let i=0;i<points.length-1;i++){const a=points[i],b=points[i+1],dx=(b.x-a.x)/3;path+=" C "+(a.x+dx)+" "+a.y+" "+(b.x-dx)+" "+b.y+" "+b.x+" "+b.y;}
    const zero=y(0),last=points[points.length-1],planCode=document.documentElement.dataset.plan,brandTone=planCode==="professional"?"#0A75A8":planCode==="starter"?"#0F9D75":planCode==="business"?"#B9944E":"#64748B",tone=running<0?"#C62828":brandTone;
    const area=points.length>1?'<path d="'+path+' L '+right+' '+zero+' L '+left+' '+zero+' Z" fill="'+tone+'" opacity=".09"/>':"";
    const labels=[...new Set([0,Math.floor((points.length-1)/2),points.length-1])].map(i=>{const d=new Date(String(points[i].item.date)+"T00:00:00");return '<span>'+(!Number.isNaN(d.getTime())?d.toLocaleDateString("en-NG",{day:"numeric",month:"short"}):"")+'</span>'}).join("");
    const grid=[0,.5,1].map(t=>'<line x1="'+left+'" y1="'+(top+t*h)+'" x2="'+right+'" y2="'+(top+t*h)+'" stroke="var(--yp-line,#E2E8F0)" stroke-dasharray="3 5"/>').join("");
    return '<div class="dashboard-profit-graph"><div class="dashboard-profit-graph-head"><span>Net performance</span><strong style="color:'+tone+'">'+(running>0?"+":running<0?"−":"")+formatNairaFromKobo(Math.abs(running))+'</strong></div><svg viewBox="0 0 680 132" role="img" aria-label="Cumulative daily income minus expenses over the last 30 days" preserveAspectRatio="none">'+grid+area+'<path d="'+path+'" fill="none" stroke="'+tone+'" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/><circle cx="'+last.x+'" cy="'+last.y+'" r="4" fill="'+tone+'" stroke="var(--yp-surface,#fff)" stroke-width="2"/></svg><div class="dashboard-profit-axis">'+labels+'</div></div>';
  }

  function renderTierDashboard(plan, selectedBusiness, employees, summary, entitlements, extras = {}) {
 const root=document.getElementById("dashboard-content");if(!root)return;root.replaceChildren();document.documentElement.dataset.plan=plan;document.documentElement.dataset.planSource="server";
 const features=entitlements?.features||{},cfg=features["payroll.bulk_workspace"]?.config||{},tier=String(cfg.business_overview||"none"),allowed=plan!=="free"&&!!features["payroll.bulk_workspace"]?.enabled&&["basic","full","advanced"].includes(tier);
 const free=plan==="free",starter=plan==="starter",pro=plan==="professional",biz=plan==="business",planName=biz?"Business / Enterprise":plan[0].toUpperCase()+plan.slice(1);
 const active=Number(summary?.active_count??employees.filter(e=>e.status==="active").length),limit=Number(features["workforce.employee_limit"]?.limit??({free:10,starter:30,professional:200,business:5000}[plan]||10));
 const money=v=>v==null?"Not available":formatNairaFromKobo(v),date=v=>{if(!v)return"Date unavailable";const d=new Date(String(v).length===10?v+"T00:00:00":v);return Number.isNaN(d.getTime())?"Date unavailable":new Intl.DateTimeFormat("en-NG",{day:"numeric",month:"short",year:"numeric"}).format(d)},esc=v=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
 const runs=Array.isArray(extras.payrollRows)?extras.payrollRows:[];
 const monthlyRuns=runs.filter(r=>String(r.pay_frequency||"").toLowerCase()==="monthly"&&r.total_obligation_kobo!=null&&!["cancelled","rejected"].includes(String(r.status||"").toLowerCase()));
 let payrollChangeText="No previous-month payroll comparison is available yet.";
 if(monthlyRuns.length>1){const current=monthlyRuns[0],previous=monthlyRuns[1],cd=new Date(String(current.period_end)+"T00:00:00"),pd=new Date(String(previous.period_end)+"T00:00:00"),gap=(cd.getFullYear()-pd.getFullYear())*12+cd.getMonth()-pd.getMonth(),base=Math.abs(Number(previous.total_obligation_kobo)),delta=Number(current.total_obligation_kobo)-Number(previous.total_obligation_kobo);if(gap===1&&base>0)payrollChangeText="Payroll "+(delta>0?"increased":delta<0?"decreased":"was unchanged")+" by "+(Math.abs(delta)/base*100).toFixed(1)+"% compared with last month."}
 const seats=extras.seatUsage||{},seatLimit=Number(seats.seat_limit??(features["team.user_seats"]?.limit!=null?Number(features["team.user_seats"].limit)+1:0)),seatUsed=Number(seats.used_seats??seats.member_count??0),branches=Array.isArray(extras.structure?.branches)?extras.structure.branches:[];
 const depts=new Map();employees.forEach(e=>{const n=String(e.department||"").trim();if(n)depts.set(n,(depts.get(n)||0)+1)});
 const actions=['<a class="tier-action primary" href="employee-add.html">＋ Add employee</a>','<a class="tier-action" href="employees.html">View employees →</a>','<a class="tier-action" data-payroll-link href="payroll.html">Continue payroll →</a>'];
 if(features["employees.bulk_import_export"]?.enabled)actions.push('<a class="tier-action" href="bulk-registration.html">Bulk import →</a>');
 if(starter||pro||biz)actions.push('<a class="tier-action" href="payroll-reports.html">Reports →</a>');
 if(!free&&features["team.user_seats"]?.enabled)actions.push('<a class="tier-action" href="team-management.html">Team & permissions →</a>');
 if(features["business.branches"]?.enabled)actions.push('<a class="tier-action" href="branches.html">Manage branches →</a>');
 const logo=(pro||biz)?'<div class="dashboard-branding-hero" id="dashboardCompanyIdentity"><div class="dashboard-company-identity"><div class="dashboard-company-identity-main"><button class="dashboard-company-logo-frame" id="dashboardChooseLogo" type="button" aria-label="Company logo options" aria-haspopup="menu" aria-expanded="false"><img id="dashboardCompanyLogo" alt="Company logo" hidden><span class="dashboard-logo-placeholder" id="dashboardLogoPlaceholder" aria-hidden="true">Y</span></button><span class="dashboard-company-copy"><strong id="dashboardCompanyName">Your business</strong><small class="dashboard-company-caption">Company workspace</small></span></div>'+(selectedBusiness?.member_role==="owner"?'<input id="dashboardCompanyLogoFile" type="file" accept="image/png,image/jpeg,image/webp" hidden><div class="dashboard-logo-menu" id="dashboardLogoMenu" role="menu" hidden><button id="dashboardChangeLogo" type="button" role="menuitem">Add / change logo</button><button id="dashboardRemoveLogo" type="button" role="menuitem" hidden>Remove logo</button></div>':'')+'</div></div>' : "";
 const verification=selectedBusiness?.verification_status==="verified"?"":'<section class="dashboard-verify"><strong>Business verification is incomplete</strong><p>Complete verification before payroll approval and release. Draft access follows your permissions.</p><a href="settings.html#business-verification">Review verification →</a></section>';
 const employeeLimitNote=free&&active>limit?'You are '+(active-limit)+' employees above your Free limit. Existing records are safe, but you cannot add or restore employees.':Math.max(0,limit-active)+' employee spaces remaining';const cards=['<article class="tier-kpi"><span class="tier-kpi-label">Active employees</span><strong class="tier-kpi-value">'+active.toLocaleString("en-NG")+' <small>/ '+limit.toLocaleString("en-NG")+'</small></strong><span class="tier-kpi-note '+(free&&active>limit?'dashboard-over-limit':'')+'">'+esc(employeeLimitNote)+'</span></article>'];
 if(free){const nextLabel=extras.nextPayroll?.status==="error"?"Schedule unavailable":extras.nextPayroll?.status==="not_configured"?"Not scheduled":money(extras.nextPayroll?.amount_kobo);const nextNote=extras.nextPayroll?.status==="error"?"We could not load pay schedules. Please try again.":extras.nextPayroll?.status==="not_configured"?"Salary records alone do not set a payday. Add employee pay schedules to calculate this estimate.":extras.nextPayroll?extras.nextPayroll.employee_count+" employees · "+date(extras.nextPayroll.payday_date):"Pay schedule details are unavailable.";cards.push('<article class="tier-kpi"><span class="tier-kpi-label">Estimated next payroll</span><strong class="tier-kpi-value tier-kpi-money">'+esc(nextLabel)+'</strong><span class="tier-kpi-note">'+esc(nextNote)+'</span></article>','<article class="tier-kpi"><span class="tier-kpi-label">Payroll draft progress</span><strong class="tier-kpi-value">0 of 1 reviewed</strong><span class="tier-kpi-note">Start an individual payroll draft to track progress.</span></article>')}
 else{const latest=runs[0];if(starter)cards.push('<article class="tier-kpi"><span class="tier-kpi-label">Bulk payroll draft status</span><strong class="tier-kpi-value">'+esc(latest?.status||"No active draft")+'</strong><span class="tier-kpi-note">Combined payroll for active employees</span></article>');cards.push('<article class="tier-kpi"><span class="tier-kpi-label">Monthly salary estimate</span><strong class="tier-kpi-value tier-kpi-money">'+esc(money(summary?.monthly_salary_kobo))+'</strong><span class="tier-kpi-note">Active employee salary records</span></article>');if(features["team.user_seats"]?.enabled&&seatLimit)cards.push('<article class="tier-kpi"><span class="tier-kpi-label">Team seats used</span><strong class="tier-kpi-value">'+seatUsed+' / '+seatLimit+'</strong><span class="tier-kpi-note">Owner and additional members</span></article>')}
 let overview="";
 if(free)overview='<section class="dashboard-lock-card"><span class="dashboard-lock-symbol" aria-hidden="true">🔒</span><div><strong>Business Overview</strong><p>Business performance summaries and insights are included with Starter and higher plans.</p></div><span class="dashboard-starter-pill">Starter</span><a class="dashboard-unlock-button" href="subscription.html?source=locked-feature&amp;feature=business-overview">Unlock with Starter</a></section>';
 else if(allowed){const d=extras.overviewData?.summary,has=Number(d?.transaction_count||0)>0;overview='<section class="tier-panel dashboard-overview-panel"><div class="tier-panel-head"><div><h2>Business Overview</h2><span>'+(tier==="basic"?"Basic business summary":biz?"Organization summary":"Business performance summary")+'</span></div><a href="business-overview.html">View full overview →</a></div>'+(has?'<div class="dashboard-overview-metrics"><article><small>Total income</small><strong>'+esc(money(d.total_income_kobo))+'</strong></article><article><small>Total expenses</small><strong>'+esc(money(d.total_expenses_kobo))+'</strong></article><article><small>Net activity</small><strong>'+esc(money(d.net_kobo))+'</strong></article></div>'+dashboardProfitLossGraph(extras.overviewData)+'<p class="tier-kpi-note">'+Number(d.transaction_count).toLocaleString("en-NG")+' completed transactions in the last 30 days.</p>':'<p class="tier-kpi-note">No completed business transactions have been recorded in the last 30 days.</p>'+dashboardProfitLossGraph(extras.overviewData))+'</section>'}
 else overview='<section class="dashboard-lock-card"><span class="dashboard-lock-symbol" aria-hidden="true">🔒</span><div><strong>Business Overview</strong><p>Upgrade your workspace to unlock business performance summaries.</p></div><a class="dashboard-unlock-button" href="subscription.html?source=locked-feature&amp;feature=business-overview">View plans</a></section>';
 const approvals=Array.isArray(extras.approvalInbox)?extras.approvalInbox:[],failed=runs.filter(r=>String(r.status||"").toLowerCase().includes("fail")).length,attention=[];
 if(approvals.length)attention.push('<li>'+approvals.length+' payroll approvals pending <a href="payroll-approvals.html">Review →</a></li>');
 if(failed)attention.push('<li>'+failed+' payroll items need payment attention <a href="payroll-history.html">Review →</a></li>');
 const states=[["Draft",["draft"]],["Reviewed",["reviewed","pending_approval","submitted_for_approval"]],["Approved",["approved","ready_for_release","released_for_payment"]],["Paid",["paid","partially_paid"]]];
 const pipeline=states.map(([label,keys])=>'<div><strong>'+runs.filter(r=>keys.includes(String(r.status||"").toLowerCase())).length+'</strong><small>'+label+'</small></div>').join("");
 const payrollStatus=(pro||biz)?'<div class="dashboard-pipeline">'+pipeline+'</div>':'<p class="tier-kpi-note">'+(free?"Individual payroll drafts, one employee at a time.":"Combined payroll preparation for active employees.")+'</p>';
 const deptRows=[...depts.entries()].slice(0,5).map(([n,c])=>'<div><span>'+esc(n)+'</span><b>'+c+'</b></div>').join("");
 const deptMarkup=(pro||biz)&&deptRows?'<div class="dashboard-compact-list"><strong>Department workforce</strong>'+deptRows+'</div>':'';
 const branchRows=branches.slice(0,5).map(b=>'<div><span>'+esc(b.name||"Branch")+'</span><b>Active</b></div>').join("");
 const branchMarkup=biz&&features["business.branches"]?.enabled&&branchRows?'<div class="dashboard-compact-list"><strong>Branches</strong>'+branchRows+'</div>':'';
 const recent=runs.slice(0,3).map(r=>{const f=String(r.pay_frequency||"").toLowerCase(),label=!f||f==="mixed"?"Payroll run":f.replaceAll("_"," ")+" payroll",amount=r.is_sandbox?"Development sandbox":r.total_obligation_kobo==null?"Salary details restricted":money(r.total_obligation_kobo);return'<article class="dashboard-recent-row"><div><strong>'+esc(label)+'</strong><small>'+esc(date(r.period_start))+' – '+esc(date(r.period_end))+' · Created '+esc(date(r.created_at))+'</small></div><strong class="dashboard-recent-amount">'+esc(amount)+'</strong><span>'+esc(String(r.status||"Unknown").replaceAll("_"," "))+'</span><a href="payroll-detail.html?run='+encodeURIComponent(r.id)+'">Open →</a></article>'}).join("")||'<p class="tier-kpi-note">No payroll runs have been recorded yet.</p>';
 root.innerHTML=logo+'<header class="dashboard-shell-heading"><div><span class="tier-kicker">'+esc(planName)+' WORKSPACE</span><h1>Dashboard</h1><p>Business actions, payroll status and the work that needs attention.</p></div><span class="dashboard-plan-label">'+esc(planName)+'</span></header>'+verification+
 '<section class="tier-panel dashboard-quick-panel"><div class="tier-panel-head"><h2>Quick Actions</h2><span>Common tasks</span></div><div class="dashboard-quick-actions">'+actions.join("")+'</div></section>'+
 '<section class="dashboard-summary-section"><div class="tier-kpis">'+cards.join("")+'</div>'+(starter?'<p class="dashboard-payroll-change">'+esc(payrollChangeText)+'</p>':'')+'</section>'+overview+
 '<div class="dashboard-status-grid"><section class="tier-panel"><div class="tier-panel-head"><h2>Needs Attention</h2></div>'+(attention.length?'<ul class="dashboard-attention-list">'+attention.join("")+'</ul>':'<p class="tier-kpi-note dashboard-attention-empty">No outstanding payroll attention items.</p>')+'</section><section class="tier-panel"><div class="tier-panel-head"><h2>Payroll Status</h2><a href="payroll.html" data-payroll-link>Open payroll →</a></div>'+payrollStatus+deptMarkup+branchMarkup+'</section></div>'+
 '<section class="tier-panel dashboard-recent-panel"><div class="tier-panel-head"><h2>Recent Payroll</h2><a href="payroll-history.html">View history →</a></div><div class="dashboard-recent-list">'+recent+'</div></section>';
}
async function loadDashboardBranding(businessId, selectedBusiness) {
    const identity = document.getElementById("dashboardCompanyIdentity");
    if (!identity || !businessId) return;
    const name = selectedBusiness?.business_name || selectedBusiness?.name || "Business";
    const nameNode = document.getElementById("dashboardCompanyName");
    const placeholderNode = document.getElementById("dashboardLogoPlaceholder");
    const logoNode = document.getElementById("dashboardCompanyLogo");
    if (nameNode) nameNode.textContent = name;
    if (logoNode) { logoNode.hidden = true; logoNode.removeAttribute("src"); }
    if (placeholderNode) placeholderNode.hidden = false;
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
        if (placeholderNode) placeholderNode.hidden = true;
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
    if(!file||dashboardLogoBusy)return;
    if(selected?.member_role!=="owner"){showMessage("Only the business owner can update the company logo.",true);return;}
    if(!["image/jpeg","image/png","image/webp"].includes(file.type)||file.size>2*1024*1024){showMessage("Choose a PNG, JPG or WebP logo under 2 MB.",true);if(input)input.value="";return;}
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
      showMessage("Company logo updated successfully.");
    }catch(error){console.error("Dashboard logo upload failed:",error);showMessage("We couldn’t upload the company logo. Please try again.",true);}
    finally{dashboardLogoBusy=false;if(button)button.disabled=false;if(input)input.value="";}
  }
  async function removeDashboardCompanyLogo(){
    const button=document.getElementById("dashboardRemoveLogo");
    const selected=businesses.find(item=>item.business_id===selectedBusinessId);
    if(!dashboardLogoPath||dashboardLogoBusy)return;
    if(selected?.member_role!=="owner"){showMessage("Only the business owner can remove the company logo.",true);return;}
    dashboardLogoBusy=true;if(button)button.disabled=true;
    try{
      const old=dashboardLogoPath;
      const {error}=await supabase.from("business_branding").update({logo_path:null,updated_at:new Date().toISOString()}).eq("business_id",selectedBusinessId);
      if(error)throw error;
      dashboardLogoPath=null;
      await loadDashboardBranding(selectedBusinessId,selected);
      const {error:cleanup}=await supabase.storage.from("yemzy-business-logos").remove([old]);
      if(cleanup)console.warn("Logo image cleanup failed.",cleanup);
      showMessage("Company logo removed.");
    }catch(error){console.error("Dashboard logo removal failed:",error);showMessage("We couldn’t remove the company logo. Please try again.",true);}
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

  async function getFreeNextPayrollEstimate(businessId) {
 const start=new Date(),end=new Date(start.getTime()+30*86400000);
 const iso=d=>new Date(d.getTime()-d.getTimezoneOffset()*60000).toISOString().slice(0,10);
 const {data,error}=await supabase.rpc("get_payroll_schedule",{p_business_id:businessId,p_from_date:iso(start),p_to_date:iso(end)});
 if(error)throw error;
 const rows=Array.isArray(data)?data:[];
 if(!rows.length)return {status:"not_configured"};
 const next=[...rows].sort((a,b)=>String(a.payday_date).localeCompare(String(b.payday_date)))[0].payday_date;
 const due=rows.filter(row=>String(row.payday_date)===String(next));
 return {payday_date:next,employee_count:due.length,amount_kobo:due.reduce((sum,row)=>sum+Number(row.salary_kobo||0),0)};
}

async function loadBusinessDashboard(businessId) {
 if(!businessId)return;
 const requestId=++dashboardRequestId;showLoadingValues();showMessage("Loading your business information...");
 try{
  const selectedBusiness=businesses.find(b=>b.business_id===businessId);if(!selectedBusiness)throw new Error("This business is not available to your account.");
  const employeeRpc=selectedBusiness.member_role==="owner"?"list_employees_owner":"list_employees_safe";
  const [employeeResult,entitlementResult,notificationResult]=await Promise.all([supabase.rpc(employeeRpc,{p_business_id:businessId}),supabase.rpc("get_business_entitlements",{p_business_id:businessId}),supabase.rpc("get_my_unread_notification_count",{p_business_id:businessId})]);
  if(requestId!==dashboardRequestId)return;
  if(entitlementResult.error||!entitlementResult.data?.plan_code)throw new Error("We couldn't confirm this business subscription. Refresh and try again.");
  if(employeeResult.error||!Array.isArray(employeeResult.data))throw new Error("We couldn't load employees for this business.");
  const employees=employeeResult.data.filter(e=>e.business_id===businessId&&typeof e.full_name==="string"&&e.full_name.trim()&&(e.status==="active"||e.status==="inactive"));
  const ent=entitlementResult.data,plan=String(ent.plan_code).toLowerCase(),features=ent.features||{};
  if(!["free","starter","professional","business"].includes(plan))throw new Error("This subscription plan is not supported on the dashboard.");
  const owner=selectedBusiness.member_role==="owner",verified=selectedBusiness.verification_status==="verified",cfg=features["payroll.bulk_workspace"]?.config||{},tier=String(cfg.business_overview||"none");
  const canOverview=plan!=="free"&&!!features["payroll.bulk_workspace"]?.enabled&&["basic","full","advanced"].includes(tier)&&owner;
  const requests=[
   plan==="free"?Promise.resolve({data:null,error:null}):supabase.rpc("get_employee_summary",{p_business_id:businessId}),
   canOverview?supabase.rpc("get_business_financial_overview",{p_business_id:businessId,p_days:30}):Promise.resolve({data:null,error:null}),
   features["team.user_seats"]?.enabled&&owner?supabase.rpc("get_business_team_seat_usage",{p_business_id:businessId}):Promise.resolve({data:null,error:null}),
   (features["business.branches"]?.enabled||features["business.departments"]?.enabled)?supabase.rpc("get_business_structure",{p_business_id:businessId}):Promise.resolve({data:null,error:null}),
   verified?supabase.rpc("get_payroll_history",{p_business_id:businessId,p_limit:20,p_offset:0}):Promise.resolve({data:[],error:null}),
   (plan==="free"&&owner&&verified)?getFreeNextPayrollEstimate(businessId).then(data=>({data,error:null})).catch(error=>({data:{status:"error"},error})):Promise.resolve({data:null,error:null}),
   (["professional","business"].includes(plan)&&features["payroll.approval_workflows"]?.enabled&&owner&&verified)?supabase.rpc("get_payroll_approval_inbox",{p_business_id:businessId,p_limit:100}):Promise.resolve({data:[],error:null})
  ];
  const [summaryR,overviewR,seatsR,structureR,payrollR,nextR,approvalR]=await Promise.all(requests);if(requestId!==dashboardRequestId)return;
  const extras={overviewData:overviewR.error?null:overviewR.data,seatUsage:seatsR.error?null:seatsR.data,structure:structureR.error?null:structureR.data,payrollRows:Array.isArray(payrollR.data)?payrollR.data:[],approvalInbox:Array.isArray(approvalR.data)?approvalR.data:[],nextPayroll:nextR.data||null};
  renderTierDashboard(plan,selectedBusiness,employees,summaryR.error?null:summaryR.data,ent,extras);
  await loadDashboardBranding(businessId,selectedBusiness);
  const canTools=!!features["team.user_seats"]?.enabled||!!features["employees.bulk_import_export"]?.enabled||!!features["reports.executive_intelligence"]?.enabled||!!features["security.audit_trails"]?.enabled||canOverview;
  const toolsLink=document.getElementById("drawerBusinessTools");if(toolsLink)toolsLink.hidden=!canTools;
  if(elements.notificationCountBadge){const n=Number(notificationResult.data||0);elements.notificationCountBadge.hidden=!!notificationResult.error||!Number.isFinite(n)||n<1;elements.notificationCountBadge.textContent=n>99?"99+":String(n)}
  clearMessage();
 }catch(error){if(requestId!==dashboardRequestId)return;console.error("YEMZY PAY dashboard error:",error);showMessage(error.message||"Something went wrong while loading your dashboard.",true)}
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
