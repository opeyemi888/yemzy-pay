/* YEMZY PAY — founder-only, frontend-only analytics visual preview.
   No database writes. Sample RPC responses are returned only for the founder UID
   and the founder's designated Development business. */
(function () {
  "use strict";
  const FOUNDER_ID = "f8c089b9-dfdc-4c85-a4fb-13cbfca621c1";
  const DEMO_BUSINESS_ID = "ba6cd078-9d1d-4664-b01c-2616a28fc1f4";
  const PREF_KEY = "yemzy_founder_analytics_preview:";
  const money = n => Math.round(n * 100);
  const monthDate = (offset) => {
    const d = new Date(); d.setDate(1); d.setMonth(d.getMonth() + offset);
    return d.toISOString().slice(0, 10);
  };
  const departments = [
    ["Operations", 9], ["Sales & Marketing", 8], ["Customer Support", 7],
    ["Finance", 5], ["Technology", 5], ["Human Resources", 4]
  ];
  const employees = [];
  let index = 1;
  departments.forEach(([department, count]) => {
    for (let i = 0; i < count; i++, index++) {
      employees.push({
        id: "preview-employee-" + index,
        business_id: DEMO_BUSINESS_ID,
        full_name: ["Amina Yusuf", "Daniel Okafor", "Tobi Adeyemi", "Zainab Bello", "Chidi Eze", "Mariam Ibrahim", "Femi Adebayo", "Grace James"][index % 8] + " " + (index > 8 ? index : ""),
        job_title: ["Team Lead", "Officer", "Specialist", "Associate"][index % 4],
        department,
        branch: ["Lagos HQ", "Ikeja", "Abuja"][index % 3],
        status: index % 13 === 0 ? "inactive" : "active",
        archived_at: null,
        created_at: new Date(Date.now() - (index * 5 + 12) * 86400000).toISOString(),
        salary_kobo: money([145000, 180000, 220000, 165000, 250000, 195000][index % 6]),
        pay_frequency: index % 9 === 0 ? "weekly" : "monthly"
      });
    }
  });
  const active = employees.filter(x => x.status === "active").length;
  const payrollTrend = Array.from({ length: 12 }, (_, i) => ({
    month: monthDate(i - 11), obligation_kobo: money(5900000 + i * 92000 + (i % 3) * 115000),
    paid_kobo: money(5600000 + i * 87000), outstanding_kobo: money(300000 + (i % 3) * 28000)
  }));
  const financeTrend = Array.from({ length: 12 }, (_, i) => {
    const income = money(11200000 + i * 430000 + (i % 3) * 610000);
    const expense = money(6900000 + i * 210000 + (i % 4) * 175000);
    return { month: monthDate(i - 11), income_kobo: income, expense_kobo: expense, net_kobo: income - expense };
  });
  const dailyTrend = Array.from({ length: 30 }, (_, i) => {
    const date = new Date(); date.setDate(date.getDate() - (29 - i));
    const net = money(90000 + (i % 6) * 24000 - (i % 5) * 11000);
    return { date: date.toISOString().slice(0, 10), net_kobo: net };
  });
  const totalIncome = financeTrend.reduce((s, x) => s + x.income_kobo, 0);
  const totalExpenses = financeTrend.reduce((s, x) => s + x.expense_kobo, 0);
  const payrollSummary = {
    total_obligation_kobo: payrollTrend.reduce((s, x) => s + x.obligation_kobo, 0),
    total_paid_kobo: payrollTrend.reduce((s, x) => s + x.paid_kobo, 0),
    total_outstanding_kobo: payrollTrend.reduce((s, x) => s + x.outstanding_kobo, 0),
    employees_included: active
  };
  const workforceReport = {
    total_employees: employees.length, active_employees: active,
    inactive_employees: employees.length - active, archived_employees: 2,
    registrations_in_range: 27, monthly_base_salary_kobo: employees.reduce((s, x) => s + x.salary_kobo, 0),
    salary_visible: true,
    monthly_registrations: Array.from({ length: 12 }, (_, i) => ({ month: new Date(monthDate(i - 11) + "T00:00:00").toLocaleDateString("en-NG", { month: "short", year: "2-digit" }), employees: [2,3,1,4,2,3,2,4,1,3,1,2][i] })),
    department_distribution: departments.map(([department, employees]) => ({ department, employees })),
    branch_distribution: [{ branch: "Lagos HQ", employees: 18 }, { branch: "Ikeja", employees: 11 }, { branch: "Abuja", employees: 7 }],
    pay_frequency_distribution: [{ frequency: "monthly", employees: 34 }, { frequency: "weekly", employees: 4 }]
  };
  const transactions = Array.from({ length: 24 }, (_, i) => ({
    id: "preview-transaction-" + (i + 1),
    transaction_date: monthDate(-Math.floor(i / 2)),
    transaction_type: i % 3 === 0 ? "expense" : "income",
    category: i % 3 === 0 ? ["Operations", "Utilities", "Marketing"][i % 3] : ["Sales", "Services", "Customer payments"][i % 3],
    description: "Illustrative business activity",
    payment_method: ["bank_transfer", "cash", "card"][i % 3],
    status: "completed",
    amount_kobo: money(85000 + (i % 7) * 42000)
  }));
  function demoResponse(name) {
    if (name === "get_enterprise_workforce_analytics") return workforceReport;
    if (name === "get_payroll_workspace") return {
      summary: payrollSummary, trend: payrollTrend,
      runs: payrollTrend.map((x, i) => ({
        id: "preview-payroll-" + i, is_sandbox: true, status: "paid",
        pay_frequency: "monthly", period_start: x.month,
        period_end: monthDate(i - 10), total_obligation_kobo: x.obligation_kobo
      }))
    };
    if (name === "get_business_financial_report") return {
      days: 365, summary: { total_income_kobo: totalIncome, total_expenses_kobo: totalExpenses, net_kobo: totalIncome - totalExpenses, transaction_count: transactions.length },
      monthly_trend: financeTrend, transactions
    };
    if (name === "get_business_financial_overview") return {
      days: 30, summary: { total_income_kobo: money(4850000), total_expenses_kobo: money(2960000), net_kobo: money(1890000), transaction_count: 24 },
      trend: dailyTrend,
      channels: [{ payment_method: "bank_transfer", amount_kobo: money(3100000) }, { payment_method: "cash", amount_kobo: money(980000) }, { payment_method: "card", amount_kobo: money(770000) }]
    };
    if (name === "list_employees_owner_with_schedule" || name === "list_employees_safe") return employees;
    return null;
  }
  function addPreviewNotice(enabled, onToggle) {
    let notice = document.getElementById("ypFounderPreviewNotice");
    if (!notice) {
      notice = document.createElement("aside");
      notice.id = "ypFounderPreviewNotice";
      notice.setAttribute("role", "status");
      notice.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;margin:12px 0 16px;padding:12px 15px;border:1px solid #D7B66F;border-radius:12px;background:linear-gradient(110deg,#FFFDF7,#F8F4E9);color:#263445;font:600 12px/1.5 Inter,system-ui,sans-serif;";
      const copy = document.createElement("div");
      copy.innerHTML = '<strong style="display:block;color:#142B4A;font-size:12px">Developer preview · Sample analytics</strong><span>Illustrative figures only. Not real payroll, payments, employees or business transactions.</span>';
      const button = document.createElement("button");
      button.type = "button"; button.id = "ypFounderPreviewToggle";
      button.style.cssText = "padding:8px 11px;border:1px solid #B9944E;border-radius:9px;background:#142B4A;color:#fff;font-weight:800;font-size:11px;cursor:pointer";
      notice.append(copy, button);
      const host = document.querySelector(".page-content,.control-content,.control-page,.main-area") || document.body;
      host.insertBefore(notice, host.firstChild);
    }
    const button = document.getElementById("ypFounderPreviewToggle");
    button.textContent = enabled ? "Turn off preview" : "Turn on preview";
    button.onclick = onToggle;
    notice.querySelector("span").textContent = enabled
      ? "Illustrative figures only. Not real payroll, payments, employees or business transactions."
      : "Preview is off. The page is showing your actual account data.";
  }
  function install() {
    const auth = window.YemzyAuth;
    if (!auth || typeof auth.getSupabaseClient !== "function" || auth.__ypFounderPreviewInstalled) return;
    const original = auth.getSupabaseClient.bind(auth);
    auth.getSupabaseClient = function () {
      const client = original();
      if (!client || client.__ypFounderPreviewPatched) return client;
      const rpc = client.rpc.bind(client);
      let userPromise = null;
      client.rpc = function (name, args) {
        const demo = demoResponse(name);
        if (!demo || args?.p_business_id !== DEMO_BUSINESS_ID) return rpc(name, args);
        if (!userPromise) userPromise = client.auth.getUser().then(({ data, error }) => (!error && data?.user?.id === FOUNDER_ID) ? FOUNDER_ID : null).catch(() => null);
        return userPromise.then(userId => {
          const enabled = userId === FOUNDER_ID && localStorage.getItem(PREF_KEY + FOUNDER_ID) !== "off";
          if (!enabled) return rpc(name, args);
          return { data: demo, error: null };
        });
      };
      Object.defineProperty(client, "__ypFounderPreviewPatched", { value: true });
      return client;
    };
    auth.__ypFounderPreviewInstalled = true;
    auth.getSupabaseClient().auth.getUser().then(({ data, error }) => {
      if (error || data?.user?.id !== FOUNDER_ID) return;
      const refreshNotice = () => addPreviewNotice(localStorage.getItem(PREF_KEY + FOUNDER_ID) !== "off", () => {
        localStorage.setItem(PREF_KEY + FOUNDER_ID, localStorage.getItem(PREF_KEY + FOUNDER_ID) === "off" ? "on" : "off");
        location.reload();
      });
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", refreshNotice, { once: true });
      else refreshNotice();
    }).catch(() => {});
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", install, { once: true });
  else install();
})();