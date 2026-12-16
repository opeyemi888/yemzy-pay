(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,candidates=[],busy=false;
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);
const todayISO=()=>{const d=new Date();return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");};
const addDays=(s,n)=>{const d=new Date(s+"T00:00:00");d.setDate(d.getDate()+n);return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0");};
const dateLabel=s=>s?new Date(s+"T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"Not configured";
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
function error(m){$("scheduleError").textContent=m||"";}
function empty(title,description){$("scheduleGroups").innerHTML='<div class="schedule-empty"><h2>'+esc(title)+'</h2><p>'+esc(description)+'</p></div>';}
function render(){
 const root=$("scheduleGroups");root.replaceChildren();
 if(!candidates.length){empty("No active employees","Add an active employee before preparing payroll.");return;}
 const card=document.createElement("section");card.className="schedule-group";
 const head=document.createElement("div");head.className="schedule-group-head";
 const title=document.createElement("div");title.innerHTML="<h2>One unified payroll batch</h2><p class=\"schedule-period\">All active employees in this business are listed together, regardless of pay frequency.</p>";
 const count=document.createElement("span");count.className="schedule-tag ready";count.textContent=candidates.length+" active";head.append(title,count);card.append(head);
 const hint=document.createElement("p");hint.className="schedule-period";hint.textContent="Review each employee's saved schedule and suggested period. Employees already included in another open payroll must be removed from this batch.";card.append(hint);
 candidates.forEach(e=>{
  const row=document.createElement("label");row.className="schedule-employee schedule-select-row";
  const check=document.createElement("input");check.type="checkbox";check.checked=!e.already_in_open_payroll;check.disabled=!!e.already_in_open_payroll;check.dataset.employeeId=e.employee_id;
  const info=document.createElement("span");info.className="schedule-employee-info";
  const schedule=e.schedule_configured?(String(e.pay_frequency||"").replaceAll("_"," ")+" schedule"):"Pay schedule not configured";
  const period=dateLabel(e.suggested_period_start)+" – "+dateLabel(e.suggested_period_end);
  info.innerHTML="<strong>"+esc(e.full_name)+"</strong><small>"+esc(schedule)+" · "+esc(period)+" · "+(e.suggested_payday_date?"Payday "+esc(dateLabel(e.suggested_payday_date)):"Payday not set")+"</small>"+(e.already_in_open_payroll?'<small class="schedule-warning">Already included in an open payroll — finish or cancel that draft first.</small>':"");
  const amount=document.createElement("strong");amount.className="schedule-amount";amount.textContent=money(e.salary_kobo);
  row.append(check,info,amount);card.append(row);
 });
 const foot=document.createElement("div");foot.className="schedule-group-foot";
 const total=document.createElement("div");total.className="schedule-total";total.id="selectionTotal";
 const create=document.createElement("button");create.type="button";create.textContent="Create one payroll draft";create.addEventListener("click",()=>createDraft(create));
 foot.append(total,create);card.append(foot);root.append(card);updateTotal();
}
function selectedIds(){return Array.from(document.querySelectorAll("#scheduleGroups input[type=checkbox]:checked")).map(x=>x.dataset.employeeId);}
function updateTotal(){const selected=candidates.filter(e=>selectedIds().includes(e.employee_id));$("selectionTotal").innerHTML="Selected employees<strong>"+selected.length+" · "+esc(money(selected.reduce((n,e)=>n+Number(e.salary_kobo||0),0)))+"</strong>";}
async function createDraft(button){
 if(busy)return;const ids=selectedIds();if(!ids.length){error("Select at least one employee.");return;}
 const start=$("payrollWindowStart").value,end=$("payrollWindowEnd").value;
 if(!start||!end||end<start){error("Choose a valid payroll review window.");return;}
 busy=true;button.disabled=true;button.textContent="Creating unified draft…";error("");
 try{
  const {data,error:e}=await supabase.rpc("create_unified_payroll_draft",{p_business_id:business.business_id,p_window_start:start,p_window_end:end,p_employee_ids:ids});
  if(e)throw e;if(!data)throw new Error("The unified payroll draft was not created.");
  location.href="payroll-detail.html?run="+encodeURIComponent(data);
 }catch(e){error(e.message||"Could not create the unified payroll draft.");busy=false;button.disabled=false;button.textContent="Create one payroll draft";}
}
async function loadCandidates(){
 const start=$("payrollWindowStart").value,end=$("payrollWindowEnd").value;
 if(!start||!end||end<start){error("Choose a valid payroll review window.");return;}
 $("scheduleGroups").innerHTML='<div class="schedule-empty"><h2>Loading active employees…</h2><p>Preparing one unified employee list.</p></div>';
 const {data,error:e}=await supabase.rpc("get_unified_payroll_candidates",{p_business_id:business.business_id,p_window_start:start,p_window_end:end});
 if(e)throw e;candidates=Array.isArray(data)?data:[];
 render();updateTotal();
}
async function init(){
 const auth=window.YemzyAuth;if(!auth){error("Authentication is unavailable. Reload the page.");return;}
 const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();const {data:businesses,error:e}=await supabase.rpc("get_my_businesses");if(e)throw e;
 if(!Array.isArray(businesses)||!businesses.length)throw new Error("No business is linked to this account. Register a business first.");
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 business=businesses.find(b=>b.business_id===saved)||businesses[0];if(scoped)localStorage.setItem(scoped,business.business_id);
 if(business.member_role!=="owner")throw new Error("Payroll preparation currently requires business owner access.");
 const developer=auth.isDeveloperEmail?.(session.user?.email)===true;
 if(business.verification_status!=="verified"){
  let preview=false;
  if(developer)preview=true;
  else {const result=await supabase.rpc("is_dev_payroll_preview",{p_business_id:business.business_id});if(result.error)throw new Error("Payroll access could not be checked. Please retry.");preview=result.data===true;}
  if(!preview)throw new Error("Business verification is required before preparing a real payroll.");
  $("previewBanner").hidden=false;
 }
 const start=todayISO();$("payrollWindowStart").value=start;$("payrollWindowEnd").value=addDays(start,60);
 $("reloadCandidates").addEventListener("click",()=>loadCandidates().catch(e=>error(e.message)));
 $("scheduleGroups").addEventListener("change",e=>{if(e.target.matches('input[type="checkbox"]'))updateTotal();});
 await loadCandidates();
 const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");
 btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});
 overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>error(e.message)),{once:true});else init().catch(e=>error(e.message));
})();