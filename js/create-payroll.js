(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,busy=new Set(),groups=[];
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);
const dateISO=d=>d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");
const shift=(s,n)=>{const d=new Date(s+"T00:00:00");d.setDate(d.getDate()+n);return dateISO(d);};
const dateLabel=s=>s?new Date(s+"T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"—";
const timeLabel=s=>{if(!s)return "Time not set";const [h,m]=String(s).slice(0,5).split(":").map(Number);return (h%12||12)+":"+String(m).padStart(2,"0")+" "+(h>=12?"PM":"AM");};
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
function showError(m){$("scheduleError").textContent=m||"";}
function empty(title,description,link){$("scheduleGroups").innerHTML='<div class="schedule-empty"><h2>'+esc(title)+'</h2><p>'+esc(description)+'</p>'+(link?'<a href="employees.html">Open Employees to set pay schedules →</a>':'')+'</div>';}
function groupKey(r){return [r.period_start,r.period_end,r.pay_frequency,r.custom_interval_value??"",r.custom_interval_unit??""].join("|");}
function groupLabel(g){if(g.frequency==="custom")return "Every "+g.customValue+" "+g.customUnit+" payroll";return ({daily:"Daily payroll",weekly:"Weekly payroll",monthly:"Monthly payroll",quarterly:"Quarterly payroll"})[g.frequency]||"Payroll";}
function buildGroups(rows){
 const next=new Map();
 rows.forEach(r=>{const id=String(r.employee_id),old=next.get(id);if(!old||String(r.payday_date)<String(old.payday_date))next.set(id,r);});
 const map=new Map();
 Array.from(next.values()).forEach(r=>{const key=groupKey(r);if(!map.has(key))map.set(key,{key,periodStart:r.period_start,periodEnd:r.period_end,frequency:r.pay_frequency,customValue:r.custom_interval_value,customUnit:r.custom_interval_unit,employees:[],runId:r.existing_run_id,runStatus:r.existing_run_status});const g=map.get(key);if(r.existing_run_id){g.runId=r.existing_run_id;g.runStatus=r.existing_run_status;}g.employees.push({...r,selected:true});});
 return Array.from(map.values()).map(g=>{g.employees.sort((a,b)=>String(a.employee_name).localeCompare(String(b.employee_name)));return g;}).sort((a,b)=>a.periodStart.localeCompare(b.periodStart)||a.employees[0].payday_date.localeCompare(b.employees[0].payday_date));
}
function render(){
 const root=$("scheduleGroups");root.replaceChildren();
 if(!groups.length){empty("No employees due in the next 60 days","There are no configured employee paydays in the upcoming window. Check the individual schedules in Employees.",true);return;}
 groups.forEach((g,index)=>{
  const card=document.createElement("article");card.className="schedule-group";
  const head=document.createElement("div");head.className="schedule-group-head";
  const title=document.createElement("div");title.innerHTML='<h2>'+esc(groupLabel(g))+'</h2><p class="schedule-period">Pay period: '+esc(dateLabel(g.periodStart))+' – '+esc(dateLabel(g.periodEnd))+'</p>';
  const tag=document.createElement("span");tag.className="schedule-tag ready";tag.textContent=g.runId?"Draft already saved":"Ready to review";head.append(title,tag);card.append(head);
  const hint=document.createElement("p");hint.className="schedule-period";hint.textContent="Employees due for this payroll. Remove anyone who should not be included.";card.append(hint);
  g.employees.forEach((e,ei)=>{
   const line=document.createElement("label");line.className="schedule-employee schedule-select-row";
   const check=document.createElement("input");check.type="checkbox";check.checked=e.selected;check.disabled=!!g.runId;check.setAttribute("aria-label","Include "+e.employee_name);
   check.addEventListener("change",()=>{e.selected=check.checked;updateTotals(g,card);});
   const left=document.createElement("span");left.className="schedule-employee-info";left.innerHTML='<strong>'+esc(e.employee_name)+'</strong><small>Payday: '+esc(dateLabel(e.payday_date))+' · '+esc(timeLabel(e.payday_time))+' WAT</small>';
   const amount=document.createElement("strong");amount.className="schedule-amount";amount.textContent=money(e.salary_kobo);
   line.append(check,left,amount);card.append(line);
  });
  const foot=document.createElement("div");foot.className="schedule-group-foot";
  const total=document.createElement("div");total.className="schedule-total";
  const action=document.createElement("button");action.type="button";
  if(g.runId){action.textContent="Open saved draft";action.addEventListener("click",()=>location.href="payroll-detail.html?run="+encodeURIComponent(g.runId));}
  else{action.textContent="Create payroll draft";action.addEventListener("click",()=>createDraft(g,action));}
  foot.append(total,action);card.append(foot);root.append(card);updateTotals(g,card);
 });
}
function updateTotals(g,card){
 const selected=g.employees.filter(e=>e.selected),sum=selected.reduce((n,e)=>n+Number(e.salary_kobo||0),0);
 const total=card.querySelector(".schedule-total");total.innerHTML="Selected employees<strong>"+selected.length+" · "+esc(money(sum))+"</strong>";
 const button=card.querySelector(".schedule-group-foot button");if(button&&!g.runId){button.disabled=selected.length===0||busy.has(g.key);button.textContent=busy.has(g.key)?"Creating draft…":"Create payroll draft";}
}
async function createDraft(g,button){
 if(busy.has(g.key))return;const selected=g.employees.filter(e=>e.selected);if(!selected.length)return;
 busy.add(g.key);button.disabled=true;button.textContent="Creating draft…";showError("");
 try{
  const {data,error}=await supabase.rpc("create_scheduled_payroll_draft",{p_business_id:business.business_id,p_period_start:g.periodStart,p_period_end:g.periodEnd,p_pay_frequency:g.frequency,p_custom_interval_value:g.customValue??null,p_custom_interval_unit:g.customUnit??null,p_employee_ids:selected.map(e=>e.employee_id)});
  if(error)throw error;if(!data)throw new Error("The draft was not created. Please try again.");
  location.href="payroll-detail.html?run="+encodeURIComponent(data);
 }catch(e){showError(e.message||"Could not create the payroll draft.");busy.delete(g.key);button.disabled=false;button.textContent="Create payroll draft";}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth){showError("Authentication is unavailable. Reload the page.");return;}
 const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();
 const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;
 if(!Array.isArray(businesses)||!businesses.length)throw new Error("No business is linked to this developer account yet. Register a business first.");
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 business=businesses.find(b=>b.business_id===saved)||businesses[0];if(scoped)localStorage.setItem(scoped,business.business_id);
 if(business.member_role!=="owner")throw new Error("Payroll testing requires owner access to this business.");
 const developer=auth.isDeveloperEmail?.(session.user?.email)===true;
 if(business.verification_status!=="verified"){
  let preview=false;
  if(developer)preview=true;
  else {const result=await supabase.rpc("is_dev_payroll_preview",{p_business_id:business.business_id});if(result.error)throw new Error("Payroll access could not be checked. Please retry; your business verification has not changed.");preview=result.data===true;}
  if(!preview)throw new Error("Business verification is required before preparing a real payroll.");
  $("previewBanner").hidden=false;
 }
 const today=dateISO(new Date()),from=today,to=shift(today,60);
 const [scheduleResult,employeeResult]=await Promise.all([
  supabase.rpc("get_payroll_schedule",{p_business_id:business.business_id,p_from_date:from,p_to_date:to}),
  supabase.rpc("list_employees_owner_with_schedule",{p_business_id:business.business_id})
 ]);
 if(scheduleResult.error)throw scheduleResult.error;if(employeeResult.error)throw employeeResult.error;
 const rows=Array.isArray(scheduleResult.data)?scheduleResult.data:[],active=Array.isArray(employeeResult.data)?employeeResult.data.filter(e=>e.status==="active"&&!e.archived_at):[];
 const unconfigured=active.filter(e=>!e.pay_schedule_configured).length;
 if(unconfigured&& !rows.length){empty("Some employees need a payday",unconfigured+" active employee(s) still need their individual frequency, payday and expected payment time configured.",true);return;}
 groups=buildGroups(rows);render();
 const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");
 btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});
 overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>showError(e.message)),{once:true});else init().catch(e=>showError(e.message));
})();