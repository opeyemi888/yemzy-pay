/*
 * YEMZY PAY — BUSINESS OVERVIEW
 * Reads only the signed-in user's authorised business and workforce records.
 * No salary amounts, bank details, payment history or financial figures are read.
 */
(() => {
  "use strict";

  const auth = window.YemzyAuth;
  if (!auth || typeof auth.getSupabaseClient !== "function") {
    console.error("YEMZY PAY: Authentication module is unavailable.");
    return;
  }

  const supabase = auth.getSupabaseClient();
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  const elements = {
    status: document.getElementById("pageStatus"),
    analytics: document.getElementById("analytics"),
    businessName: document.getElementById("businessName"),
    updatedAt: document.getElementById("updatedAt"),
    retry: null
  };

  function showState(title, message, options = {}) {
    elements.analytics.hidden = true;
    elements.status.hidden = false;
    elements.status.replaceChildren();

    const icon = document.createElement("div");
    icon.className = "state-icon";
    icon.setAttribute("aria-hidden", "true");
    icon.textContent = options.error ? "!" : "↗";

    const heading = document.createElement("h2");
    heading.textContent = title;

    const paragraph = document.createElement("p");
    paragraph.textContent = message;

    elements.status.append(icon, heading, paragraph);

    if (options.retry) {
      const button = document.createElement("button");
      button.type = "button";
      button.className = "retry";
      button.textContent = "Try again";
      button.addEventListener("click", loadOverview);
      elements.status.append(button);
    }

    if (options.addBusiness) {
      const link = document.createElement("a");
      link.className = "setup-link";
      link.href = "setup.html?mode=add";
      link.textContent = "Add a business";
      elements.status.append(link);
    }
  }

  function setText(id, value) {
    const element = document.getElementById(id);
    if (element) element.textContent = String(value);
  }

  function addBarRow(container, label, count, max, type, className) {
    const row = document.createElement("div");
    row.className = className;

    const name = document.createElement("span");
    name.className = className === "status-row" ? "status-name" : "frequency-name";
    name.textContent = label;

    const track = document.createElement("div");
    track.className = className === "status-row" ? "bar-track" : "frequency-track";
    track.setAttribute("aria-hidden", "true");

    const fill = document.createElement("div");
    fill.className = (className === "status-row" ? "bar-fill " : "frequency-fill ") + type;
    fill.style.width = (max > 0 ? Math.max(0, Math.min(100, (count / max) * 100)) : 0) + "%";
    track.append(fill);

    const value = document.createElement("span");
    value.className = className === "status-row" ? "status-count" : "frequency-count";
    value.textContent = String(count);

    row.append(name, track, value);
    container.append(row);
  }

  function renderAnalytics(employees, businessName) {
    const current = employees.filter((employee) => employee.archived_at === null);
    const archived = employees.filter((employee) => employee.archived_at !== null);
    const active = current.filter((employee) => employee.status === "active");
    const inactive = current.filter((employee) => employee.status === "inactive");

    if (active.length + inactive.length !== current.length) {
      throw new Error("Some employee records have an unsupported status. Please review the records before using this overview.");
    }

    setText("totalCount", current.length);
    setText("activeCount", active.length);
    setText("inactiveCount", inactive.length);
    setText("archivedCount", archived.length);
    elements.businessName.textContent = businessName;
    elements.updatedAt.textContent = "Updated just now";

    const workforceChart = document.getElementById("workforceChart");
    workforceChart.replaceChildren();
    const workforceMax = Math.max(current.length, archived.length, 1);
    addBarRow(workforceChart, "Active", active.length, workforceMax, "", "status-row");
    addBarRow(workforceChart, "Inactive", inactive.length, workforceMax, "inactive", "status-row");
    addBarRow(workforceChart, "Archived", archived.length, workforceMax, "archived", "status-row");
    setText("workforceText", "Workforce breakdown: " + active.length + " active, " + inactive.length + " inactive, " + archived.length + " archived.");

    const frequencyChart = document.getElementById("frequencyChart");
    frequencyChart.replaceChildren();
    const frequencies = [
      ["Daily", "daily"], ["Weekly", "weekly"], ["Monthly", "monthly"],
      ["Quarterly", "quarterly"], ["Custom", "custom"]
    ];
    const frequencyCounts = frequencies.map(([label, key]) => ({
      label,
      count: current.filter((employee) => employee.pay_frequency === key).length
    }));
    const maxFrequency = Math.max(...frequencyCounts.map((item) => item.count), 1);
    frequencyCounts.forEach((item) => addBarRow(frequencyChart, item.label, item.count, maxFrequency, "", "frequency-row"));
    setText("frequencyText", "Pay frequency mix: " + frequencyCounts.map((item) => item.label + " " + item.count).join(", ") + ".");

    elements.status.hidden = true;
    elements.analytics.hidden = false;
  }

  async function loadOverview() {
    showState("Preparing your overview", "Securely loading your business information.");
    elements.updatedAt.textContent = "Updating overview…";

    try {
      const session = await auth.requireAuth();
      if (!session) return;

      const { data: businesses, error: businessError } = await supabase.rpc("get_my_businesses");
      if (businessError || !Array.isArray(businesses)) {
        throw new Error("We couldn't verify your business access. Please try again.");
      }

      const authorisedBusinesses = businesses.filter((business) =>
        typeof business.business_id === "string" &&
        typeof business.business_name === "string"
      );

      if (!authorisedBusinesses.length) {
        localStorage.removeItem(SELECTED_BUSINESS_KEY);
        elements.businessName.textContent = "No business selected";
        showState("No business found", "Add a business to start viewing its workforce overview.", { addBusiness: true });
        return;
      }

      const storedId = localStorage.getItem(SELECTED_BUSINESS_KEY);
      const storedBusiness = authorisedBusinesses.find((business) => business.business_id === storedId);
      const selectedBusiness = storedBusiness || authorisedBusinesses[0];
      localStorage.setItem(SELECTED_BUSINESS_KEY, selectedBusiness.business_id);

      const { data: employees, error: employeeError } = await supabase
        .from("employees")
        .select("business_id, status, archived_at, pay_frequency")
        .eq("business_id", selectedBusiness.business_id);

      if (employeeError || !Array.isArray(employees)) {
        throw new Error("We couldn't load this business's workforce information. Please try again.");
      }

      const scopedEmployees = employees.filter((employee) =>
        employee.business_id === selectedBusiness.business_id &&
        (employee.archived_at === null || typeof employee.archived_at === "string") &&
        ["active", "inactive"].includes(employee.status) &&
        ["daily", "weekly", "monthly", "quarterly", "custom"].includes(employee.pay_frequency)
      );

      if (scopedEmployees.length !== employees.length) {
        throw new Error("Some employee records need attention. No partial analytics have been displayed.");
      }

      renderAnalytics(scopedEmployees, selectedBusiness.business_name);
    } catch (error) {
      console.error("YEMZY PAY Business Overview error:", error);
      showState("Unable to load overview", error.message || "Something went wrong. Please try again.", { error: true, retry: true });
      elements.updatedAt.textContent = "Not updated";
    }
  }

  loadOverview();
})();
