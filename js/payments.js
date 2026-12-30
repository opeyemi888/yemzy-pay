(() => {
  "use strict";
  const KEY = "yemzy_pay_selected_business_id";
  const $ = id => document.getElementById(id);
  const tabs = Array.from(document.querySelectorAll("[data-payment-tab]"));
  const panels = Array.from(document.querySelectorAll("[data-payment-panel]"));
  const dialog = $("paymentInfoDialog");
  const messages = {
    bank: {
      title: "Business bank connection",
      title: "Bank connection preview",
      body: "This bank is shown for interface planning only. YEMZY PAY cannot connect to it yet. No credentials, account details or bank authorisation are collected here, and no money can move."
    },
    provider: {
      title: "Payment provider connection",
      body: "Provider onboarding is not active yet. YEMZY PAY will only enable a provider after confirming its approved funding, transfer, webhook and reconciliation capabilities. No funds can be moved from this prototype."
    }
  };
  let supabase = null;
  let business = null;
  let isOwner = false;
  let permissionKeys = new Set();
  let activePayroll = null;

  const money = k => new Intl.NumberFormat("en-NG", {style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k || 0) / 100);
  const dateLabel = value => value ? new Date(value + "T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}) : "—";

  function showTab(name) {
    tabs.forEach(tab => {
      const active = tab.dataset.paymentTab === name;
      tab.classList.toggle("active", active);
      if (active) tab.setAttribute("aria-current", "page");
      else tab.removeAttribute("aria-current");
    });
    panels.forEach(panel => { panel.hidden = panel.dataset.paymentPanel !== name; });
  }

  async function rpc(name,args) {
    const {data,error} = await supabase.rpc(name,args);
    if (error) throw error;
    return data;
  }

  function showInfo(title,body) {
    if (!dialog) return;
    $("paymentInfoTitle").textContent = title;
    $("paymentInfoMessage").textContent = body;
    if (typeof dialog.showModal === "function") dialog.showModal();
  }

  function showEmpty(message,detail) {
    const host=$("approvedPayrollsList");
    if(!host)return;
    const wrap=document.createElement("div");wrap.className="payments-empty";
    const title=document.createElement("strong");title.textContent=message;
    const copy=document.createElement("p");copy.textContent=detail;
    wrap.append(title,copy);host.replaceChildren(wrap);
  }

  function renderApprovedPayrolls(rows) {
    const host=$("approvedPayrollsList");
    if(!host)return;
    const approved=(Array.isArray(rows)?rows:[]).filter(row=>row.status==="approved"&&!row.is_sandbox);
    if(!approved.length){
      showEmpty("No approved payrolls awaiting payment","When a payroll is approved, it will remain here until a payment is separately authorised. Approval alone never marks it as paid.");
      return;
    }
    host.replaceChildren();
    approved.forEach(row=>{
      const card=document.createElement("article");card.className="payments-approved-row";
      const copy=document.createElement("div");copy.className="payments-approved-copy";
      const title=document.createElement("strong");title.textContent=(row.pay_frequency==="custom"?"Custom":String(row.pay_frequency||"").replace(/^./,c=>c.toUpperCase()))+" payroll";
      const period=document.createElement("small");period.textContent=dateLabel(row.period_start)+" – "+dateLabel(row.period_end);
      const status=document.createElement("span");status.textContent="Approved · Awaiting payment";
      copy.append(title,period,status);
      const amount=document.createElement("strong");amount.className="payments-approved-amount";amount.textContent=row.total_obligation_kobo==null?"Amount unavailable":money(row.total_obligation_kobo);
      const action=document.createElement("button");action.type="button";action.className="payments-action";action.textContent="Choose payment method";
      action.addEventListener("click",()=>openSetup(row.id));
      card.append(copy,amount,action);host.append(card);
    });
  }

  async function loadApprovedPayrolls() {
    const host=$("approvedPayrollsList");
    if(host)showEmpty("Loading approved payrolls…","Checking the selected business workspace.");
    try {
      const rows=await rpc("get_payroll_history",{p_business_id:business.business_id,p_limit:100,p_offset:0});
      renderApprovedPayrolls(rows);
    } catch(error) {
      showEmpty("Approved payrolls could not be loaded",error.message||"Check business verification and your payroll viewing permissions.");
    }
  }

  function clearSelection() {
    activePayroll=null;
    $("paymentSetupPanel").hidden=true;
    document.querySelectorAll('input[name="paymentMethod"]').forEach(input=>{input.checked=false;});
    $("paymentSetupContinue").disabled=true;
    $("paymentSetupFeedback").textContent="The payroll remains approved and unpaid. You can return to it from this Payments page.";
    const url=new URL(window.location.href);
    url.searchParams.delete("run");
    window.history.replaceState({}, "", url.pathname+url.search+url.hash);
    loadApprovedPayrolls();
  }

  async function openSetup(runId) {
    if(!runId)return;
    const panel=$("paymentSetupPanel");
    const feedback=$("paymentSetupFeedback");
    panel.hidden=false;
    $("paymentSetupSummary").textContent="Loading approved payroll details…";
    $("paymentSetupContinue").disabled=true;
    document.querySelectorAll('input[name="paymentMethod"]').forEach(input=>{input.checked=false;});
    feedback.textContent="";
    panel.scrollIntoView({behavior:"smooth",block:"start"});
    try {
      const detail=await rpc("get_payroll_run_overview",{p_business_id:business.business_id,p_payroll_run_id:runId});
      const run=detail?.run;
      if(!run||run.status!=="approved")throw new Error("This payroll is no longer awaiting payment. Refresh the Payments page to see its current status.");
      activePayroll={id:runId,run,itemsTotal:Number(detail.items_total||0)};
      const summary=$("paymentSetupSummary");summary.replaceChildren();
      [
        ["Payroll period",dateLabel(run.period_start)+" – "+dateLabel(run.period_end)],
        ["Approved total",money(run.total_obligation_kobo)],
        ["Employees",String(activePayroll.itemsTotal)],
        ["Status","Approved · Awaiting payment"]
      ].forEach(([label,value])=>{
        const item=document.createElement("span");const small=document.createElement("small");small.textContent=label;
        const strong=document.createElement("strong");strong.textContent=value;item.append(small,strong);summary.append(item);
      });
      const mayInitiate=isOwner||permissionKeys.has("payroll.release")||permissionKeys.has("payments.initiate");
      if(!mayInitiate){
        document.querySelector(".payments-method-options").hidden=true;
        feedback.textContent="You can view this approved payroll, but you do not have permission to initiate its payment. The owner has payment control.";
      }else{
        document.querySelector(".payments-method-options").hidden=false;
        feedback.textContent=run.is_sandbox?"Development sandbox payroll: payment selection is for interface review only. No transfer can be initiated.":"Select a method to review the connection requirements. No payment can be sent until a supported integration is connected.";
      }
      showTab("overview");
    } catch(error) {
      activePayroll=null;
      $("paymentSetupSummary").textContent="";
      feedback.textContent=error.message||"Could not load this approved payroll.";
      document.querySelector(".payments-method-options").hidden=true;
    }
  }

  async function init() {
    const auth=window.YemzyAuth;
    if(!auth){window.location.replace("login.html");return;}
    const session=await auth.requireAuth();
    if(!session)return;
    supabase=auth.getSupabaseClient();
    const {data:businesses,error}=await supabase.rpc("get_my_businesses");
    if(error||!Array.isArray(businesses)||!businesses.length)throw new Error("Business access could not be confirmed.");
    const scoped=session.user?.id?KEY+":"+session.user.id:null;
    const saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
    business=businesses.find(item=>item.business_id===saved)||businesses[0];
    if(scoped)localStorage.setItem(scoped,business.business_id);
    isOwner=business.member_role==="owner";
    if(!isOwner){
      const rows=await rpc("get_my_business_permissions",{p_business_id:business.business_id});
      permissionKeys=new Set((rows||[]).map(item=>item.permission_key));
    }
    await loadApprovedPayrolls();
    const runId=new URLSearchParams(window.location.search).get("run");
    if(runId)await openSetup(runId);
  }

  tabs.forEach(tab=>tab.addEventListener("click",()=>showTab(tab.dataset.paymentTab)));
  document.querySelectorAll("[data-select-bank]").forEach(button=>{
    button.addEventListener("click",()=>{
      const bank=button.dataset.selectBank;
      showInfo(bank+" connection preview",""+bank+" is included in the planned bank directory. A secure connection is not available yet, so this is an information-only preview. Never enter your internet banking password into YEMZY PAY.");
    });
  });
  document.querySelectorAll("[data-open-payment-info]").forEach(button=>{
    button.addEventListener("click",()=>{
      const item=messages[button.dataset.openPaymentInfo];
      if(item)showInfo(item.title,item.body);
    });
  });
  ["paymentInfoClose","paymentInfoDone"].forEach(id=>{
    const button=$(id);
    if(button)button.addEventListener("click",()=>dialog&&dialog.close());
  });
  document.querySelectorAll('input[name="paymentMethod"]').forEach(input=>{
    input.addEventListener("change",()=>{$("paymentSetupContinue").disabled=!input.checked;});
  });
  $("paymentSetupContinue")?.addEventListener("click",()=>{
    const selected=document.querySelector('input[name="paymentMethod"]:checked');
    if(!selected||!activePayroll)return;
    const type=selected.value==="business_bank"?"bank":"provider";
    const item=messages[type];
    showInfo(item.title,"This approved payroll is ready for payment setup, but this connection is not live yet. No bank access or transfer will occur. Your payroll remains approved and unpaid.");
  });
  $("paymentSetupCancel")?.addEventListener("click",clearSelection);
  $("paymentStatusFilter")?.addEventListener("change",()=>{});
  $("paymentSearch")?.addEventListener("input",()=>{});

  if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(error=>showEmpty("Payments could not be loaded",error.message||"Please refresh and try again.")),{once:true});
  else init().catch(error=>showEmpty("Payments could not be loaded",error.message||"Please refresh and try again."));
})();
