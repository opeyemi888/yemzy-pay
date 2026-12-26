(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,candidates=[],candidatePageData=null,eligibleEmployeeIds=[],eligibleCount=0,selectedSalaryTotal=0,busy=false,planCode="",draftMode="combined",selectedEmployeeIds=new Set(),candidatePage=0,candidatePageSize=100,candidateSearch="",candidateBranch="",candidateDepartment="",payrollAdjustments=new Map(),adjustmentWindowKey="";
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);
const todayISO=()=>{const d=new Date();return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");};
const addDays=(s,n)=>{const d=new Date(s+"T00:00:00");d.setDate(d.getDate()+n);return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");};
const dateLabel=s=>s?new Date(s+"T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"Not configured";
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
function createModernFilter(label,options,current,onChange){
 const wrap=document.createElement("div");wrap.className="payroll-filter";
 const trigger=document.createElement("button");trigger.type="button";trigger.className="payroll-filter-trigger";trigger.setAttribute("aria-haspopup","listbox");trigger.setAttribute("aria-expanded","false");
 const value=options.find(x=>String(x.value)===String(current))||options[0];
 trigger.innerHTML='<span class="payroll-filter-label">'+esc(label)+'</span><strong class="payroll-filter-value">'+esc(value?.label||"All")+'</strong><span class="payroll-filter-chevron" aria-hidden="true">⌄</span>';
 const menu=document.createElement("div");menu.className="payroll-filter-menu";menu.hidden=true;menu.setAttribute("role","listbox");menu.setAttribute("aria-label",label);
 options.forEach(option=>{
  const item=document.createElement("button");item.type="button";item.className="payroll-filter-option"+(String(option.value)===String(current)?" active":"");item.setAttribute("role","option");item.setAttribute("aria-selected",String(String(option.value)===String(current)));item.textContent=option.label;
  item.addEventListener("click",()=>{menu.hidden=true;trigger.setAttribute("aria-expanded","false");onChange(option.value);});
  menu.append(item);
 });
 trigger.addEventListener("click",()=>{const open=menu.hidden;document.querySelectorAll(".payroll-filter-menu").forEach(x=>{x.hidden=true;x.parentElement?.querySelector(".payroll-filter-trigger")?.setAttribute("aria-expanded","false");});menu.hidden=!open;trigger.setAttribute("aria-expanded",String(open));});
 wrap.append(trigger,menu);return wrap;
}
function error(m){$("scheduleError").textContent=m||"";}
function empty(title,description){$("scheduleGroups").innerHTML='<div class="schedule-empty"><h2>'+esc(title)+'</h2><p>'+esc(description)+'</p></div>';}
function scheduleText(e){if(e.pay_frequency==="custom")return "every "+String(e.custom_interval_value||1)+" "+String(e.custom_interval_unit||"interval");return String(e.pay_frequency||"pay").replaceAll("_"," ")+" schedule";}
function renderPlanNote(){const note=$("payrollPlanNote");if(!note)return;if(draftMode==="per_employee")note.textContent="Free creates a separate editable payroll draft for each employee. Create each employee's draft individually; no combined payroll draft is created.";else note.textContent="One combined editable payroll draft is prepared for all eligible active employees by default. You may deselect employees and provide one reason for the exclusions. Saved pay schedules and pay periods are preserved where configured. No money moves automatically.";}
function toKobo(v){const raw=String(v??"").trim();if(!/^\d+(?:\.\d{1,2})?$/.test(raw))throw new Error("Enter a valid amount with no more than two decimal places.");const [whole,fraction=""]=raw.split(".");const kobo=BigInt(whole)*100n+BigInt((fraction+"00").slice(0,2));if(kobo>BigInt(Number.MAX_SAFE_INTEGER))throw new Error("Amount is too large.");return Number(kobo);}
function creationKey(kind,scope){const storageKey="yemzy_payroll_create_key:"+business.business_id+":"+kind+":"+scope;let value=localStorage.getItem(storageKey);if(!value){value=(crypto.randomUUID?crypto.randomUUID():Date.now().toString(36)+Math.random().toString(36).slice(2))+Date.now().toString(36);localStorage.setItem(storageKey,value);}return {storageKey,value};}
function payValues(e){return payrollAdjustments.get(e.employee_id)||{base_salary_kobo:Number(e.salary_kobo||0),allowances_kobo:0,deductions_kobo:0,reason:null};}
function netFor(e){const v=payValues(e);return v.base_salary_kobo+v.allowances_kobo-v.deductions_kobo;}
function openPayEditor(e){
 let m=document.getElementById("payrollAdjustmentModal");
 if(!m){m=document.createElement("div");m.id="payrollAdjustmentModal";m.className="payroll-adjustment-backdrop";m.innerHTML='<section class="payroll-adjustment-dialog" role="dialog" aria-modal="true"><button type="button" class="payroll-adjustment-close" aria-label="Close">×</button><span class="eyebrow">PAYROLL PREPARATION</span><h2>Review employee pay</h2><p class="payroll-adjustment-person"></p><div class="payroll-adjustment-fields"><label>Fixed salary (₦)<input id="adjBase" type="number" min="0" step="0.01" inputmode="decimal"></label><label>Allowances (₦)<input id="adjAllow" type="number" min="0" step="0.01" inputmode="decimal"></label><label>Deductions (₦)<input id="adjDeduct" type="number" min="0" step="0.01" inputmode="decimal"></label></div><p class="payroll-adjustment-note">Changes apply to this payroll only. Your employee’s permanent compensation profile will not be changed.</p><div class="payroll-adjustment-totals"><div><span>Gross pay</span><strong id="adjGross">—</strong></div><div><span>Net pay</span><strong id="adjNet">—</strong></div></div><p class="payroll-adjustment-error" role="alert"></p><div class="payroll-adjustment-actions"><button type="button" class="secondary-button adjCancel">Cancel</button><button type="button" class="adjSave">Done</button></div></section>';document.body.append(m);
  const close=()=>m.hidden=true;m.querySelector(".payroll-adjustment-close").onclick=close;m.querySelector(".adjCancel").onclick=close;m.addEventListener("click",ev=>{if(ev.target===m)close();});
 }
 const v=payValues(e),b=m.querySelector("#adjBase"),a=m.querySelector("#adjAllow"),d=m.querySelector("#adjDeduct"),g=m.querySelector("#adjGross"),n=m.querySelector("#adjNet"),err=m.querySelector(".payroll-adjustment-error");
 m.querySelector(".payroll-adjustment-person").textContent=e.full_name+" · "+(e.job_title||"Employee")+(e.department_name?" · "+e.department_name:"");
 b.value=(v.base_salary_kobo/100).toFixed(2);a.value=(v.allowances_kobo/100).toFixed(2);d.value=(v.deductions_kobo/100).toFixed(2);err.textContent="";
 const preview=()=>{try{const x=toKobo(b.value),y=toKobo(a.value),z=toKobo(d.value);g.textContent=money(x+y);n.textContent=money(x+y-z);}catch(_){g.textContent=n.textContent="—";}};
 [b,a,d].forEach(x=>x.oninput=preview);preview();
 m.querySelector(".adjSave").onclick=()=>{try{const next={base_salary_kobo:toKobo(b.value),allowances_kobo:toKobo(a.value),deductions_kobo:toKobo(d.value),reason:null,original_salary_kobo:Number(e.salary_kobo||0)};if(next.deductions_kobo>next.base_salary_kobo+next.allowances_kobo)throw new Error("Deductions cannot exceed gross pay.");const old=Number(e.salary_kobo||0),pct=old===0?(next.base_salary_kobo?100:0):Math.abs(next.base_salary_kobo-old)/old*100;if(pct>=20){const reason=prompt("A 20% or greater fixed-salary adjustment needs a reason (at least 10 characters).");if(reason===null)return;if(reason.trim().length<10)throw new Error("Enter a reason of at least 10 characters.");next.reason=reason.trim();}const before=netFor(e);payrollAdjustments.set(e.employee_id,next);const after=netFor(e);if(selectedEmployeeIds.has(e.employee_id))selectedSalaryTotal+=after-before;const row=Array.from(document.querySelectorAll(".schedule-employee")).find(x=>x.querySelector(".schedule-view-employee")?.dataset.employeeId===e.employee_id);if(row){row.querySelector(".schedule-amount").textContent=money(after);row.querySelector(".schedule-view-employee").textContent="Edit pay";row.dataset.adjustmentSaved="true";}updateTotal();m.hidden=true;row?.scrollIntoView({behavior:"smooth",block:"nearest"});}catch(ex){err.textContent=ex.message||"Could not save the adjustment.";}};m.hidden=false;
}
function createEmployeeRow(e,individual){
 const row=document.createElement("article");row.className="schedule-employee"+(individual?" schedule-individual-row":" schedule-select-row");
 let check=null;
 if(!individual){
  const selection=document.createElement("div");selection.className="schedule-employee-selection";
  check=document.createElement("input");check.type="checkbox";check.checked=selectedEmployeeIds.has(e.employee_id);check.disabled=!!e.already_in_open_payroll;check.dataset.employeeId=e.employee_id;check.setAttribute("aria-label","Select "+e.full_name+" for this payroll");
  check.addEventListener("change",()=>{const amount=netFor(e);if(check.checked){if(!selectedEmployeeIds.has(e.employee_id)){selectedEmployeeIds.add(e.employee_id);selectedSalaryTotal+=amount;}}else if(selectedEmployeeIds.delete(e.employee_id)){selectedSalaryTotal=Math.max(0,selectedSalaryTotal-amount);}updateTotal();});
  selection.append(check);row.append(selection);
 }
 const info=document.createElement("div");info.className="schedule-employee-info";const period=dateLabel(e.suggested_period_start)+" – "+dateLabel(e.suggested_period_end);
 const open=document.createElement("a");open.className="schedule-employee-open";open.href="employee-profile.html?id="+encodeURIComponent(e.employee_id)+"&returnTo=payroll";open.textContent=e.full_name;
 const meta=document.createElement("small");meta.textContent=(e.schedule_configured?scheduleText(e):"Pay schedule not configured")+" · "+period+" · "+(e.suggested_payday_date?"Payday "+dateLabel(e.suggested_payday_date):"Payday not set");
 info.append(open,meta);
 if(e.already_in_open_payroll){const warning=document.createElement("small");warning.className="schedule-warning";warning.textContent="Already included in an open payroll — finish or cancel that draft first.";info.append(warning);}
 const amount=document.createElement("strong");amount.className="schedule-amount";amount.textContent=money(netFor(e));
 row.append(info,amount);
 if(individual){const create=document.createElement("button");create.type="button";create.className="schedule-individual-button";create.textContent=e.already_in_open_payroll?"Draft already exists":"Create individual draft";create.disabled=!!e.already_in_open_payroll;create.addEventListener("click",()=>createIndividualDraft(e,create));row.append(create);}
 else {const view=document.createElement("button");view.type="button";view.className="schedule-view-employee";view.dataset.employeeId=e.employee_id;view.textContent=e.already_in_open_payroll?"In existing draft":(payrollAdjustments.has(e.employee_id)?"Edit pay":"Adjust pay");view.disabled=!!e.already_in_open_payroll;if(!e.already_in_open_payroll)view.onclick=()=>openPayEditor(e);row.append(view);}
 return row;
}
function selectedIds(){return Array.from(selectedEmployeeIds);}
function updateTotal(){
 const excluded=Math.max(0,eligibleCount-selectedEmployeeIds.size);
 const total=$("selectionTotal");if(!total)return;
 total.innerHTML="Estimated net payroll<strong>"+selectedEmployeeIds.size+" of "+eligibleCount+" eligible · "+esc(money(selectedSalaryTotal))+"</strong>"+(excluded?"<small>"+excluded+" excluded · reason required</small>":"");
 const create=$("createCombinedPayroll");if(create)create.disabled=selectedEmployeeIds.size===0;
}
function render(){
 const root=$("scheduleGroups");root.replaceChildren();
 if(!candidatePageData){empty("Loading active employees","Checking the payroll rules for this subscription.");return;}
 const rows=Array.isArray(candidatePageData.rows)?candidatePageData.rows:[];
 const totalCount=Number(candidatePageData.total_count||0);
 const pageCount=Math.max(1,Math.ceil(totalCount/candidatePageSize));
 candidatePage=Math.min(candidatePage,pageCount-1);
 if(totalCount===0&&!candidateSearch&&!candidateBranch&&!candidateDepartment){empty("No active employees","Add an active employee before preparing payroll.");return;}
 const card=document.createElement("section");card.className="schedule-group";
 const head=document.createElement("div");head.className="schedule-group-head";const title=document.createElement("div");
 title.innerHTML=draftMode==="per_employee"?"<h2>Individual employee drafts</h2><p>Each employee receives a separate payroll draft.</p>":"<h2>One combined payroll draft</h2><p>All eligible employees are selected by default. Your selection is preserved while you search and move between pages.</p>";
 const count=document.createElement("span");count.className="schedule-tag ready";count.textContent=eligibleCount+" eligible"+(totalCount>eligibleCount?" · "+(totalCount-eligibleCount)+" already in open drafts":"");head.append(title,count);card.append(head);
 const hint=document.createElement("p");hint.className="schedule-period";hint.textContent=draftMode==="per_employee"?"Create a separate draft for each employee. An employee already included in an open draft cannot receive another overlapping draft.":"Search and filter by employee, branch or department. All eligible employees start selected; deselections are recorded with one shared reason.";card.append(hint);
 if(draftMode==="combined"){
  const filters=document.createElement("div");filters.className="schedule-period";filters.style.display="grid";filters.style.gridTemplateColumns="repeat(auto-fit,minmax(180px,1fr))";filters.style.gap="8px";
  const search=document.createElement("input");search.type="search";search.placeholder="Search name, email or phone";search.value=candidateSearch;search.setAttribute("aria-label","Search employees");
  const searchButton=document.createElement("button");searchButton.type="button";searchButton.className="secondary-button";searchButton.textContent="Search";
  const applySearch=()=>{candidateSearch=search.value.trim();loadCandidatePage(0).catch(e=>error(e.message||"Could not search employees."));};
  searchButton.addEventListener("click",applySearch);search.addEventListener("keydown",e=>{if(e.key==="Enter"){e.preventDefault();applySearch();}});
  const branch=createModernFilter("Branch",[{value:"",label:"All branches"},...(candidatePageData.branch_options||[]).map(x=>({value:x.id,label:x.name}))],candidateBranch,value=>{candidateBranch=value;loadCandidatePage(0).catch(e=>error(e.message||"Could not filter by branch."));});
  const dept=createModernFilter("Department",[{value:"",label:"All departments"},...(candidatePageData.department_options||[]).map(x=>({value:x.id,label:x.name}))],candidateDepartment,value=>{candidateDepartment=value;loadCandidatePage(0).catch(e=>error(e.message||"Could not filter by department."));});
  filters.append(search,searchButton,branch,dept);card.append(filters);
 }
 if(!rows.length){const noRows=document.createElement("p");noRows.className="schedule-empty";noRows.textContent="No employees match these filters.";card.append(noRows);}
 rows.forEach(e=>card.append(createEmployeeRow(e,draftMode==="per_employee")));
 const pager=document.createElement("div");pager.className="schedule-period";pager.style.display="flex";pager.style.alignItems="center";pager.style.justifyContent="space-between";pager.style.gap="8px";
 const prev=document.createElement("button");prev.type="button";prev.className="secondary-button";prev.textContent="Previous";prev.disabled=candidatePage===0;prev.addEventListener("click",()=>loadCandidatePage(candidatePage-1).catch(e=>error(e.message||"Could not load previous employee page.")));
 const pageLabel=document.createElement("span");pageLabel.textContent=totalCount?"Showing "+(candidatePage*candidatePageSize+1)+"–"+Math.min((candidatePage+1)*candidatePageSize,totalCount)+" of "+totalCount:"No matching employees";
 const next=document.createElement("button");next.type="button";next.className="secondary-button";next.textContent="Next";next.disabled=candidatePage>=pageCount-1;next.addEventListener("click",()=>loadCandidatePage(candidatePage+1).catch(e=>error(e.message||"Could not load next employee page.")));
 pager.append(prev,pageLabel,next);card.append(pager);
 if(draftMode==="combined"){
  const foot=document.createElement("div");foot.className="schedule-group-foot";const total=document.createElement("div");total.className="schedule-total";total.id="selectionTotal";
  const create=document.createElement("button");create.id="createCombinedPayroll";create.type="button";create.textContent="Create combined payroll draft";create.disabled=selectedEmployeeIds.size===0;create.addEventListener("click",()=>createDraft(create));
  foot.append(total,create);card.append(foot);root.append(card);updateTotal();
 }else root.append(card);
}
async function loadCandidatePage(page){
 const start=$("payrollWindowStart").value,end=$("payrollWindowEnd").value;
 const {data,error:e}=await supabase.rpc("get_unified_payroll_candidates_page",{
  p_business_id:business.business_id,p_window_start:start,p_window_end:end,
  p_page:page,p_page_size:candidatePageSize,p_search:candidateSearch||null,
  p_branch_id:candidateBranch||null,p_department_id:candidateDepartment||null
 });
 if(e)throw e;
 candidatePageData=data||{rows:[],total_count:0,eligible_count:0,branch_options:[],department_options:[]};
 candidates=Array.isArray(candidatePageData.rows)?candidatePageData.rows:[];
 candidatePage=page;render();updateTotal();
}
async function createIndividualDraft(employee,button){
 if(busy)return;const start=employee.suggested_period_start||$("payrollWindowStart").value,end=employee.suggested_period_end||$("payrollWindowEnd").value;if(!start||!end||end<start){error("Choose a valid payroll review window.");return;}
 busy=true;button.disabled=true;button.textContent="Creating individual draft…";error("");
 try{const request=creationKey(employee.schedule_configured?"scheduled":"individual",employee.employee_id+":"+start+":"+end);let rpc,payload;if(employee.schedule_configured){rpc="create_scheduled_payroll_draft_idempotent";payload={p_business_id:business.business_id,p_employee_ids:[employee.employee_id],p_period_start:start,p_period_end:end,p_pay_frequency:employee.pay_frequency,p_custom_interval_value:employee.pay_frequency==="custom"?employee.custom_interval_value:null,p_custom_interval_unit:employee.pay_frequency==="custom"?employee.custom_interval_unit:null,p_idempotency_key:request.value};}else{rpc="create_payroll_draft_idempotent";payload={p_business_id:business.business_id,p_period_start:start,p_period_end:end,p_pay_frequency:employee.pay_frequency,p_custom_interval_value:employee.pay_frequency==="custom"?employee.custom_interval_value:null,p_custom_interval_unit:employee.pay_frequency==="custom"?employee.custom_interval_unit:null,p_employee_ids:[employee.employee_id],p_idempotency_key:request.value};}const {data,error:e}=await supabase.rpc(rpc,payload);if(e)throw e;if(!data)throw new Error("The individual payroll draft was not created.");localStorage.removeItem(request.storageKey);location.href="payroll-detail.html?run="+encodeURIComponent(data);}
 catch(e){error(e.message||"Could not create the individual payroll draft.");busy=false;button.disabled=!!employee.already_in_open_payroll;button.textContent="Create individual draft";}
}
async function createDraft(button){
 if(busy)return;
 const ids=selectedIds();
 if(!ids.length){error("Select at least one eligible employee.");return;}
 const selected=new Set(ids);
 const excluded=eligibleEmployeeIds.filter(id=>!selected.has(id));
 let reason=null;
 if(excluded.length){
  reason=window.prompt("You are excluding "+excluded.length+" eligible employee(s) from this payroll. Enter one reason that applies to all of them (at least 10 characters).");
  if(reason===null)return;
  reason=reason.trim();
  if(reason.length<10){error("The exclusion reason must contain at least 10 characters.");return;}
 }
 const start=$("payrollWindowStart").value,end=$("payrollWindowEnd").value;
 if(!start||!end||end<start){error("Choose a valid payroll review window.");return;}
 busy=true;button.disabled=true;button.textContent="Creating combined draft…";error("");
 try{
  const request=creationKey("combined",start+":"+end);
  const {data,error:e}=await supabase.rpc("create_unified_payroll_draft_with_selection_idempotent",{
   p_business_id:business.business_id,
   p_window_start:start,
   p_window_end:end,
   p_employee_ids:ids,
   p_excluded_employee_ids:excluded,
   p_exclusion_reason:reason,
   p_item_adjustments:Object.fromEntries(ids.filter(id=>payrollAdjustments.has(id)).map(id=>{const v=payrollAdjustments.get(id);return [id,{base_salary_kobo:v.base_salary_kobo,allowances_kobo:v.allowances_kobo,deductions_kobo:v.deductions_kobo,reason:v.reason}];})),
   p_idempotency_key:request.value
  });
  if(e)throw e;
  if(!data)throw new Error("The combined payroll draft was not created.");
  localStorage.removeItem(request.storageKey);
  location.href="payroll-detail.html?run="+encodeURIComponent(data);
 }catch(e){
  error(e.message||"Could not create the combined payroll draft.");
  busy=false;button.disabled=selectedEmployeeIds.size===0;
  button.textContent="Create combined payroll draft";
 }
}
async function loadCandidates(){
 const start=$("payrollWindowStart").value,end=$("payrollWindowEnd").value;
 if(!start||!end||end<start){error("Choose a valid payroll review window.");return;}
 $("scheduleGroups").innerHTML='<div class="schedule-empty"><h2>Loading active employees…</h2><p>Checking the payroll rules for this subscription.</p></div>';
 const [summaryResult,pageResult]=await Promise.all([
  supabase.rpc("get_unified_payroll_candidate_summary",{p_business_id:business.business_id,p_window_start:start,p_window_end:end}),
  supabase.rpc("get_unified_payroll_candidates_page",{p_business_id:business.business_id,p_window_start:start,p_window_end:end,p_page:0,p_page_size:candidatePageSize,p_search:null,p_branch_id:null,p_department_id:null})
 ]);
 if(summaryResult.error)throw summaryResult.error;
 if(pageResult.error)throw pageResult.error;
 const summary=summaryResult.data||{};
 eligibleEmployeeIds=Array.isArray(summary.eligible_employee_ids)?summary.eligible_employee_ids:[];
 eligibleCount=Number(summary.eligible_count||0);
 selectedSalaryTotal=Number(summary.eligible_salary_total_kobo||0);
 const windowKey=start+"|"+end;if(adjustmentWindowKey&&adjustmentWindowKey!==windowKey)payrollAdjustments.clear();adjustmentWindowKey=windowKey;
 selectedSalaryTotal+=eligibleEmployeeIds.reduce((sum,id)=>{const v=payrollAdjustments.get(id);return sum+(v?(v.base_salary_kobo+v.allowances_kobo-v.deductions_kobo-Number(v.original_salary_kobo||0)):0);},0);
 selectedEmployeeIds=new Set(eligibleEmployeeIds);
 candidatePageData=pageResult.data||{rows:[],total_count:0,eligible_count:0,branch_options:[],department_options:[]};
 candidates=Array.isArray(candidatePageData.rows)?candidatePageData.rows:[];
 candidatePage=0;candidateSearch="";candidateBranch="";candidateDepartment="";
 render();updateTotal();
}
async function init(){
 const auth=window.YemzyAuth;if(!auth){error("Authentication is unavailable. Reload the page.");return;}const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();const {data:businesses,error:e}=await supabase.rpc("get_my_businesses");if(e)throw e;if(!Array.isArray(businesses)||!businesses.length)throw new Error("No business is linked to this account. Register a business first.");
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);business=businesses.find(b=>b.business_id===saved)||businesses[0];if(scoped)localStorage.setItem(scoped,business.business_id);if(business.member_role!=="owner"){const {data:permissionRows,error:permissionError}=await supabase.rpc("get_my_business_permissions",{p_business_id:business.business_id});if(permissionError)throw permissionError;const keys=new Set((permissionRows||[]).map(x=>x.permission_key));if(!keys.has("payroll.prepare")||!keys.has("salary.view"))throw new Error("Payroll preparation requires both payroll preparation and salary-view permissions.");}
 const {data:entitlements,error:planError}=await supabase.rpc("get_business_entitlements",{p_business_id:business.business_id});if(planError||!entitlements?.features)throw new Error("The subscription payroll rules could not be loaded. Please retry.");planCode=String(entitlements.plan_code||"");draftMode=entitlements.features["payroll.bulk_workspace"]?.config?.draft_mode||"";if(!["per_employee","combined"].includes(draftMode))throw new Error("This subscription has an invalid payroll draft configuration.");renderPlanNote();
 if(business.verification_status!=="verified"){let testAccess=false;try{const result=await supabase.rpc("is_dev_payroll_workflow_test",{p_business_id:business.business_id});testAccess=!result.error&&result.data===true;}catch(e){console.warn("Development payroll test access check unavailable; denying Payroll access.",e);}if(!testAccess){location.replace("dashboard.html#payroll-locked");return;}const banner=$("previewBanner");if(banner){banner.hidden=false;const strong=banner.querySelector("strong"),span=banner.querySelector("span");if(strong)strong.textContent="Development workflow test";if(span)span.textContent="This single Development test workspace can exercise payroll submission and owner approval. Business verification remains pending; no real payment is made.";}}
 const start=todayISO();$("payrollWindowStart").value=start;$("payrollWindowEnd").value=addDays(start,60);$("reloadCandidates").addEventListener("click",()=>loadCandidates().catch(e=>error(e.message)));$("scheduleGroups").addEventListener("change",e=>{if(e.target.matches('input[type="checkbox"]'))updateTotal();});await loadCandidates();
 const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>error(e.message)),{once:true});else init().catch(e=>error(e.message));
})();