(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,supportData=null;
function message(text,isError=false){const el=$("supportMessage");el.textContent=text||"";el.classList.toggle("error",!!isError);}
function pretty(value){return String(value||"").replaceAll("_"," ").replace(/\b\w/g,c=>c.toUpperCase());}
function planLabel(code){return code==="business"||code==="enterprise"?"Business/Enterprise":pretty(code||"standard")+" plan";}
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
 requests.forEach(item=>{
  const card=document.createElement("article");card.className="ticket";
  const head=document.createElement("div");head.className="ticket-head";
  const title=document.createElement("strong");title.textContent=item.subject;
  const status=document.createElement("span");status.className="tier";status.textContent=pretty(item.status);
  head.append(title,status);
  const category=document.createElement("small");
  category.textContent=(item.support_reference||"Support request")+" · "+planLabel(item.plan_code)+" · "+pretty(item.priority)+" priority · "+date(item.created_at);
  const desc=document.createElement("p");desc.textContent=item.description;
  card.append(head,category,desc);
  if(item.resolution_summary){const resolution=document.createElement("p");resolution.className="status";resolution.textContent="Resolution: "+item.resolution_summary;card.append(resolution);}
  root.append(card);
 });
}
async function refresh(){
 const {data,error}=await supabase.rpc("get_my_plan_support_requests",{p_business_id:business.business_id});
 if(error)throw error;supportData=data;
 const level=data.support_level||"standard",plan=data.plan_code||"free";
 $("supportTier").textContent=planLabel(plan)+" · "+pretty(level)+" support";
 $("supportDescription").textContent=plan==="business"
  ?"Business/Enterprise includes dedicated account management and the highest support priority."
  :plan==="professional"
   ?"Professional requests receive high priority. You can submit a request whenever you need help."
   :"Standard support is available to Free and Starter customers. You can submit a request whenever you need help.";
 $("supportFormPanel").classList.remove("hidden");
 renderEnterprise(plan==="business"?data.enterprise_workspace:null);
 renderRequests(data.requests||[]);
}
async function submit(event){
 event.preventDefault();const button=$("submitSupport");button.disabled=true;message("Submitting your request…");
 try{
  const {data:requestId,error}=await supabase.rpc("create_plan_support_request",{
   p_business_id:business.business_id,p_category:$("supportCategory").value,
   p_subject:$("supportSubject").value.trim(),p_description:$("supportRequestDescription").value.trim()
  });
  if(error)throw error;
  let emailData=null,emailError=null;
  try{
   const result=await supabase.functions.invoke("send-support-notifications",{body:{request_id:requestId}});
   emailData=result.data;emailError=result.error;
  }catch(error){emailError=error;}
  $("supportForm").reset();
  await refresh();
  const ticket=(supportData?.requests||[]).find(item=>item.id===requestId);
  const reference=ticket?.support_reference||"your new ticket";
  if(emailData?.support_notification_status==="sent"&&emailData?.customer_ack_status==="sent"){
   message("Your request "+reference+" has been received. A confirmation has been emailed to you.");
  }else if(emailData?.support_notification_status==="sent"){
   message("Your request "+reference+" is safely recorded and YEMZY PAY has been notified. Customer email confirmation is not available yet.");
  }else{
   message("Your request "+reference+" is safely recorded. Email notifications are not configured yet; your request has not been lost.");
  }
  if(emailError)console.warn("Support email delivery is pending:",emailError);
 }catch(e){message(e.message||"Could not submit your support request.",true);}
 finally{button.disabled=false;}
}
async function setupMailboxConnection(session){
 const email=String(session?.user?.email||"").toLowerCase();
 if(!["opeyemirufai884@gmail.com","rufaimuhammed234@gmail.com"].includes(email))return;
 const panel=$("supportMailboxPanel");panel.classList.remove("hidden");
 const status=$("mailboxStatus"),button=$("connectOutlookButton");
 try{
  const {data,error}=await supabase.functions.invoke("microsoft-mail-connect",{body:{action:"status"}});
  if(error)throw error;
  status.textContent=data?.connected
   ?"Connected: "+(data.mailbox_email||"yemzycare@outlook.com")+". Support notifications and customer acknowledgements will use Outlook."
   :"Not connected yet. Connect yemzycare@outlook.com to enable automatic emails.";
  button.textContent=data?.connected?"Reconnect Outlook mailbox":"Connect Outlook mailbox";
 }catch(error){status.textContent="Outlook connection status is not available yet.";}
 button.addEventListener("click",async()=>{
  button.disabled=true;status.textContent="Opening Microsoft sign-in…";
  try{
   const {data,error}=await supabase.functions.invoke("microsoft-mail-connect",{body:{action:"start"}});
   if(error||!data?.authorization_url)throw error||new Error(data?.error||"Could not start Microsoft sign-in.");
   window.location.assign(data.authorization_url);
  }catch(error){status.textContent=error.message||"Could not start Outlook connection.";button.disabled=false;}
 });
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable. Reload this page.");
 const session=await auth.requireAuth();if(!session)return;supabase=auth.getSupabaseClient();await setupMailboxConnection(session);
 const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 business=Array.isArray(businesses)?businesses.find(x=>x.business_id===saved)||businesses[0]:null;
 if(!business)throw new Error("No business is linked to this account.");
 $("businessLabel").textContent="Support for "+business.business_name;
 $("supportForm").addEventListener("submit",submit);await refresh();
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>message(e.message||"Could not load support.",true)),{once:true});
else init().catch(e=>message(e.message||"Could not load support.",true));
})();