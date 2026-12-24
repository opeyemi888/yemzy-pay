(function(){
"use strict";
const KEY="yemzy_pay_selected_business_id";
const $=id=>document.getElementById(id);
const money=k=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);
const date=s=>s?new Date(s).toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"Date unavailable";
function state(message,isError){const el=$("approvalState");el.hidden=false;el.textContent=message;el.setAttribute("role",isError?"alert":"status");}
function render(rows){
 const host=$("approvalList");host.replaceChildren();$("pendingCount").textContent=String(rows.length);
 if(!rows.length){state("You have no payrolls waiting for approval.");return;}
 $("approvalState").hidden=true;
 rows.forEach(item=>{
  const card=document.createElement("article");card.className="approval-card";
  const top=document.createElement("div");top.className="approval-card-top";
  const info=document.createElement("div");const title=document.createElement("h2");title.textContent="Payroll · "+date(item.period_start)+" – "+date(item.period_end);
  const by=document.createElement("p");by.textContent="Submitted by "+(item.submitted_by_name||"Team member")+" · "+(item.employee_count||0)+" employees";info.append(title,by);
  const amount=document.createElement("strong");amount.className="approval-amount";amount.textContent=money(item.total_obligation_kobo);top.append(info,amount);
  const meta=document.createElement("div");meta.className="approval-meta";const submitted=document.createElement("span");submitted.textContent="Submitted "+date(item.submitted_at);const version=document.createElement("span");version.textContent="Review version "+item.version;meta.append(submitted,version);
  const open=document.createElement("a");open.className="approval-open";open.href="payroll-detail.html?run="+encodeURIComponent(item.payroll_run_id);open.textContent="Review payroll";
  card.append(top,meta,open);host.append(card);
 });
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Secure sign-in is unavailable. Please sign in again.");
 const session=await auth.requireAuth();if(!session)return;const supabase=auth.getSupabaseClient();
 const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;
 const scoped=session.user?.id?KEY+":"+session.user.id:null;const saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 const business=Array.isArray(businesses)?businesses.find(x=>x.business_id===saved)||businesses[0]:null;
 if(!business)throw new Error("Select or register a business before opening payroll approvals.");
 const {data,error:loadError}=await supabase.rpc("get_payroll_approval_inbox",{p_business_id:business.business_id,p_limit:50});
 if(loadError)throw loadError;
 render(Array.isArray(data)?data:[]);
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>state(e.message||"Could not load approvals.",true)),{once:true});
else init().catch(e=>state(e.message||"Could not load approvals.",true));
})();