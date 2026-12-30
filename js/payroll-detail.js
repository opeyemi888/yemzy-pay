(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase,business,runId,detail,sandbox=false,devWorkflowTest=false,busy=false,hasApprovalWorkflows=false,isOwner=false,permissionKeys=new Set(),itemPage=0,itemPageSize=100,itemSearch="",itemBranchFilter="",itemDepartmentFilter="",schedulePage=0,scheduleSearch="",scheduleBranchFilter="",scheduleDepartmentFilter="",selectedEmployeeIds=new Set(),originalSelectedEmployeeIds=[];
const can=key=>isOwner||permissionKeys.has(key);
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);
const dateLabel=s=>s?new Date(s+"T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"—";
const parseKobo=v=>{const s=String(v).trim().replace(/,/g,"");if(!/^\d+(\.\d{1,2})?$/.test(s))throw new Error("Enter a valid amount.");const [a,b=""]=s.split(".");const n=BigInt(a)*100n+BigInt((b+"00").slice(0,2));if(n>9007199254740991n)throw new Error("Amount is too large.");return Number(n);};
function createModernFilter(label,options,current,onChange){
 const wrap=document.createElement("div");wrap.className="payroll-filter";
 const trigger=document.createElement("button");trigger.type="button";trigger.className="payroll-filter-trigger";trigger.setAttribute("aria-haspopup","listbox");trigger.setAttribute("aria-expanded","false");
 const value=options.find(x=>String(x.value)===String(current))||options[0];
 const labelNode=document.createElement("span");labelNode.className="payroll-filter-label";labelNode.textContent=label;
 const valueNode=document.createElement("strong");valueNode.className="payroll-filter-value";valueNode.textContent=value?.label||"All";
 const chevron=document.createElement("span");chevron.className="payroll-filter-chevron";chevron.setAttribute("aria-hidden","true");chevron.textContent="⌄";
 trigger.append(labelNode,valueNode,chevron);
 const menu=document.createElement("div");menu.className="payroll-filter-menu";menu.hidden=true;menu.setAttribute("role","listbox");menu.setAttribute("aria-label",label);
 options.forEach(option=>{
  const item=document.createElement("button");item.type="button";item.className="payroll-filter-option"+(String(option.value)===String(current)?" active":"");item.setAttribute("role","option");item.setAttribute("aria-selected",String(String(option.value)===String(current)));item.textContent=option.label;
  item.addEventListener("click",()=>{menu.hidden=true;trigger.setAttribute("aria-expanded","false");onChange(option.value);});
  menu.append(item);
 });
 trigger.addEventListener("click",()=>{const open=menu.hidden;document.querySelectorAll(".payroll-filter-menu").forEach(x=>{x.hidden=true;x.parentElement?.querySelector(".payroll-filter-trigger")?.setAttribute("aria-expanded","false");});menu.hidden=!open;trigger.setAttribute("aria-expanded",String(open));});
 wrap.append(trigger,menu);return wrap;
}
function error(m){$("detailError").textContent=m||"";}
function button(label,cls,fn){const b=document.createElement("button");b.type="button";b.className=cls;b.textContent=label;b.addEventListener("click",fn);return b;}
async function rpc(name,args){const {data,error:e}=await supabase.rpc(name,args);if(e)throw e;return data;}
async function load(){
 detail=await rpc("get_payroll_run_overview",{p_business_id:business.business_id,p_payroll_run_id:runId});
 const r=detail.run;sandbox=!!r.is_sandbox;
 originalSelectedEmployeeIds=Array.isArray(detail.selected_employee_ids)?detail.selected_employee_ids.slice():[];
 selectedEmployeeIds=new Set(originalSelectedEmployeeIds);
 $("runTitle").textContent=(r.pay_frequency==="custom"?"Custom":r.pay_frequency.charAt(0).toUpperCase()+r.pay_frequency.slice(1))+" payroll";
 $("runPeriod").textContent=dateLabel(r.period_start)+" – "+dateLabel(r.period_end);
 $("runTotal").textContent=money(r.total_obligation_kobo);
 $("runFrequency").textContent=r.pay_frequency==="custom"?r.custom_interval_value+" "+r.custom_interval_unit:r.pay_frequency;
 $("runStatus").textContent=String(r.status).replaceAll("_"," ");
 $("runCreated").textContent="Created "+new Date(r.created_at).toLocaleDateString("en-NG");
 if(sandbox){$("detailBanner").hidden=false;$("detailBanner").textContent="Development sandbox draft. It is isolated from live payroll. Approval, payment release and payment recording are disabled; no funds can move.";}else if(business.verification_status!=="verified"&&!devWorkflowTest){$("detailBanner").hidden=false;$("detailBanner").textContent="Business verification is pending. Payroll actions remain locked until the owner completes verification.";}else if(devWorkflowTest){$("detailBanner").hidden=false;$("detailBanner").textContent="Development workflow test: this workspace can test team submission and owner approval. Business verification remains pending; payment execution is not enabled.";}else{$("detailBanner").hidden=true;}
 renderActions(r);
 itemPage=0;itemSearch="";itemBranchFilter="";itemDepartmentFilter="";
 const itemData=await rpc("get_payroll_run_items_page",{p_business_id:business.business_id,p_payroll_run_id:runId,p_page:0,p_page_size:itemPageSize,p_search:null,p_branch_id:null,p_department_id:null});
 renderItems(itemData,r);
 renderAudit(detail.audit||[]);
 schedulePage=0;scheduleSearch="";scheduleBranchFilter="";scheduleDepartmentFilter="";
 if(r.status==="draft"&&r.pay_frequency!=="mixed"&&can("payroll.prepare")){
  const scheduleData=await fetchSchedulePage(0,r);
  renderEmployeePicker(scheduleData,r);
 }else renderEmployeePicker(null,r);
}
async function fetchSchedulePage(page,r){
 return rpc("get_payroll_schedule_page",{
  p_business_id:business.business_id,p_from_date:r.period_start,p_to_date:r.period_end,
  p_page:page,p_page_size:100,p_search:scheduleSearch||null,
  p_branch_id:scheduleBranchFilter||null,p_department_id:scheduleDepartmentFilter||null,
  p_pay_frequency:r.pay_frequency,p_custom_interval_value:r.custom_interval_value??null,
  p_custom_interval_unit:r.custom_interval_unit??null
 });
}
async function loadSchedulePage(page,r){
 schedulePage=page;
 const data=await fetchSchedulePage(page,r);
 renderEmployeePicker(data,r);
}
async function loadItemsPage(page){
 itemPage=page;
 const data=await rpc("get_payroll_run_items_page",{
  p_business_id:business.business_id,p_payroll_run_id:runId,
  p_page:page,p_page_size:itemPageSize,p_search:itemSearch||null,
  p_branch_id:itemBranchFilter||null,p_department_id:itemDepartmentFilter||null
 });
 renderItems(data,detail.run);
}
function renderEmployeePicker(data,r){
 const panel=$("employeePickerPanel"),list=$("employeePicker"),save=$("saveEmployeeSelection");
 if(!panel||!list||!save)return;
 panel.hidden=r.status!=="draft"||r.pay_frequency==="mixed"||!can("payroll.prepare");
 list.replaceChildren();
 if(panel.hidden)return;
 if(!data||!Array.isArray(data.rows)){
  const p=document.createElement("p");p.className="employee-picker-empty";p.textContent="Scheduled employees could not be loaded.";
  list.append(p);save.hidden=true;return;
 }
 save.hidden=false;
 const toolbar=document.createElement("div");toolbar.className="schedule-period";toolbar.style.display="grid";toolbar.style.gridTemplateColumns="repeat(auto-fit,minmax(170px,1fr))";toolbar.style.gap="8px";
 const search=document.createElement("input");search.type="search";search.placeholder="Search employee, department or branch";search.value=scheduleSearch;search.setAttribute("aria-label","Search scheduled employees");
 const searchButton=button("Search","secondary-button",()=>{scheduleSearch=search.value.trim();loadSchedulePage(0,r).catch(e=>error(e.message||"Could not search scheduled employees."));});
 search.addEventListener("keydown",e=>{if(e.key==="Enter"){e.preventDefault();scheduleSearch=search.value.trim();loadSchedulePage(0,r).catch(err=>error(err.message||"Could not search scheduled employees."));}});
 const branch=createModernFilter("Branch",[{value:"",label:"All branches"},...(data.branch_options||[]).map(x=>({value:x.id,label:x.name}))],scheduleBranchFilter,value=>{scheduleBranchFilter=value;loadSchedulePage(0,r).catch(e=>error(e.message||"Could not filter scheduled employees."));});
 const dept=createModernFilter("Department",[{value:"",label:"All departments"},...(data.department_options||[]).map(x=>({value:x.id,label:x.name}))],scheduleDepartmentFilter,value=>{scheduleDepartmentFilter=value;loadSchedulePage(0,r).catch(e=>error(e.message||"Could not filter scheduled employees."));});
 toolbar.append(search,searchButton,branch,dept);list.append(toolbar);
 const count=document.createElement("p");count.className="employee-picker-count";
 const updateCount=()=>{count.textContent=selectedEmployeeIds.size+" selected · "+Number(data.total_count||0)+" eligible in this payroll period";save.disabled=selectedEmployeeIds.size===0;};
 updateCount();list.append(count);
 if(!data.rows.length){
  const empty=document.createElement("p");empty.className="employee-picker-empty";
  empty.textContent=Number(data.total_count)===0?"No employees match these filters or are scheduled for this payroll period.":"No scheduled employees found on this page.";
  list.append(empty);
 }
 data.rows.forEach(e=>{
  const row=document.createElement("label");row.className="employee-picker-row";
  const check=document.createElement("input");check.type="checkbox";check.value=e.employee_id;check.checked=selectedEmployeeIds.has(e.employee_id);
  check.addEventListener("change",()=>{if(check.checked)selectedEmployeeIds.add(e.employee_id);else selectedEmployeeIds.delete(e.employee_id);updateCount();});
  const info=document.createElement("span");const name=document.createElement("strong");name.textContent=e.employee_name;
  const meta=document.createElement("small");meta.textContent=[e.department_name,e.branch_name,"Payday "+dateLabel(e.payday_date),e.payday_time?String(e.payday_time).slice(0,5)+" WAT":"Time not set"].filter(Boolean).join(" · ");
  info.append(name,meta);const amount=document.createElement("strong");amount.textContent=money(e.salary_kobo);row.append(check,info,amount);list.append(row);
 });
 const pages=Math.max(1,Math.ceil(Number(data.total_count||0)/100));
 const pager=document.createElement("div");pager.className="schedule-period";pager.style.display="flex";pager.style.justifyContent="space-between";pager.style.alignItems="center";pager.style.gap="8px";
 const prev=button("Previous","secondary-button",()=>loadSchedulePage(schedulePage-1,r).catch(e=>error(e.message||"Could not load previous page.")));prev.disabled=schedulePage===0;
 const label=document.createElement("span");const total=Number(data.total_count||0);label.textContent=total?"Showing "+(schedulePage*100+1)+"–"+Math.min((schedulePage+1)*100,total)+" of "+total+" eligible employees":"No matching employees";
 const next=button("Next","secondary-button",()=>loadSchedulePage(schedulePage+1,r).catch(e=>error(e.message||"Could not load next page.")));next.disabled=schedulePage>=pages-1;
 pager.append(prev,label,next);list.append(pager);
 save.onclick=async()=>{
  const ids=Array.from(selectedEmployeeIds);
  if(!ids.length){error("A payroll draft must contain at least one employee.");return;}
  const excluded=originalSelectedEmployeeIds.filter(id=>!selectedEmployeeIds.has(id));
  let exclusionReason=null;
  if(excluded.length){
   exclusionReason=prompt("You are excluding "+excluded.length+" employee(s) from this payroll. Give one reason for this batch (at least 10 characters). The reason will be recorded against each excluded employee.");
   if(exclusionReason===null)return;
   exclusionReason=exclusionReason.trim();
   if(exclusionReason.length<10){error("Please provide a clear exclusion reason of at least 10 characters.");return;}
  }
  save.disabled=true;save.textContent="Saving selection…";
  try{error("");await rpc("update_payroll_draft_employees_with_version",{p_business_id:business.business_id,p_payroll_run_id:runId,p_employee_ids:ids,p_expected_version:Number(detail.run.version),p_exclusion_reason:exclusionReason});save.textContent="Save employee selection";await load();}
  catch(e){error(e.message||"Could not update the employee selection.");save.disabled=false;save.textContent="Save employee selection";}
 };
}
function renderActions(r){
 const box=$("runActions");box.replaceChildren();
 const desc=$("actionDescription");
 if(sandbox){desc.textContent="Development sandbox mode is read-only for team members. Owners may cancel sandbox drafts.";if(isOwner&&["draft","rejected"].includes(r.status))box.append(button("Cancel sandbox draft","danger-button",cancelDraft));return;}
 if(business.verification_status!=="verified"&&!devWorkflowTest){desc.textContent=["draft","rejected"].includes(r.status)?"Business verification is required before payroll actions can proceed.":"Business verification is required before payroll approval, release or payment recording.";if(can("payroll.prepare")&&["draft","rejected"].includes(r.status))box.append(button("Cancel draft","danger-button",cancelDraft));return;}
 if(r.status==="draft"){
  if(hasApprovalWorkflows){
   desc.textContent="Review the salary snapshots. Your available actions depend on your assigned payroll permissions.";
   if(can("payroll.submit"))box.append(button("Submit for approval","primary-button",submit));
  }else{
   desc.textContent="This plan uses owner confirmation for direct release. Payroll preparation permission does not grant release authority.";
   if(isOwner)box.append(button("Confirm payroll for release","primary-button",confirmForRelease));
  }
  if(can("payroll.prepare"))box.append(button("Cancel draft","danger-button",cancelDraft));
  if(!box.children.length)desc.textContent="You have read-only access to this payroll. No action permission is assigned to your role.";
 }
 else if(r.status==="pending_approval"){
  if(hasApprovalWorkflows&&can("payroll.approve")){desc.textContent="Review this payroll before approving or rejecting it.";box.append(button("Approve payroll","primary-button",()=>review("approve")),button("Reject payroll","danger-button",()=>review("reject")));}
  else desc.textContent="You can view this payroll, but your role is not authorised to approve or reject it.";
 }
 else if(r.status==="approved"){
  if(can("payroll.release")){desc.textContent="This payroll is approved and locked. Choose a payment method to continue; no money moves until separately authorised.";box.append(button("Choose payment method","primary-button",()=>window.location.assign("payments.html?run="+encodeURIComponent(runId))));}
  if(isOwner)box.append(button("Cancel before payment","danger-button",cancelDraft));
  else desc.textContent="This payroll is approved. Your role does not include permission to release it.";
 }
 else if(["processing","partially_paid"].includes(r.status)){desc.textContent=can("payroll.record_payment")?"Record confirmed payments against each employee. Only confirmed payments count as paid.":"You can view payment progress, but your role does not include payment-recording permission.";if(r.status==="processing"&&isOwner)box.append(button("Cancel before payment","danger-button",cancelDraft));}
 else if(r.status==="paid"){desc.textContent="All payroll items are settled. Any zero-net items are marked no payment due."; }
 else if(r.status==="rejected"){desc.textContent=can("payroll.prepare")?"This payroll was rejected. You may cancel it and prepare a revised draft.":"This payroll was rejected. Your role does not include permission to revise it.";}
 else {desc.textContent="No further actions are available for this payroll.";}
}
function renderItems(pageData,r){
 const box=$("itemsList");box.replaceChildren();
 const items=Array.isArray(pageData.items)?pageData.items:[];
 itemPage=Number(pageData.page||0);
 const total=Number(pageData.total_count||0);
 const toolbar=document.createElement("div");toolbar.className="schedule-period";toolbar.style.display="grid";toolbar.style.gridTemplateColumns="repeat(auto-fit,minmax(170px,1fr))";toolbar.style.gap="8px";
 const search=document.createElement("input");search.type="search";search.placeholder="Search employee, department or role";search.value=itemSearch;search.setAttribute("aria-label","Search payroll items");
 const searchButton=button("Search","secondary-button",()=>{itemSearch=search.value.trim();loadItemsPage(0).catch(e=>error(e.message||"Could not search payroll items."));});
 search.addEventListener("keydown",e=>{if(e.key==="Enter"){e.preventDefault();itemSearch=search.value.trim();loadItemsPage(0).catch(err=>error(err.message||"Could not search payroll items."));}});
 const branch=createModernFilter("Branch",[{value:"",label:"All branches"},...(pageData.branch_options||[]).map(x=>({value:x.id,label:x.name}))],itemBranchFilter,value=>{itemBranchFilter=value;loadItemsPage(0).catch(e=>error(e.message||"Could not filter payroll items."));});
 const dept=createModernFilter("Department",[{value:"",label:"All departments"},...(pageData.department_options||[]).map(x=>({value:x.id,label:x.name}))],itemDepartmentFilter,value=>{itemDepartmentFilter=value;loadItemsPage(0).catch(e=>error(e.message||"Could not filter payroll items."));});
 toolbar.append(search,searchButton,branch,dept);box.append(toolbar);
 if(!items.length){const empty=document.createElement("p");empty.className="employee-picker-empty";empty.textContent=total?"No employees match these filters.":"No employee snapshots were found.";box.append(empty);}
 items.forEach(item=>{

  const card=document.createElement("article");card.className="detail-item-card";
  const head=document.createElement("button");head.type="button";head.className="detail-item-head detail-item-open";head.setAttribute("aria-expanded","false");
  const info=document.createElement("span");info.className="detail-item-heading-info";const name=document.createElement("strong");name.textContent=item.employee_name;
  const meta=document.createElement("small");const payday=item.payday_date?("Payday "+dateLabel(item.payday_date)+(item.payday_time?" · "+String(item.payday_time).slice(0,5)+" WAT":"")):"Payday not configured";meta.textContent=[item.job_title,item.department,item.pay_frequency,payday].filter(Boolean).join(" · ");
  info.append(name,meta);const total=document.createElement("strong");total.className="detail-item-total";total.textContent=money(item.net_pay_kobo);
  const openLabel=document.createElement("span");openLabel.className="detail-item-open-label";openLabel.textContent="View / edit";
  head.append(info,total,openLabel);card.append(head);
  head.addEventListener("click",()=>{const expanded=card.classList.toggle("is-expanded");head.setAttribute("aria-expanded",String(expanded));openLabel.textContent=expanded?"Close details":"View / edit";});
  if(r.pay_frequency==="mixed"){
   const period=document.createElement("div");period.className="detail-period-editor";
   const start=field("Employee pay period starts","date");start.input.value=item.pay_period_start||r.period_start;start.input.disabled=r.status!=="draft";
   const end=field("Employee pay period ends","date");end.input.value=item.pay_period_end||r.period_end;end.input.disabled=r.status!=="draft";
   period.append(start.wrap,end.wrap);
   if(r.status==="draft"&&isOwner)period.append(button("Save employee period","secondary-button",async()=>{
    try{
     error("");
     if(!start.input.value||!end.input.value||end.input.value<start.input.value)throw new Error("Choose a valid employee pay period.");
     await rpc("update_unified_payroll_item_period_with_version",{p_business_id:business.business_id,p_payroll_run_id:runId,p_payroll_item_id:item.id,p_period_start:start.input.value,p_period_end:end.input.value,p_expected_version:Number(detail.run.version)});
     await load();
    }catch(e){error(e.message||"Could not save this employee pay period.");}
   }));
   card.append(period);
  }
  const grid=document.createElement("div");grid.className="detail-amount-grid";
  const inputs={};
  [["Payroll base salary",item.base_salary_kobo],["Allowances",item.allowances_kobo],["Deductions",item.deductions_kobo],["Net pay",item.net_pay_kobo]].forEach(([label,val])=>{
   const wrap=document.createElement("label");wrap.textContent=label;const input=document.createElement("input");input.type="number";input.min="0";input.step="0.01";input.value=(Number(val)/100).toFixed(2);
   if(label==="Net pay")input.disabled=true;else if(r.status!=="draft")input.disabled=true;
   inputs[label]=input;wrap.append(input);grid.append(wrap);
  });
  card.append(grid);
  if(r.status==="draft"&&can("payroll.edit_amounts")){card.append(button("Save salary changes","secondary-button detail-save-item",async()=>{
   try{error("");const payload={p_business_id:business.business_id,p_payroll_run_id:runId,p_payroll_item_id:item.id,
    p_base_salary_kobo:parseKobo(inputs["Payroll base salary"].value),p_allowances_kobo:parseKobo(inputs.Allowances.value),p_deductions_kobo:parseKobo(inputs.Deductions.value)};
    const oldBase=Number(item.base_salary_kobo||0),newBase=payload.p_base_salary_kobo;
    const requiresReason=oldBase===0?newBase>0:Math.abs(newBase-oldBase)/oldBase>=0.20;
    let reason=null;
    if(requiresReason){reason=prompt("This changes the payroll base salary for this payroll by 20% or more. Enter the reason for this payroll-only adjustment (at least 10 characters).");if(reason===null)return;reason=reason.trim();if(reason.length<10)throw new Error("A reason of at least 10 characters is required for a salary change of 20% or more.");}
    await rpc("update_payroll_draft_item_amounts_with_version",{...payload,p_expected_version:Number(detail.run.version),p_reason:reason});await load();
   }catch(e){error(e.message||"Could not save salary changes.");}
  }));}
  const paid=document.createElement("div");paid.className="payment-progress";paid.textContent="Paid "+money(item.amount_paid_kobo)+" · Remaining "+money(item.net_pay_kobo-item.amount_paid_kobo)+" · "+String(item.payment_status||"unpaid").replaceAll("_"," ");card.append(paid);
  if(item.fixed_salary_changed_since_snapshot){const salaryWarning=document.createElement("div");salaryWarning.className="payment-history";salaryWarning.textContent="Employee Fixed Salary changed after this payroll draft was created. Original snapshot: "+money(item.fixed_salary_snapshot_kobo)+" · Current registered salary: "+money(item.current_fixed_salary_kobo)+". The payroll base amount has not changed automatically.";card.append(salaryWarning);}
  else if(item.fixed_salary_snapshot_source==="legacy_base_salary_assumed"){const salaryWarning=document.createElement("div");salaryWarning.className="payment-history";salaryWarning.textContent="This older payroll has no verifiable Fixed Salary history at creation. The saved payroll base amount was used as the best available snapshot.";card.append(salaryWarning);}
  if(["changed","not_snapshotted","missing"].includes(item.bank_details_snapshot_status)&&!["cancelled","rejected"].includes(r.status)){const bankWarning=document.createElement("div");bankWarning.className="payment-history";bankWarning.textContent=item.bank_details_snapshot_status==="changed"?"Employee bank details changed after this payroll draft was created. Verify the current details in the employee record before making or recording payment.":"This payroll item has no saved bank-details version. Verify the current details in the employee record before making or recording payment.";card.append(bankWarning);}
  if(item.payments?.length){const hist=document.createElement("div");hist.className="payment-history";hist.textContent="Confirmed: "+item.payments.map(p=>dateLabel(p.payment_date)+" · "+money(p.amount_kobo)+" · "+p.payment_method+(p.payment_reference?" · Ref "+p.payment_reference:"")+(p.reversal?" · REVERSED in YEMZY PAY: "+money(p.reversal.amount_kobo)+" · "+p.reversal.reason:"")).join(" | ");card.append(hist);}
  if(isOwner&&!sandbox&&business.verification_status==="verified"&&["processing","partially_paid","paid"].includes(r.status)){(item.payments||[]).filter(p=>!p.reversal).forEach(payment=>{const reverse=button("Reverse payment record","danger-button",()=>{reverse.disabled=true;const form=document.createElement("div");form.className="payment-entry";const note=document.createElement("div");note.className="payment-history";note.textContent="This corrects the YEMZY PAY record only. It does not reverse or refund the bank transfer.";const reason=field("Correction reason","text");reason.input.placeholder="Explain why this payment record is incorrect";reason.input.minLength=10;reason.input.maxLength=500;const cancel=button("Keep payment record","secondary-button",()=>{form.remove();reverse.disabled=false;});const save=button("Confirm reversal","danger-button",async()=>{const text=reason.input.value.trim();if(text.length<10){error("Please provide a correction reason of at least 10 characters.");return;}const idKey=paymentReversalKey(payment.id);save.disabled=true;save.textContent="Reversing…";try{await rpc("reverse_payroll_payment",{p_business_id:business.business_id,p_payroll_run_id:runId,p_payroll_item_id:item.id,p_payment_id:payment.id,p_reason:text,p_idempotency_key:idKey});localStorage.removeItem(idKey);await load();}catch(e){error(e.message||"Could not reverse this payment record.");save.disabled=false;save.textContent="Confirm reversal";}});form.append(note,reason.wrap,cancel,save);card.append(form);});card.append(reverse);});}
  if(item.payment_failures?.length){const hist=document.createElement("div");hist.className="payment-history payment-failure-history";hist.textContent="Failed attempts: "+item.payment_failures.map(p=>dateLabel(p.attempt_date)+" · "+money(p.attempted_amount_kobo)+" · "+p.payment_method+" · "+p.failure_reason).join(" | ");card.append(hist);}
  if(["processing","partially_paid"].includes(r.status)&&!sandbox&&business.verification_status==="verified"&&can("payroll.record_payment")&&item.amount_paid_kobo<item.net_pay_kobo){
   const form=document.createElement("div");form.className="payment-entry";
   const amount=field("Amount (₦)","number");amount.input.min="0.01";amount.input.step="0.01";amount.input.max=((item.net_pay_kobo-item.amount_paid_kobo)/100).toFixed(2);
   const method=field("Payment method","select");["bank_transfer","cash","card","other"].forEach(v=>{const o=document.createElement("option");o.value=v;o.textContent=v.replaceAll("_"," ");method.input.append(o);});
   const date=field("Payment date","date");const today=new Date();date.input.value=today.getFullYear()+"-"+String(today.getMonth()+1).padStart(2,"0")+"-"+String(today.getDate()).padStart(2,"0");
   const ref=field("Payment reference","text");ref.input.placeholder="Optional reference";
   const notes=field("Notes","text");notes.input.placeholder="Optional note";
   const reason=field("Failure reason","text");reason.input.placeholder="Explain why this payment attempt failed";reason.input.minLength=5;reason.input.maxLength=500;reason.wrap.classList.add("full");
   const save=button("Record confirmed payment","primary-button",async()=>{
    try{error("");const k=parseKobo(amount.input.value);if(k<=0||k>item.net_pay_kobo-item.amount_paid_kobo)throw new Error("Payment must be positive and no greater than the remaining balance.");
     const idKey=paymentKey(item.id);
     save.disabled=true;save.textContent="Recording…";
     await rpc("record_payroll_payment",{p_business_id:business.business_id,p_payroll_run_id:runId,p_payroll_item_id:item.id,p_amount_kobo:k,
      p_payment_method:method.input.value,p_payment_date:date.input.value,p_idempotency_key:idKey,p_payment_reference:ref.input.value.trim()||null,p_notes:notes.input.value.trim()||null});
     localStorage.removeItem(idKey);await load();
    }catch(e){error(e.message||"Could not record payment.");save.disabled=false;save.textContent="Record confirmed payment";}
   });
   const failed=button("Record failed attempt","danger-button",async()=>{
    const failureReason=reason.input.value.trim();
    if(failureReason.length<5){error("Enter a clear failure reason of at least 5 characters.");reason.input.focus();return;}
    try{error("");failed.disabled=true;failed.textContent="Recording failure…";
     const idKey=paymentKey(item.id,"failed");
     await rpc("record_payroll_payment_failure",{p_business_id:business.business_id,p_payroll_run_id:runId,p_payroll_item_id:item.id,
      p_amount_kobo:parseKobo(amount.input.value),p_payment_method:method.input.value,p_attempt_date:date.input.value,
      p_idempotency_key:idKey,p_failure_reason:failureReason,p_payment_reference:ref.input.value.trim()||null});
     localStorage.removeItem(idKey);await load();
    }catch(e){error(e.message||"Could not record the failed payment attempt.");failed.disabled=false;failed.textContent="Record failed attempt";}
   });
   form.append(amount.wrap,method.wrap,date.wrap,ref.wrap,notes.wrap,reason.wrap,save,failed);card.append(form);
  }
  box.append(card);
 });
 const pages=Math.max(1,Math.ceil(total/itemPageSize));
 const pager=document.createElement("div");pager.className="schedule-period";pager.style.display="flex";pager.style.justifyContent="space-between";pager.style.alignItems="center";pager.style.gap="8px";
 const prev=button("Previous","secondary-button",()=>loadItemsPage(itemPage-1).catch(e=>error(e.message||"Could not load previous payroll page.")));prev.disabled=itemPage===0;
 const label=document.createElement("span");label.textContent=total?"Showing "+(itemPage*itemPageSize+1)+"–"+Math.min((itemPage+1)*itemPageSize,total)+" of "+total+" employees":"No matching employees";
 const next=button("Next","secondary-button",()=>loadItemsPage(itemPage+1).catch(e=>error(e.message||"Could not load next payroll page.")));next.disabled=itemPage>=pages-1;
 pager.append(prev,label,next);box.append(pager);
}
function field(label,type){const wrap=document.createElement("label");wrap.textContent=label;const input=document.createElement(type==="select"?"select":"input");if(type!=="select")input.type=type;wrap.append(input);return {wrap,input};}
function paymentKey(itemId,kind="confirmed"){const key="yemzy_pay_payment_key:"+kind+":"+business.business_id+":"+runId+":"+itemId;let value=localStorage.getItem(key);if(!value){value=(crypto.randomUUID?crypto.randomUUID():Date.now().toString(36)+Math.random().toString(36).slice(2))+Date.now().toString(36);localStorage.setItem(key,value);}return value;}
function paymentReversalKey(paymentId){const key="yemzy_pay_payment_reversal_key:"+business.business_id+":"+runId+":"+paymentId;let value=localStorage.getItem(key);if(!value){value=(crypto.randomUUID?crypto.randomUUID():Date.now().toString(36)+Math.random().toString(36).slice(2))+Date.now().toString(36);localStorage.setItem(key,value);}return value;}
function approvalKey(kind){const key="yemzy_payroll_approval_key:"+business.business_id+":"+runId+":"+kind;let value=localStorage.getItem(key);if(!value){value=(crypto.randomUUID?crypto.randomUUID():Date.now().toString(36)+Math.random().toString(36).slice(2))+Date.now().toString(36);localStorage.setItem(key,value);}return value;}
async function confirmForRelease(){
 if(busy)return;
 busy=true;
 const actionButtons=Array.from($("runActions").querySelectorAll("button"));
 actionButtons.forEach(b=>b.disabled=true);
 try{
  error("");
  const pinStatus=await rpc("get_payroll_approval_pin_status",{p_business_id:business.business_id});
  const credentials=await requestPayrollPin(!pinStatus?.configured);
  if(!credentials)return;
  if(!pinStatus?.configured){
   await rpc("set_payroll_approval_pin",{p_business_id:business.business_id,p_pin:credentials.pin,p_confirm_pin:credentials.confirm});
  }
  const expectedVersion=Number(detail?.run?.version);
  const expectedTotal=Number(detail?.run?.total_obligation_kobo);
  if(!Number.isSafeInteger(expectedVersion)||!Number.isSafeInteger(expectedTotal)){
   throw new Error("The payroll review snapshot is unavailable. Reload the payroll and try again.");
  }
  error("Verifying PIN and confirming the reviewed payroll…");
  const idKey=approvalKey("direct");
  const result=await rpc("confirm_payroll_for_release_idempotent",{
   p_business_id:business.business_id,
   p_payroll_run_id:runId,
   p_pin:credentials.pin,
   p_expected_version:expectedVersion,
   p_expected_total_kobo:expectedTotal,
   p_idempotency_key:idKey
  });
  if(result?.status==="approved")localStorage.removeItem("yemzy_payroll_approval_key:"+business.business_id+":"+runId+":direct");
  if(["pin_invalid","pin_locked","pin_setup_required"].includes(result?.status)){
   throw new Error(result.message||"Payroll PIN verification failed.");
  }
  if(result?.status!=="approved"){
   throw new Error(result?.message||"Payroll confirmation did not complete.");
  }
  await load();
  window.location.assign("payments.html?run="+encodeURIComponent(runId));
  return;
 }catch(e){
  error(e.message||"Could not confirm payroll for release.");
  actionButtons.forEach(b=>b.disabled=false);
 }finally{actionButtons.forEach(b=>{if(b.isConnected)b.disabled=false;});busy=false;}
}
async function submit(){if(busy)return;try{error("");busy=true;const result=await rpc("submit_payroll_for_approval",{p_business_id:business.business_id,p_payroll_run_id:runId});await load();if(result?.message)error(result.message);}catch(e){error(e.message||"Could not submit payroll.");}finally{busy=false;}}
function requestPayrollPin(setup){
 return new Promise(resolve=>{
  const dialog=document.createElement("dialog");dialog.className="payroll-pin-dialog";
  const form=document.createElement("form");form.method="dialog";
  const title=document.createElement("h2");title.textContent=setup?"Create payroll approval PIN":"Confirm payroll approval";
  const copy=document.createElement("p");copy.textContent=setup?"Create a private six-digit PIN. It will be securely hashed and cannot be viewed by team members.":"Enter your private six-digit owner PIN to approve and lock this payroll.";
  const first=document.createElement("input");first.type="password";first.inputMode="numeric";first.pattern="[0-9]{6}";first.maxLength=6;first.minLength=6;first.autocomplete=setup?"new-password":"current-password";first.placeholder="6-digit PIN";first.required=true;first.setAttribute("aria-label","Six-digit payroll approval PIN");
  form.append(title,copy,first);
  let second=null;
  if(setup){second=document.createElement("input");second.type="password";second.inputMode="numeric";second.pattern="[0-9]{6}";second.maxLength=6;second.minLength=6;second.autocomplete="new-password";second.placeholder="Confirm PIN";second.required=true;second.setAttribute("aria-label","Confirm six-digit payroll approval PIN");form.append(second);}
  const errorText=document.createElement("p");errorText.className="payroll-pin-error";errorText.setAttribute("role","alert");form.append(errorText);
  const actions=document.createElement("div");actions.className="payroll-pin-actions";
  const cancel=document.createElement("button");cancel.type="button";cancel.className="secondary-button";cancel.textContent="Cancel";
  const submit=document.createElement("button");submit.type="submit";submit.className="primary-button";submit.textContent=setup?"Create PIN":"Confirm approval";
  actions.append(cancel,submit);form.append(actions);dialog.append(form);document.body.append(dialog);
  const finish=value=>{if(dialog.open)dialog.close();dialog.remove();resolve(value);};
  cancel.addEventListener("click",()=>finish(null));
  form.addEventListener("submit",event=>{event.preventDefault();if(!/^[0-9]{6}$/.test(first.value)){errorText.textContent="Enter exactly six digits.";first.focus();return;}const weakPins=new Set(["000000","111111","123456","654321","121212","112233"]);if(weakPins.has(first.value)){errorText.textContent="Choose a less predictable six-digit PIN. Avoid repeated or obvious sequences.";first.focus();return;}if(second&&second.value!==first.value){errorText.textContent="The PINs do not match.";second.focus();return;}finish({pin:first.value,confirm:second?.value||null});});
  dialog.addEventListener("cancel",event=>{event.preventDefault();finish(null);});
  dialog.showModal();first.focus();
 });
}
async function review(decision){
 let reason=null,pin=null;
 if(decision==="reject"){reason=prompt("Why are you returning this payroll? Please provide at least 10 characters.");if(reason===null)return;if(reason.trim().length<10){error("Please provide a rejection reason of at least 10 characters.");return;}}
 if(decision==="approve"){
  try{
   const pinStatus=await rpc("get_payroll_approval_pin_status",{p_business_id:business.business_id});
   const credentials=await requestPayrollPin(!pinStatus?.configured);
   if(!credentials)return;
   pin=credentials.pin;
   if(!pinStatus?.configured)await rpc("set_payroll_approval_pin",{p_business_id:business.business_id,p_pin:credentials.pin,p_confirm_pin:credentials.confirm});
  }catch(e){error(e.message||"Could not verify your payroll approval PIN setup.");return;}
 }
 if(busy)return;
 busy=true;
 const actionButtons=Array.from($("runActions").querySelectorAll("button"));
 actionButtons.forEach(b=>b.disabled=true);
 try{
  error(decision==="approve"?"Verifying PIN and approving payroll…":"Returning payroll to the preparer…");
  const idKey=approvalKey(decision);
  const result=await rpc("review_payroll_idempotent",{p_business_id:business.business_id,p_payroll_run_id:runId,p_decision:decision,p_reason:reason,p_pin:pin,p_idempotency_key:idKey});
  if(result?.status==="pin_invalid"||result?.status==="pin_locked"||result?.status==="pin_setup_required")throw new Error(result.message||"Payroll PIN verification failed.");
  const expected=decision==="approve"?"approved":"draft";
  if(result?.status!==expected)throw new Error(result?.message||"The payroll review did not complete. Current status: "+String(result?.status||"unknown")+".");
  localStorage.removeItem("yemzy_payroll_approval_key:"+business.business_id+":"+runId+":"+decision);
  await load();
  if(decision==="approve"&&(isOwner||can("payroll.release"))){window.location.assign("payments.html?run="+encodeURIComponent(runId));return;}
  error(result.message||(decision==="approve"?"Payroll approved and locked successfully. The preparer has been notified.":"Payroll returned to the preparer. They have been notified."));
 }catch(e){
  error(e.message||"Could not review payroll. No approval was recorded.");
  actionButtons.forEach(b=>b.disabled=false);
 }finally{busy=false;}
}
async function release(){if(!confirm("Release this approved payroll for manual payment recording? YEMZY PAY will not transfer funds."))return;try{error("");const result=await rpc("release_payroll_for_payment",{p_business_id:business.business_id,p_payroll_run_id:runId});await load();if(result?.message)error(result.message);}catch(e){error(e.message||"Could not release payroll.");}}
async function cancelDraft(){const reason=prompt("Why are you cancelling this payroll? Please provide at least 10 characters.");if(reason===null)return;try{error("");await rpc("cancel_payroll_draft",{p_business_id:business.business_id,p_payroll_run_id:runId,p_reason:reason});await load();}catch(e){error(e.message||"Could not cancel payroll.");}}
function renderAudit(rows){
 const box=$("auditList");box.replaceChildren();
 if(!rows.length){box.textContent="No activity recorded.";return;}
 rows.forEach(row=>{
  const line=document.createElement("div");line.className="detail-audit-row";
  const left=document.createElement("strong");left.textContent=String(row.action).replaceAll("_"," ");
  const right=document.createElement("span");right.textContent=new Date(row.created_at).toLocaleString("en-NG");
  line.append(left,right);box.append(line);
  if(row.reason){const reason=document.createElement("small");reason.className="detail-audit-reason";reason.textContent="Reason: "+row.reason;box.append(reason);}
  const snap=row.before_data?.payroll_item_snapshot;
  if(snap){
   const detail=document.createElement("small");detail.className="detail-audit-snapshot";
   const details=[snap.employee_name_snapshot||"Employee","Payroll base "+money(snap.base_salary_kobo),"Allowances "+money(snap.allowances_kobo),"Deductions "+money(snap.deductions_kobo),"Net "+money(snap.net_pay_kobo),"Period "+dateLabel(snap.pay_period_start_snapshot)+" – "+dateLabel(snap.pay_period_end_snapshot)];if(snap.fixed_salary_snapshot_kobo!=null)details.splice(2,0,"Registered fixed "+money(snap.fixed_salary_snapshot_kobo));detail.textContent=details.join(" · ");
   box.append(detail);
  }
  if(row.action==="salary_change_reason"&&row.before_data&&row.after_data){
   const change=document.createElement("small");change.className="detail-audit-snapshot";
   const pct=row.after_data.change_percent==null?"new salary":Number(row.after_data.change_percent).toFixed(2)+"% change";
   change.textContent="Payroll base salary: "+money(row.before_data.base_salary_kobo)+" → "+money(row.after_data.base_salary_kobo)+" · "+pct;
   box.append(change);
  }
 });
}
async function init(){
 const auth=window.YemzyAuth;if(!auth){location.replace("login.html");return;}const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();const {data:businesses,error:e}=await supabase.rpc("get_my_businesses");if(e||!Array.isArray(businesses)||!businesses.length)throw new Error("Business access could not be confirmed.");
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 business=businesses.find(b=>b.business_id===saved)||businesses[0];if(scoped)localStorage.setItem(scoped,business.business_id);
 if(business.verification_status!=="verified"){const {data:testAccess,error:testAccessError}=await supabase.rpc("is_dev_payroll_workflow_test",{p_business_id:business.business_id});devWorkflowTest=!testAccessError&&testAccess===true;if(!devWorkflowTest){location.replace("dashboard.html#payroll-locked");return;}}
 isOwner=business.member_role==="owner";if(!isOwner){const rows=await rpc("get_my_business_permissions",{p_business_id:business.business_id});permissionKeys=new Set((rows||[]).map(x=>x.permission_key));if(!permissionKeys.has("payroll.view"))throw new Error("Your role does not include permission to view payroll details.");}const {data:entitlements,error:entitlementError}=await supabase.rpc("get_business_entitlements",{p_business_id:business.business_id});if(entitlementError||!entitlements?.features)throw new Error("Payroll plan permissions could not be loaded.");hasApprovalWorkflows=entitlements.features["payroll.approval_workflows"]?.enabled===true;
 
 runId=new URLSearchParams(location.search).get("run");if(!runId)throw new Error("No payroll record was selected.");
 await load();
 const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");
 btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});
 overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>error(e.message)),{once:true});else init().catch(e=>error(e.message));
})();