(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,busyGroups=new Set();
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);
const dateISO=d=>d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");
const shift=(date,days)=>{const d=new Date(date+"T00:00:00");d.setDate(d.getDate()+days);return dateISO(d);};
const dateLabel=s=>s?new Date(s+"T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"—";
const timeLabel=s=>{if(!s)return "Time not set";const [h,m]=String(s).slice(0,5).split(":").map(Number);const suffix=h>=12?"PM":"AM";const hour=h%12||12;return hour+":"+String(m).padStart(2,"0")+" "+suffix;};
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
function showError(m){$("scheduleError").textContent=m||"";}
function empty(title,description,link){$("scheduleGroups").innerHTML='<div class="schedule-empty"><h2>'+esc(title)+'</h2><p>'+esc(description)+'</p>'+(link?'<a href="employees.html">Open Employees to set pay schedules →</a>':'')+'</div>';}
function groupKey(r){return [r.period_start,r.period_end,r.pay_frequency,r.custom_interval_value??"",r.custom_interval_unit??""].join("|");}
function groupLabel(g){if(g.frequency==="custom")return "Every "+g.customValue+" "+g.customUnit+" payroll";return ({daily:"Daily payroll",weekly:"Weekly payroll",monthly:"Monthly payroll",quarterly:"Quarterly payroll"})[g.frequency]||"Payroll";}
function buildGroups(rows){
 // Show only the next scheduled occurrence for each employee. The RPC returns
 // a calendar of occurrences; rendering every occurrence made daily payroll
 // look like dozens of already-created drafts.
 const nextByEmployee=new Map();
 rows.forEach(r=>{
  const id=String(r.employee_id);
  const current=nextByEmployee.get(id);
  if(!current||String(r.payday_date)<String(current.payday_date))nextByEmployee.set(id,r);
 });
 const map=new Map();
 Array.from(nextByEmployee.values()).forEach(r=>{const key=groupKey(r);if(!map.has(key))map.set(key,{key,periodStart:r.period_start,periodEnd:r.period_end,frequency:r.pay_frequency,customValue:r.custom_interval_value,customUnit:r.custom_interval_unit,employees:[],runId:r.existing_run_id,runStatus:r.existing_run_status});map.get(key).employees.push(r);});
 return Array.from(map.values()).map(g=>{g.employees.sort((a,b)=>String(a.employee_name).localeCompare(String(b.employee_name)));g.dates=g.employees.map(e=>e.payday_date).sort();g.earliest=g.dates[0];g.latest=g.dates[g.dates.length-1];g.total=g.employees.reduce((n,e)=>n+Number(e.salary_kobo||0),0);return g;}).sort((a,b)=>a.earliest.localeCompare(b.earliest)||a.periodStart.localeCompare(b.periodStart));
}
function statusFor(g,today){if(g.latest<today)return{label:"Overdue",cls:"overdue"};if(g.earliest<=today)return{label:g.earliest===today&&g.latest===today?"Due today":"Payday in this period",cls:"due"};return{label:"Upcoming",cls:""};}
function renderGroups(groups,today,unconfigured){
 if(!groups.length){if(unconfigured>0){empty("Set up employee paydays first",unconfigured+" active employee(s) still need an individual payday, working days and expected payment time. Open each employee profile to configure the schedule.",true);return;}empty("No payroll dates in this window","There are no configured employee paydays in the selected schedule window. Check employee pay schedules or return later.",false);return;}
 $("scheduleGroups").replaceChildren();
 groups.forEach(g=>{
  const status=statusFor(g,today),card=document.createElement("article");card.className="schedule-group";card.dataset.group=g.key;
  const head=document.createElement("div");head.className="schedule-group-head";
  const title=document.createElement("div");title.innerHTML='<h2>'+esc(groupLabel(g))+'</h2><p class="schedule-period">Pay period: '+esc(dateLabel(g.periodStart))+' – '+esc(dateLabel(g.periodEnd))+'</p>';
  const tag=document.createElement("span");tag.className="schedule-tag "+status.cls;tag.textContent=g.runId?"Already prepared":status.label;head.append(title,tag);card.append(head);
  g.employees.forEach(e=>{const line=document.createElement("div");line.className="schedule-employee";const left=document.createElement("div");left.innerHTML='<strong>'+esc(e.employee_name)+'</strong><small>Payday: '+esc(dateLabel(e.payday_date))+' at '+esc(timeLabel(e.payday_time))+' WAT</small>';const amount=document.createElement("span");amount.className="schedule-amount";amount.textContent=money(e.salary_kobo);line.append(left,amount);card.append(line);});
  const foot=document.createElement("div");foot.className="schedule-group-foot";const total=document.createElement("div");total.className="schedule-total";total.innerHTML='Employees in this payroll<strong>'+g.employees.length+' · '+esc(money(g.total))+'</strong>';
  let action;if(g.runId){action=document.createElement("a");action.href="payroll-detail.html?run="+encodeURIComponent(g.runId);action.textContent="Open saved payroll";}else{action=document.createElement("button");action.type="button";action.textContent="Prepare this payroll";action.addEventListener("click",()=>createGroup(g,action));}
  foot.append(total,action);card.append(foot);$("scheduleGroups").append(card);
 });
}
async function createGroup(g,button){
 if(busyGroups.has(g.key))return;busyGroups.add(g.key);button.disabled=true;button.textContent="Preparing…";showError("");
 try{const payload={p_business_id:business.business_id,p_period_start:g.periodStart,p_period_end:g.periodEnd,p_pay_frequency:g.frequency,p_custom_interval_value:g.customValue??null,p_custom_interval_unit:g.customUnit??null,p_employee_ids:g.employees.map(e=>e.employee_id)};
  const {data,error}=await supabase.rpc("create_scheduled_payroll_draft",payload);if(error)throw error;location.href="payroll-detail.html?run="+encodeURIComponent(data);
 }catch(e){showError(e.message||"Could not prepare this payroll. Refresh the schedule and try again.");button.disabled=false;button.textContent="Prepare this payroll";}finally{busyGroups.delete(g.key);}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth){location.replace("login.html");return;}const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;if(!Array.isArray(businesses)||!businesses.length)throw new Error("No business is available for this account.");
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);business=businesses.find(b=>b.business_id===saved)||businesses[0];if(scoped)localStorage.setItem(scoped,business.business_id);
 if(business.member_role!=="owner")throw new Error("Only the business owner can prepare payroll.");
 if(business.verification_status!=="verified"){const {data:preview,error:previewError}=await supabase.rpc("is_dev_payroll_preview",{p_business_id:business.business_id});if(previewError||preview!==true)throw new Error("Business verification is required before preparing payroll.");$("previewBanner").hidden=false;}
 const today=dateISO(new Date()),from=today,to=shift(today,60);
 const [scheduleResult,employeeResult]=await Promise.all([supabase.rpc("get_payroll_schedule",{p_business_id:business.business_id,p_from_date:from,p_to_date:to}),supabase.rpc("list_employees_owner_with_schedule",{p_business_id:business.business_id})]);
 if(scheduleResult.error)throw scheduleResult.error;if(employeeResult.error)throw employeeResult.error;
 const rows=Array.isArray(scheduleResult.data)?scheduleResult.data:[],active=Array.isArray(employeeResult.data)?employeeResult.data.filter(e=>e.status==="active"):[];
 const unconfigured=active.filter(e=>!e.pay_schedule_configured).length;renderGroups(buildGroups(rows),today,unconfigured);
 const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>showError(e.message)),{once:true});else init().catch(e=>showError(e.message));
})();