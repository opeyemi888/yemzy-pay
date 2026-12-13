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
      businessButton: document.querySelector(".business-switcher"),
      businessName: document.querySelector(".business-name"),
      verificationNotice: document.querySelector(".verification-notice"),
      employeeSection: document
        .querySelector("#employee-heading")
        ?.closest("section"),
      employeeList: document.querySelector(".employee-list"),
      statValues: document.querySelectorAll(".stat-card .stat-value"),
      notificationCount: document.querySelector(".notification-count")
    };
  }

  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  let businesses = [];
  let selectedBusinessId = null;
  let dashboardRequestId = 0;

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
    if (elements.notificationCount) {
      elements.notificationCount.hidden = true;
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
    const selected = businesses.find(
      (b) => b.business_id === selectedBusinessId
    );
    // Support different field names returned by get_my_businesses()
    const isVerified =
      selected?.is_verified === true ||
      selected?.verified === true ||
      selected?.isVerified === true ||
      selected?.verification_status === "verified" ||
      selected?.status === "verified";
    // If no verification field exists, keep notice visible (safe default = unverified)
    const hasField =
      selected &&
      ("is_verified" in selected ||
        "verified" in selected ||
        "isVerified" in selected ||
        "verification_status" in selected ||
        "status" in selected);
    if (hasField && isVerified) {
      elements.verificationNotice.hidden = true;
    } else {
      elements.verificationNotice.hidden = false;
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
    salary.textContent =
      `${formatNairaFromKobo(employee.salary_kobo)} / month`;

    const arrow = document.createElement("span");
    arrow.className = "employee-arrow";
    arrow.textContent = "›";
    arrow.setAttribute("aria-hidden", "true");

    card.append(avatar, details, salary, arrow);
    return card;
  }

  function updateStatistics(employees) {
    const totalEmployees = employees.length;
    const activeEmployees = employees.filter(
      (employee) => employee.status === "active"
    );
    const inactiveEmployees = employees.filter(
      (employee) => employee.status === "inactive"
    );
    // Only active, non-archived employees count toward monthly payroll.
    const monthlySalaryKobo = activeEmployees.reduce(
      (total, employee) => {
        try {
          return total + BigInt(String(employee.salary_kobo).trim());
        } catch {
          return total;
        }
      },
      0n
    );
    const values = [
      totalEmployees.toLocaleString("en-NG"),
      formatNairaFromKobo(monthlySalaryKobo),
      activeEmployees.length.toLocaleString("en-NG"),
      inactiveEmployees.length.toLocaleString("en-NG")
    ];
    if (elements.statValues) {
      elements.statValues.forEach((element, index) => {
        if (values[index] !== undefined) {
          element.textContent = values[index];
        }
      });
    }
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

  function createBusinessSelector() {
    if (!elements.businessButton || !elements.businessName) {
      return;
    }
    const existingSelector = document.getElementById(
      "dashboard-business-select"
    );
    if (existingSelector) {
      existingSelector.remove();
    }
    elements.businessButton.setAttribute("aria-expanded", "false");
    if (businesses.length === 0) {
      elements.businessName.textContent = "No business found";
      elements.businessButton.disabled = true;
      updateVerificationNotice();
      return;
    }
    elements.businessButton.disabled = false;
    const selectedBusiness = businesses.find(
      (business) =>
        business.business_id === selectedBusinessId
    );
    elements.businessName.textContent =
      selectedBusiness?.business_name || "Select business";
    updateVerificationNotice();
    if (businesses.length < 2) {
      elements.businessButton.disabled = true;
      return;
    }
    const selector = document.createElement("select");
    selector.id = "dashboard-business-select";
    selector.setAttribute("aria-label", "Choose a business");
    Object.assign(selector.style, {
      display: "none",
      width: "100%",
      minHeight: "45px",
      marginTop: "-7px",
      marginBottom: "15px",
      padding: "10px",
      border: "1px solid #E2E8F0",
      borderRadius: "10px",
      background: "#FFFFFF",
      color: "#142B4A",
      fontSize: "14px"
    });
    businesses.forEach((business) => {
      const option = document.createElement("option");
      option.value = business.business_id;
      option.textContent = business.business_name;
      selector.appendChild(option);
    });
    selector.value = selectedBusinessId;
    elements.businessButton.insertAdjacentElement(
      "afterend",
      selector
    );

    // FIX 2: Duplicate listener guard — add click listener only once
    if (!elements.businessButton.dataset.listenerAdded) {
      elements.businessButton.dataset.listenerAdded = "true";
      elements.businessButton.addEventListener("click", () => {
        const currentSelector = document.getElementById(
          "dashboard-business-select"
        );
        if (!currentSelector) return;
        const isVisible = currentSelector.style.display !== "none";
        currentSelector.style.display = isVisible ? "none" : "block";
        elements.businessButton.setAttribute(
          "aria-expanded",
          String(!isVisible)
        );
        if (!isVisible) {
          currentSelector.focus();
        }
      });
    }

    selector.addEventListener("change", async () => {
      selectedBusinessId = selector.value;
      localStorage.setItem(SELECTED_BUSINESS_KEY, selectedBusinessId);
      selector.style.display = "none";
      elements.businessButton.setAttribute(
        "aria-expanded",
        "false"
      );
      const business = businesses.find(
        (item) => item.business_id === selectedBusinessId
      );
      elements.businessName.textContent =
        business?.business_name || "Select business";
      updateVerificationNotice();
      await loadBusinessDashboard(selectedBusinessId);
    });
  }

  async function loadBusinesses() {
    const { data, error } = await supabase.rpc("get_my_businesses");
    if (error) {
      throw new Error(
        "We couldn't load your businesses. Please try again."
      );
    }
    if (!Array.isArray(data)) {
      throw new Error(
        "The business information returned was invalid."
      );
    }
    businesses = data.filter(
      (business) =>
        typeof business.business_id === "string" &&
        typeof business.business_name === "string"
    );
    if (businesses.length === 0) {
      selectedBusinessId = null;
      localStorage.removeItem(SELECTED_BUSINESS_KEY);
      window.location.replace("setup.html");
      return;
    }

    // localStorage is an untrusted persistence hint, never proof of access.
    const storedBusinessId = localStorage.getItem(SELECTED_BUSINESS_KEY);
    const storedBusinessIsAuthorised = businesses.some(
      (business) => business.business_id === storedBusinessId
    );
    selectedBusinessId = storedBusinessIsAuthorised
      ? storedBusinessId
      : businesses[0].business_id;
    localStorage.setItem(SELECTED_BUSINESS_KEY, selectedBusinessId);
    createBusinessSelector();
    await loadBusinessDashboard(selectedBusinessId);
  }

  async function loadBusinessDashboard(businessId) {
    if (!businessId) {
      return;
    }
    const requestId = ++dashboardRequestId;
    showLoadingValues();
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
      const { data, error } = await supabase
        .from("employees")
        .select(
          "id, business_id, full_name, job_title, department, employment_type, salary_kobo, pay_frequency, status, archived_at, created_at"
        )
        .eq("business_id", businessId)
        .is("archived_at", null)
        .order("created_at", { ascending: false });
      if (requestId !== dashboardRequestId) {
        return;
      }
      if (error) {
        throw new Error(
          "We couldn't load employees for this business. Please try again."
        );
      }
      if (!Array.isArray(data)) {
        throw new Error(
          "The employee information returned was invalid."
        );
      }
      const employees = data.filter((employee) => {
        return (
          employee.business_id === businessId &&
          typeof employee.full_name === "string" &&
          employee.full_name.trim().length > 0 &&
          (
            employee.status === "active" ||
            employee.status === "inactive"
          ) &&
          employee.pay_frequency === "monthly" &&
          employee.archived_at === null &&
          /^\d+$/.test(String(employee.salary_kobo))
        );
      });
      updateStatistics(employees);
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
      showMessage(
        error.message ||
        "Something went wrong while loading your dashboard.",
        true
      );
    }
  }

  async function init() {
    // FIX 1 continued: capture elements here, after DOM is ready
    initElements();
    showLoadingValues();

    if (elements.logoutButton) {
      elements.logoutButton.addEventListener("click", async () => {
        elements.logoutButton.disabled = true;
        elements.logoutButton.textContent = "Logging out...";
        try {
          await auth.logout();
        } catch (logoutError) {
          console.error("YEMZY PAY: Logout failed.", logoutError);
          elements.logoutButton.disabled = false;
          elements.logoutButton.textContent = "Log out";
          showMessage(
            "We couldn't log you out. Please check your connection and try again.",
            true
          );
        }
      });
    }

    try {
      const session = await auth.requireAuth();
      if (!session) {
        return;
      }
      const {
        data: { user },
        error
      } = await supabase.auth.getUser();
      // FIX 5: Do not return silently on getUser failure
      if (error || !user) {
        showMessage(
          "We couldn't verify your session. Please log in again.",
          true
        );
        return;
      }
      await loadProfile(user);
      await loadBusinesses();
    } catch (error) {
      console.error(
        "YEMZY PAY dashboard initialisation error:",
        error
      );
      showMessage(
        error.message ||
        "We couldn't load your dashboard. Please try again.",
        true
      );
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
