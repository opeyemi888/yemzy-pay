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
  let revokeTargetUserId = null;
  let paymentPinAction = "revoke";
  let paymentTransactionRows = [];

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

  async function loadPaymentAccess() {
    const ownStatus=$("myPaymentPinStatus");
    const feedback=$("paymentPinFeedback");
    try {
      const form=$("paymentPinForm");
      if(isOwner){
        const ownerPin=await rpc("get_payroll_approval_pin_status",{p_business_id:business.business_id});
        if(ownStatus)ownStatus.textContent=ownerPin.configured?"Owner Security PIN configured":"Owner Security PIN needed";
        if(form)form.hidden=true;
        if(feedback)feedback.textContent="The business owner uses the existing Owner Security PIN. Manage it in Owner Security.";
      }else{
        const status=await rpc("get_my_business_payment_pin_status",{p_business_id:business.business_id});
        if(ownStatus)ownStatus.textContent=status.active?"PIN active":(status.owner_reenable_required?"PIN suspended":"PIN not set");
        if(form){
          const maySet=permissionKeys.has("payments.authorise")||permissionKeys.has("payroll.record_payment");
          form.hidden=!maySet||status.active||status.owner_reenable_required;
          if(!maySet&&feedback)feedback.textContent="Your account does not currently have payment authorisation permission. Ask the owner to grant it in Team & Permissions.";
          if(status.active&&feedback)feedback.textContent="Your payment PIN is active. Contact the owner if it needs to be reset.";
          if(status.owner_reenable_required&&feedback)feedback.textContent="Your payment PIN setup is suspended. The owner must restore your setup access before you can create a new PIN.";
          if(!status.active&&!status.owner_reenable_required&&maySet&&feedback)feedback.textContent="Create your own six-digit payment PIN to prepare for future authorised payment actions.";
        }
      }
      const canManagePaymentAccess=isOwner||permissionKeys.has("payments.manage_access");
      if(canManagePaymentAccess){
        $("ownerPaymentAccessCard").hidden=false;
        const rows=await rpc("get_business_payment_access",{p_business_id:business.business_id});
        const host=$("paymentAccessRoster");host.replaceChildren();
        if(!Array.isArray(rows)||!rows.length){host.textContent="No team members are currently assigned to this business.";return;}
        rows.forEach(person=>{
          const row=document.createElement("div");row.className="payments-access-row";
          const copy=document.createElement("div");copy.className="payments-access-copy";
          const name=document.createElement("strong");name.textContent=person.display_name;
          const role=document.createElement("small");role.textContent=person.role+" · "+(person.payment_authorisation_allowed?"Payment permission assigned":"No payment permission");
          copy.append(name,role);
          const state=document.createElement("span");state.className="payments-status-pill";state.textContent=person.pin_active?"PIN active":(person.pin_suspended?"PIN suspended":"PIN not set");
          row.append(copy,state);
          if(isOwner&&(person.pin_active||person.pin_suspended)){
            const action=document.createElement("button");action.type="button";action.className="payments-bank-view";
            paymentPinAction=person.pin_suspended?"restore":"revoke";
            action.textContent=person.pin_suspended?"Restore setup":"Revoke PIN";
            action.addEventListener("click",()=>{
              revokeTargetUserId=person.user_id;
              paymentPinAction=person.pin_suspended?"restore":"revoke";
              $("paymentRevokeTitle").textContent=paymentPinAction==="restore"?"Restore payment PIN setup":"Revoke payment PIN";
              $("paymentRevokeReason").value="";
              $("paymentRevokeFeedback").textContent="";
              $("paymentRevokeForm").querySelector('[type="submit"]').textContent=paymentPinAction==="restore"?"Confirm restoration":"Confirm revocation";
              $("paymentRevokeDialog").showModal();
            });
            row.append(action);
          }
          host.append(row);
        });
      }else{
        $("ownerPaymentAccessCard").hidden=true;
      }
    }catch(error){
      if(ownStatus)ownStatus.textContent="Unavailable";
      if(feedback)feedback.textContent=error.message||"Payment access could not be loaded.";
    }
  }

  function renderPaymentTransactions(){
    const host=$("paymentTransactionsList");if(!host)return;host.replaceChildren();
    const status=$("paymentStatusFilter")?.value||"all";
    const query=($("paymentSearch")?.value||"").trim().toLowerCase();
    const filtered=paymentTransactionRows.filter(row=>{
      const statusMatch=status==="all"||(status==="paid"&&row.status==="recorded")||(status===row.status);
      const textMatch=!query||[row.employee_name_snapshot,row.payment_reference,row.payment_method,row.id].some(value=>String(value||"").toLowerCase().includes(query));
      return statusMatch&&textMatch;
    });
    if(!filtered.length){
      const empty=document.createElement("div");empty.className="payments-empty compact";
      const title=document.createElement("strong");title.textContent=paymentTransactionRows.length?"No matching payment records":"No payment records yet";
      const copy=document.createElement("p");copy.textContent=paymentTransactionRows.length?"Change the status filter or search term.":"Recorded payments and failed attempts will appear here when available.";
      empty.append(title,copy);host.append(empty);return;
    }
    filtered.forEach(item=>{
      const row=document.createElement("article");row.className="payments-transaction-row";
      const copy=document.createElement("div");copy.className="payments-transaction-copy";
      const name=document.createElement("strong");name.textContent=item.employee_name_snapshot||"Employee";
      const meta=document.createElement("small");meta.textContent=(item.payment_method||"Payment method").replaceAll("_"," ")+" · "+dateLabel(item.event_date);
      const ref=document.createElement("small");ref.textContent=item.payment_reference?"Ref: "+item.payment_reference:"No payment reference";
      copy.append(name,meta,ref);
      const right=document.createElement("div");right.className="payments-transaction-value";
      const amount=document.createElement("strong");amount.textContent=money(item.amount_kobo);
      const state=document.createElement("span");state.className="payments-status-pill";state.textContent=item.status==="failed"?"Failed attempt":"Recorded manually";
      right.append(amount,state);row.append(copy,right);
      if(item.reason){const reason=document.createElement("p");reason.className="payments-transaction-reason";reason.textContent=item.reason;row.append(reason);}
      host.append(row);
    });
  }

  async function loadPaymentTransactions(){
    const host=$("paymentTransactionsList");if(host)host.textContent="Loading payment records…";
    try{
      paymentTransactionRows=await rpc("get_payment_transactions",{p_business_id:business.business_id,p_limit:150});
      if(!Array.isArray(paymentTransactionRows))paymentTransactionRows=[];
      renderPaymentTransactions();
    }catch(error){if(host)host.textContent=error.message||"Payment records could not be loaded.";}
  }

  function renderPaymentRiskEvents(events){
    const host=$("paymentRiskEvents");if(!host)return;host.replaceChildren();
    if(!Array.isArray(events)||!events.length){host.innerHTML='<div class="payments-empty compact"><strong>No payment security events yet</strong><p>PIN activations, revocations and owner acknowledgements will appear here.</p></div>';return;}
    events.forEach(event=>{
      const row=document.createElement("article");row.className="payments-risk-event";
      const title=document.createElement("strong");title.textContent=String(event.event_type||"Security event").replaceAll("_"," ");
      const date=document.createElement("small");date.textContent=new Date(event.created_at).toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short"});
      const detail=document.createElement("p");
      const meta=event.metadata||{};detail.textContent=meta.acknowledgement||meta.reason||"A protected payment security event was recorded.";
      row.append(title,date,detail);host.append(row);
    });
  }

  async function loadPaymentRisk(){
    if(!isOwner)return;
    const host=$("paymentRiskEvents");if(host)host.textContent="Loading protected security history…";
    try{renderPaymentRiskEvents(await rpc("get_payment_security_events",{p_business_id:business.business_id,p_limit:50}));}
    catch(error){if(host)host.textContent=error.message||"Risk history could not be loaded.";}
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
    await loadPaymentAccess();
    if(!isOwner){
      const riskTab=document.querySelector('[data-payment-tab="security"]');
      if(riskTab)riskTab.hidden=true;
    }
    const runId=new URLSearchParams(window.location.search).get("run");
    if(runId)await openSetup(runId);
  }

  tabs.forEach(tab=>tab.addEventListener("click",()=>{
    const name=tab.dataset.paymentTab;showTab(name);
    if(name==="access")loadPaymentAccess();
    if(name==="security")loadPaymentRisk();
    if(name==="transactions")loadPaymentTransactions();
  }));
  $("paymentPinForm")?.addEventListener("submit",async event=>{
    event.preventDefault();
    const pin=$("paymentPin").value,confirm=$("confirmPaymentPin").value;
    const feedback=$("paymentPinFeedback"),button=event.submitter;
    if(!/^\\d{6}$/.test(pin)||pin!==confirm){feedback.textContent="Enter and confirm the same six-digit PIN.";return;}
    button.disabled=true;feedback.textContent="Saving your PIN securely…";
    try{
      await rpc("set_my_business_payment_pin",{p_business_id:business.business_id,p_pin:pin,p_confirm_pin:confirm});
      $("paymentPin").value="";$("confirmPaymentPin").value="";
      feedback.textContent="Your payment PIN has been activated.";
      await loadPaymentAccess();
    }catch(error){feedback.textContent=error.message||"Payment PIN could not be saved.";}
    finally{button.disabled=false;}
  });
  $("paymentRiskAckForm")?.addEventListener("submit",async event=>{
    event.preventDefault();const feedback=$("paymentRiskAckFeedback"),button=event.submitter;
    button.disabled=true;feedback.textContent="Recording owner acknowledgement…";
    try{
      await rpc("acknowledge_payment_risk",{p_business_id:business.business_id,p_acknowledgement:$("paymentRiskAck").value});
      $("paymentRiskAck").value="";feedback.textContent="Acknowledgement recorded in protected audit history.";await loadPaymentRisk();
    }catch(error){feedback.textContent=error.message||"Fresh owner authentication is required before recording this acknowledgement.";}
    finally{button.disabled=false;}
  });
  $("refreshPaymentRisk")?.addEventListener("click",loadPaymentRisk);
  ["paymentRevokeClose","paymentRevokeCancel"].forEach(id=>$(id)?.addEventListener("click",()=>$("paymentRevokeDialog").close()));
  $("paymentRevokeForm")?.addEventListener("submit",async event=>{
    event.preventDefault();const button=event.submitter,feedback=$("paymentRevokeFeedback");
    if(!revokeTargetUserId){feedback.textContent="Select a team member first.";return;}
    button.disabled=true;feedback.textContent="Checking owner authentication and revoking PIN…";
    try{
      if(paymentPinAction==="restore"){
        await rpc("restore_business_member_payment_pin_setup",{p_business_id:business.business_id,p_user_id:revokeTargetUserId,p_reason:$("paymentRevokeReason").value});
        feedback.textContent="PIN setup restored. The team member can now create a new PIN.";
      }else{
        await rpc("revoke_business_member_payment_pin",{p_business_id:business.business_id,p_user_id:revokeTargetUserId,p_reason:$("paymentRevokeReason").value});
        feedback.textContent="Payment PIN revoked.";
      }
      revokeTargetUserId=null;
      await loadPaymentAccess();await loadPaymentRisk();
      setTimeout(()=>$("paymentRevokeDialog").close(),700);
    }catch(error){feedback.textContent=error.message||"PIN revocation failed. A recent owner sign-in may be required.";}
    finally{button.disabled=false;}
  });
  $("bankDirectorySearch")?.addEventListener("input",()=>{
    const query=$("bankDirectorySearch").value.trim().toLowerCase();
    document.querySelectorAll(".payments-bank-tile").forEach(tile=>{
      tile.hidden=!tile.textContent.toLowerCase().includes(query);
    });
  });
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
  $("paymentStatusFilter")?.addEventListener("change",renderPaymentTransactions);
  $("paymentSearch")?.addEventListener("input",renderPaymentTransactions);

  if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(error=>showEmpty("Payments could not be loaded",error.message||"Please refresh and try again.")),{once:true});
  else init().catch(error=>showEmpty("Payments could not be loaded",error.message||"Please refresh and try again."));
})();
