(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,supportData=null;
function message(text,isError=false){const el=$("supportMessage");el.textContent=text||"";el.classList.toggle("error",!!isError);}
function pretty(value){return String(value||"").replaceAll("_"," ").replace(/\b\w/g,c=>c.toUpperCase());}
function date(value){const d=new Date(value);return Number.isNaN(d.getTime())?"":d.toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short"});}
function renderEnterprise(workspace){
 const box=$("enterpriseDetails");if(!workspace){box.classList.add("hidden");return;}
 box.classList.remove("hidden");box.replaceChildren();
 const manager=workspace.account_manager;
 const entries=[
  ["Account manager",manager?.full_name||"Not assigned yet"],
  ["Account status",manager?.status?pretty(manager.status):"Awaiting assignment"],
  ["Onboarding",workspace.onboarding?.status?pretty(workspace.onboarding.status):"Not started"],
  ["Training sessions",String((workspace.training_sessions||[]).length)],
  ["Migration projects",String((workspace.migration_projects||[]).length)]
 ];
 entries.forEach(([label,value])=>{const card=document.createElement("div");card.className="info";const small=document.createElement("small");small.textContent=label;const strong=document.createElement("strong");strong.textContent=value;card.append(small,strong);box.append(card);});
}
function renderRequests(requests){
 const root=$("supportRequests");root.replaceChildren();
 if(!requests?.length){const p=document.createElement("p");p.className="status";p.textContent="No support requests have been submitted for this business yet.";root.append(p);return;}
 requests.forEach(item=>{const card=document.createElement("article");card.className="ticket";const head=document.createElement("div");head.className="ticket-head";const title=document.createElement("strong");title.textContent=item.subject;const status=document.createElement("span");status.className="tier";status.textContent=pretty(item.status);head.append(title,status);const category=document.createElement("small");category.textContent=pretty(item.category)+" · "+pretty(item.priority)+" priority · "+date(item.created_at);const desc=document.createElement("p");desc.textContent=item.description;card.append(head,category,desc);if(item.resolution_summary){const resolution=document.createElement("p");resolution.className="status";resolution.textContent="Resolution: "+item.resolution_summary;card.append(resolution);}root.append(card);});
}
async function refresh(){
 const {data,error}=await supabase.rpc("get_my_plan_support_requests",{p_business_id:business.business_id});
 if(error)throw error;supportData=data;
 const level=data.support_level||"standard";
 $("supportTier").textContent=pretty(level);
 $("supportDescription").textContent=level==="dedicated_account_management"?"Dedicated account management, onboarding, training and migration assistance are included. No response-time guarantee is implied here.":level==="high_priority"?"High-priority support is included for Professional businesses.": "Standard support is included. Priority support is available on Professional and Business/Enterprise.";
 $("supportFormPanel").classList.toggle("hidden",!["high_priority","dedicated_account_management"].includes(level));
 renderEnterprise(data.enterprise_workspace);
 renderRequests(data.requests||[]);
}
async function submit(event){
 event.preventDefault();const button=$("submitSupport");button.disabled=true;message("Submitting your request…");
 try{
  const {error}=await supabase.rpc("create_plan_support_request",{p_business_id:business.business_id,p_category:$("supportCategory").value,p_subject:$("supportSubject").value.trim(),p_description:$("supportRequestDescription").value.trim()});
  if(error)throw error;$("supportForm").reset();await refresh();message("Your support request has been submitted and recorded.");
 }catch(e){message(e.message||"Could not submit your support request.",true);}
 finally{button.disabled=false;}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable. Reload this page.");
 const session=await auth.requireAuth();if(!session)return;supabase=auth.getSupabaseClient();
 const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 business=Array.isArray(businesses)?businesses.find(x=>x.business_id===saved)||businesses[0]:null;
 if(!business)throw new Error("No business is linked to this account.");
 $("businessLabel").textContent="Support for "+business.business_name;
 $("supportForm").addEventListener("submit",submit);await refresh();
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>message(e.message||"Could not load support.",true)),{once:true});else init().catch(e=>message(e.message||"Could not load support.",true));
})();