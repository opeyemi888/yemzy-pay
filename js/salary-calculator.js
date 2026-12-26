(function(){
"use strict";
const $=id=>document.getElementById(id);
const PAGE_SIZE=50,KEY="yemzy_pay_selected_business_id";
let db=null,business=null,session=null,permissions=new Set(),employees=[],page=0,total=0,branches=[],departments=[],selected=null,pendingResult=null,drafts=[],pendingApplyCalculation=null;
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",minimumFractionDigits:2,maximumFractionDigits:2}).format(Number(k||0)/100);
function toast(s){const t=$("noticeToast");t.textContent=s;t.classList.add("show");setTimeout(()=>t.classList.remove("show"),3600);}
function dateLocal(d){return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");}
function parseDate(s){if(!/^\d{4}-\d{2}-\d{2}$/.test(String(s||"")))return null;const d=new Date(s+"T00:00:00");return Number.isNaN(d.getTime())||dateLocal(d)!==s?null:d;}
function datesBetween(a,b,days,excluded){const out=[];const set=new Set(days||[]);for(let d=new Date(a+"T00:00:00");d<=new Date(b+"T00:00:00");d.setDate(d.getDate()+1)){const weekday=d.getDay()===0?7:d.getDay();const key=dateLocal(d);if(set.has(weekday)&&!excluded.has(key))out.push(key);}return out;}
function parseDateList(text){const values=String(text||"").split(/[\s,;]+/).map(x=>x.trim()).filter(Boolean);const set=new Set();for(const v of values){if(!parseDate(v))throw new Error("Use valid dates in YYYY-MM-DD format.");set.add(v);}return set;}
function parseNaira(text){const s=String(text||"").trim().replace(/,/g,"");if(!/^\d+(?:\.\d{1,2})?$/.test(s))throw new Error("Enter a valid amount in naira, with up to 2 decimal places.");const [whole,frac=""]=s.split(".");const k=BigInt(whole)*100n+BigInt((frac+"00").slice(0,2));if(k>9007199254740991n)throw new Error("Amount is above the supported limit.");return Number(k);}
function roundDiv(n,d){if(d<=0n)throw new Error("There are no scheduled working days in this period.");return (n+d/2n)/d;}
function formatDays(arr){return (arr||[]).map(n=>({1:"Mon",2:"Tue",3:"Wed",4:"Thu",5:"Fri",6:"Sat",7:"Sun"}[Number(n)])).filter(Boolean).join(", ")||"Not configured";}
async function init(){
 if(!window.YemzyAuth){location.replace("login.html");return;}
 session=await window.YemzyAuth.requireAuth();if(!session)return;db=window.YemzyAuth.getSupabaseClient();
 const {data:businesses,error}=await db.rpc("get_my_businesses");if(error)throw error;
 const list=Array.isArray(businesses)?businesses:[];if(!list.length){location.replace("dashboard.html");return;}
 const scoped=KEY+":"+session.user.id;const saved=localStorage.getItem(scoped)||localStorage.getItem(KEY);
 business=list.find(x=>x.business_id===saved)||list[0];localStorage.setItem(scoped,business.business_id);localStorage.setItem(KEY,business.business_id);
 if(business.member_role!=="owner"){const r=await db.rpc("get_my_business_permissions",{p_business_id:business.business_id});if(r.error)throw r.error;permissions=new Set((r.data||[]).map(x=>x.permission_key));if((!permissions.has("payroll.view")&&!permissions.has("payroll.prepare"))||!permissions.has("salary.view")){document.querySelector(".salary-calc-content").innerHTML='<div class="calc-empty">Your role needs Payroll view or Payroll prepare, plus Salary view, to use the Salary Calculator.</div>';return;}}
 bind();setDefaultPeriod();await loadEmployees();await loadHistory();
}
function bind(){
 const sidebar=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),menu=$("mobileMenuButton");
 menu.addEventListener("click",()=>{sidebar.classList.toggle("open");overlay.hidden=!sidebar.classList.contains("open");menu.setAttribute("aria-expanded",String(sidebar.classList.contains("open")));});
 overlay.addEventListener("click",()=>{sidebar.classList.remove("open");overlay.hidden=true;menu.setAttribute("aria-expanded","false");});
 $("employeeSearch").addEventListener("input",debounce(()=>{page=0;loadEmployees();},280));
 $("branchFilter").addEventListener("change",()=>{page=0;loadEmployees();});
 $("departmentFilter").addEventListener("change",()=>{page=0;loadEmployees();});
 $("previousPage").addEventListener("click",()=>{if(page>0){page--;loadEmployees();}});
 $("nextPage").addEventListener("click",()=>{if((page+1)*PAGE_SIZE<total){page++;loadEmployees();}});
 $("changeEmployee").addEventListener("click",()=>{$("calculatorWorkspace").hidden=true;selected=null;pendingResult=null;});
 $("calculationType").addEventListener("change",updateScenario);
 $("prorationForm").addEventListener("submit",calculate);
 $("saveCalculation").addEventListener("click",saveCalculation);
 $("discardCalculation").addEventListener("click",()=>{$("calculationResult").hidden=true;pendingResult=null;});
 $("refreshHistory").addEventListener("click",loadHistory);$("cancelDraftApply").addEventListener("click",()=>{$("applyDraftDialog").close();pendingApplyCalculation=null;});$("confirmDraftApply").addEventListener("click",confirmApplyCalculation);
}
function debounce(fn,ms){let t;return()=>{clearTimeout(t);t=setTimeout(fn,ms);};}
function setDefaultPeriod(){const now=new Date();$("periodStart").value=dateLocal(new Date(now.getFullYear(),now.getMonth(),1));$("periodEnd").value=dateLocal(new Date(now.getFullYear(),now.getMonth()+1,0));}
async function loadEmployees(){
 $("employeeList").innerHTML='<div class="calc-loading">Loading employees…</div>';
 const {data,error}=await db.rpc("list_salary_proration_employees",{p_business_id:business.business_id,p_page:page,p_page_size:PAGE_SIZE,p_search:$("employeeSearch").value.trim()||null,p_branch_id:$("branchFilter").value||null,p_department_id:$("departmentFilter").value||null});
 if(error){$("employeeList").innerHTML='<div class="calc-empty">Could not load employees. '+esc(error.message)+'</div>';return;}
 const rows=data?.rows||[];employees=rows;total=Number(data?.total_count||0);
 if(page===0){branches=data?.branch_options||[];departments=data?.department_options||[];populateFilter($("branchFilter"),branches,"All accessible branches");populateFilter($("departmentFilter"),departments,"All accessible departments");}
 $("employeeCount").textContent=total.toLocaleString("en-NG")+" employees";$("pageLabel").textContent="Page "+(page+1)+" of "+Math.max(1,Math.ceil(total/PAGE_SIZE));
 $("previousPage").disabled=page===0;$("nextPage").disabled=(page+1)*PAGE_SIZE>=total;
 if(!rows.length){$("employeeList").innerHTML='<div class="calc-empty">'+(total?"No employees on this page.":"No active employees are available in your accessible payroll areas.")+'</div>';return;}
 $("employeeList").innerHTML=rows.map(e=>'<article class="calc-employee-card"><span class="calc-employee-avatar">'+esc((e.full_name||"E").split(/\s+/).slice(0,2).map(x=>x[0]||"").join("").toUpperCase())+'</span><div class="calc-employee-info"><strong>'+esc(e.full_name)+'</strong><small>'+esc(e.job_title||"No job title")+' · '+esc(e.department||"Unassigned department")+' · '+esc(e.branch_name||"Unassigned branch")+'</small></div><button type="button" data-employee="'+esc(e.id)+'">Select</button></article>').join("");
 $("employeeList").querySelectorAll("[data-employee]").forEach(btn=>btn.addEventListener("click",()=>selectEmployee(employees.find(e=>e.id===btn.dataset.employee))));
}
function populateFilter(select,rows,label){const previous=select.value;select.replaceChildren(new Option(label,""));rows.forEach(x=>select.add(new Option(x.name,x.id)));if(rows.some(x=>x.id===previous))select.value=previous;}
function selectEmployee(e){if(!e)return;selected=e;pendingResult=null;$("saveCalculation").disabled=false;$("saveCalculation").textContent="Save calculation";$("selectedEmployeeName").textContent=e.full_name;$("selectedEmployeeMeta").textContent=[e.job_title,e.department,e.branch_name].filter(Boolean).join(" · ");$("fixedSalaryValue").textContent=money(e.salary_kobo);$("payFrequencyValue").textContent=e.pay_frequency||"Unavailable";$("workingDaysValue").textContent=formatDays(e.working_days);$("effectiveDate").value=e.start_date||$("periodStart").value;$("calculatorWorkspace").hidden=false;$("calculationResult").hidden=true;$("saveMessage").textContent="";updateScenario();$("calculatorWorkspace").scrollIntoView({behavior:"smooth",block:"start"});}
function updateScenario(){const type=$("calculationType").value;if(selected){if(type==="joining_mid_period")$("effectiveDate").value=selected.start_date||$("periodStart").value;else if(type==="leaving_mid_period")$("effectiveDate").value=$("periodEnd").value;else if(type==="half_day"){const h=new Set();const first=datesBetween($("periodStart").value,$("periodEnd").value,selected.working_days||[],h)[0];$("effectiveDate").value=first||"";}else if(type==="salary_change")$("effectiveDate").value="";}$("effectiveDateField").hidden=!(type==="joining_mid_period"||type==="leaving_mid_period"||type==="half_day"||type==="salary_change");$("previousSalaryField").hidden=type!=="salary_change";$("unpaidDatesField").hidden=type!=="unpaid_absence";const hints={joining_mid_period:"Enter the employee's first eligible working date. Their registered start date is prefilled.",leaving_mid_period:"Enter the employee's last eligible working date.",unpaid_absence:"Enter each unpaid absence date. Only scheduled working days inside the payroll period are deducted.",half_day:"Choose the scheduled working day on which the employee worked only half a day.",salary_change:"Enter the date the new registered salary took effect and the previous salary amount. The current Fixed Salary is used from that date onward."};$("scenarioHint").textContent=hints[type];}
function calculate(event){
 event.preventDefault();$("calculationError").textContent="";if(!selected)return;
 try{
  const start=$("periodStart").value,end=$("periodEnd").value;if(!parseDate(start)||!parseDate(end)||end<start)throw new Error("Choose a valid payroll period.");const span=Math.round((new Date(end+"T00:00:00")-new Date(start+"T00:00:00"))/86400000)+1;const frequency=String(selected.pay_frequency||"").toLowerCase();if(frequency==="custom")throw new Error("Custom pay schedules need their own interval rules. This first calculator release supports daily, weekly, monthly and quarterly schedules.");if(frequency==="daily"&&span!==1)throw new Error("For a daily-paid employee, select exactly one calendar day.");if(frequency==="weekly"&&span!==7)throw new Error("For a weekly-paid employee, select the exact 7-day pay period.");if(frequency==="monthly"&&(span<28||span>31))throw new Error("For a monthly-paid employee, select the full monthly pay period (28–31 calendar days).");if(frequency==="quarterly"&&(span<89||span>92))throw new Error("For a quarterly-paid employee, select the full quarterly pay period (89–92 calendar days).");
  if(!selected.pay_schedule_configured||!Array.isArray(selected.working_days)||!selected.working_days.length)throw new Error("This employee has no confirmed working-day schedule. Set their working days in Employee Pay Settings before calculating.");
  const holidays=parseDateList($("holidayDates").value);const scheduled=datesBetween(start,end,selected.working_days,holidays);if(!scheduled.length)throw new Error("There are no scheduled working days in this period after excluding holidays.");
  const type=$("calculationType").value;let eligible=scheduled.length,numerator=0n,denominator=BigInt(scheduled.length),details={},inputs={holidays:[...holidays]};
  const salary=BigInt(selected.salary_kobo);
  if(type==="joining_mid_period"||type==="leaving_mid_period"){
   const effective=$("effectiveDate").value;if(!parseDate(effective))throw new Error("Enter a valid effective date.");
   const eligibleDays=scheduled.filter(d=>type==="joining_mid_period"?d>=effective:d<=effective);
   eligible=eligibleDays.length;numerator=salary*BigInt(eligible);details={scheduled_workdays:scheduled.length,eligible_workdays:eligible,excluded_workdays:scheduled.length-eligible,effective_date:effective};inputs.effective_date=effective;
  }else if(type==="unpaid_absence"){
   const absent=parseDateList($("unpaidDates").value);const outside=[...absent].filter(d=>d<start||d>end);if(outside.length)throw new Error("All unpaid absence dates must fall inside the selected payroll period.");
   const counted=scheduled.filter(d=>absent.has(d));eligible=scheduled.length-counted.length;numerator=salary*BigInt(eligible);details={scheduled_workdays:scheduled.length,unpaid_workdays:counted.length,eligible_workdays:eligible,unpaid_dates:counted};inputs.unpaid_dates=[...absent];
  }else if(type==="half_day"){
   const effective=$("effectiveDate").value;if(!parseDate(effective)||!scheduled.includes(effective))throw new Error("Choose a scheduled working day inside the period for the half-day absence.");
   const units=BigInt(scheduled.length*2-1);numerator=salary*units;denominator=BigInt(scheduled.length*2);eligible=scheduled.length-0.5;details={scheduled_workdays:scheduled.length,half_day_date:effective,eligible_workday_equivalents:eligible};inputs.effective_date=effective;
  }else if(type==="salary_change"){
   const effective=$("effectiveDate").value;if(!parseDate(effective))throw new Error("Enter a valid salary-change effective date.");
   const oldSalary=BigInt(parseNaira($("previousSalary").value));const before=scheduled.filter(d=>d<effective).length;const after=scheduled.length-before;
   numerator=oldSalary*BigInt(before)+salary*BigInt(after);details={scheduled_workdays:scheduled.length,previous_salary_kobo:Number(oldSalary),current_fixed_salary_kobo:selected.salary_kobo,previous_salary_days:before,current_salary_days:after,effective_date:effective};inputs.effective_date=effective;inputs.previous_salary_kobo=Number(oldSalary);
  }
  const result=roundDiv(numerator,denominator);if(result>9007199254740991n)throw new Error("Calculated amount exceeds the supported safe amount range.");
  pendingResult={business_id:business.business_id,employee_id:selected.id,calculation_type:type,period_start:start,period_end:end,inputs,result_details:{...details,holidays:[...holidays],method:"scheduled_working_days"},result_salary_kobo:Number(result)};
  $("saveCalculation").disabled=false;$("saveCalculation").textContent="Save calculation";
  $("resultAmount").textContent=money(Number(result));$("resultSubtitle").textContent=selected.full_name+" · "+start+" to "+end;
  $("resultBreakdown").innerHTML='<div><span>Scheduled working days</span><strong>'+scheduled.length+'</strong></div><div><span>Eligible day equivalents</span><strong>'+eligible+'</strong></div><div><span>Calculation method</span><strong>Scheduled days</strong></div>';
  $("calculationResult").hidden=false;$("saveMessage").textContent="";$("calculationResult").scrollIntoView({behavior:"smooth",block:"nearest"});
 }catch(e){$("calculationError").textContent=e.message||"Could not calculate this salary.";}
}
async function saveCalculation(){
 if(!pendingResult)return;$("saveCalculation").disabled=true;$("saveMessage").textContent="Saving calculation…";
 try{const {data,error}=await db.rpc("save_salary_proration_calculation",{p_business_id:business.business_id,p_employee_id:pendingResult.employee_id,p_calculation_type:pendingResult.calculation_type,p_period_start:pendingResult.period_start,p_period_end:pendingResult.period_end,p_inputs:pendingResult.inputs,p_result_details:pendingResult.result_details,p_result_salary_kobo:pendingResult.result_salary_kobo});if(error)throw error;$("saveMessage").textContent="Saved to calculation history. Your employee's Fixed Salary was not changed.";$("saveCalculation").textContent="Saved";$("saveCalculation").disabled=true;pendingResult.id=data;await loadHistory();toast("Salary calculation saved.");}
 catch(e){$("saveMessage").textContent=e.message||"Could not save this calculation.";$("saveCalculation").disabled=false;}
}
async function loadHistory(){
 $("historyList").innerHTML='<div class="calc-loading">Loading saved calculations…</div>';
 const {data,error}=await db.rpc("get_salary_proration_history",{p_business_id:business.business_id,p_limit:30,p_offset:0});
 if(error){$("historyList").innerHTML='<div class="calc-empty">Could not load calculation history.</div>';return;}
 const rows=data?.rows||[];if(!rows.length){$("historyList").innerHTML='<div class="calc-empty">No saved calculations yet. Your completed calculations will appear here.</div>';return;}
 $("historyList").innerHTML=rows.map(x=>'<article class="calc-history-row"><div class="calc-history-main"><strong>'+esc(x.employee_name_snapshot)+' · '+esc(labelType(x.calculation_type))+'</strong><small>'+esc(x.period_start)+' to '+esc(x.period_end)+' · '+esc(new Date(x.created_at).toLocaleString("en-NG"))+' · '+Number(x.applied_count||0)+' application(s)</small></div><span class="calc-history-amount">'+money(x.result_salary_kobo)+'</span><button type="button" data-apply="'+esc(x.id)+'">Apply to draft</button></article>').join("");
 const canApply=business.member_role==="owner"||permissions.has("payroll.edit_amounts");$("historyList").querySelectorAll("[data-apply]").forEach(btn=>{if(!canApply){btn.remove();return;}btn.addEventListener("click",()=>applyCalculation(rows.find(x=>x.id===btn.dataset.apply)));});
}
function labelType(t){return ({joining_mid_period:"Joined mid-period",leaving_mid_period:"Left mid-period",unpaid_absence:"Unpaid absence",half_day:"Half-day absence",salary_change:"Salary changed mid-period"})[t]||t;}
async function applyCalculation(calc){
 try{
  const {data,error}=await db.rpc("list_salary_proration_drafts",{p_business_id:business.business_id,p_limit:100});if(error)throw error;
  drafts=(Array.isArray(data)?data:[]).filter(r=>r.status==="draft"&&r.period_start===calc.period_start&&r.period_end===calc.period_end);
  if(!drafts.length){toast("No editable payroll draft matches this calculation period. Create or open a draft for the same period first.");return;}
  pendingApplyCalculation=calc;
  const picker=$("draftPicker");picker.replaceChildren();
  drafts.forEach((d,i)=>picker.add(new Option(d.period_start+" – "+d.period_end+" · "+d.pay_frequency+" · Draft "+(i+1),d.id)));
  $("applyDraftMessage").textContent="Applying "+money(calc.result_salary_kobo)+" for "+calc.employee_name_snapshot+". Registered Fixed Salary will not change.";
  $("confirmDraftApply").disabled=false;$("applyDraftDialog").showModal();
 }catch(e){toast(e.message||"Could not load matching payroll drafts.");}
}
async function confirmApplyCalculation(){
 if(!pendingApplyCalculation)return;
 const runId=$("draftPicker").value;if(!runId){$("applyDraftMessage").textContent="Select a payroll draft first.";return;}
 $("confirmDraftApply").disabled=true;$("applyDraftMessage").textContent="Applying calculation to the payroll draft…";
 try{
  const {error}=await db.rpc("apply_salary_proration_to_payroll_draft",{p_business_id:business.business_id,p_calculation_id:pendingApplyCalculation.id,p_payroll_run_id:runId});if(error)throw error;
  $("applyDraftDialog").close();pendingApplyCalculation=null;toast("Calculation applied. Review the payroll draft before approval.");await loadHistory();
 }catch(e){$("applyDraftMessage").textContent=e.message||"Could not apply this calculation.";$("confirmDraftApply").disabled=false;}
}
document.addEventListener("DOMContentLoaded",()=>init().catch(e=>{console.error("Salary calculator init failed:",e);$("employeeList").innerHTML='<div class="calc-empty">We could not open the Salary Calculator. Refresh and try again.</div>';toast(e.message||"Could not load Salary Calculator.");}));
})();