(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,supportData=null;
function message(text,isError=false){const el=$("supportMessage");el.textContent=text||"";el.classList.toggle("hidden",!text);el.classList.toggle("error",!!isError);el.classList.toggle("success",!!text&&!isError);if(text)el.scrollIntoView({behavior:"smooth",block:"center"});}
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
  if(Number(item.unread_count||0)>0){const unread=document.createElement("small");unread.className="support-unread";unread.textContent=item.unread_count+" new support repl"+(Number(item.unread_count)===1?"y":"ies");card.append(unread);}
  const open=document.createElement("a");open.className="support-conversation-link";open.href="support-chat.html?id="+encodeURIComponent(item.id);open.textContent="Open conversation";card.append(open);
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
   const result=// Existing conversations are reused; only first-time requests need the initial notification.\n   const {data:messages}=await supabase.rpc("get_support_conversation_messages",{p_request_id:requestId});\n   if(Array.isArray(messages)&&messages.length===1){await supabase.functions.invoke("send-support-notifications",{body:{request_id:requestId}});}
   emailData=result.data;emailError=result.error;
  }catch(error){emailError=error;}
  $("supportForm").reset();
  await refresh();
  const ticket=(supportData?.requests||[]).find(item=>item.id===requestId);
  const reference=ticket?.support_reference||"your new ticket";
  if(emailData?.support_notification_status==="sent"&&emailData?.customer_ack_status==="sent"){
   message("Thank you for contacting YEMZY PAY. Your request "+reference+" has been received successfully. Please be patient while our support team reviews it. We aim to respond as soon as possible; response times may vary depending on the nature and volume of requests. A confirmation has also been sent to your email.");
  }else if(emailData?.support_notification_status==="sent"){
   message("Your request "+reference+" has been received and saved successfully. Please be patient while our support team reviews it. We have been notified, but the email acknowledgement could not be delivered this time.");
  }else{
   message("Your request "+reference+" has been saved successfully. Please be patient while our support team reviews it. Email notification is delayed, but your request has not been lost.");
  }
  if(emailError)console.warn("Support email delivery is pending:",emailError);
 }catch(e){message(e.message||"Could not submit your support request.",true);}
 finally{button.disabled=false;}
}
async function startLiveChat(){
 const button=$("startLiveChat");if(!button||button.disabled)return;button.disabled=true;button.textContent="Opening your chat…";message("Opening your private support conversation…");
 try{
  const hadConversation=(supportData?.requests||[]).some(item=>item.subject==="Live chat with YEMZY PAY Support"&&item.status!=="closed");
  const {data:requestId,error}=await supabase.rpc("get_or_create_live_support_conversation",{
   p_business_id:business.business_id
  });
  if(error)throw error;
  try{if(!hadConversation)await supabase.functions.invoke("send-support-notifications",{body:{request_id:requestId}});}catch(e){console.warn("Live chat email notification pending:",e);}
  window.location.href="support-chat.html?id="+encodeURIComponent(requestId);
 }catch(e){message(e.message||"Could not start a live chat. Please try again.",true);button.disabled=false;button.textContent="Start a live chat";}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable. Reload this page.");
 const session=await auth.requireAuth();
 if(!session)throw new Error("We couldn't verify your sign-in session. Please sign in again, then reopen Help & Support.");
 supabase=auth.getSupabaseClient();
 const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;
 const scoped=session.user?.id?KEY+":"+session.user.id:null,saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
 business=Array.isArray(businesses)?businesses.find(x=>x.business_id===saved)||businesses[0]:null;
 if(!business)throw new Error("No business is linked to this account.");
 $("businessLabel").textContent="Support for "+business.business_name;
 $("supportForm").addEventListener("submit",submit);$("startLiveChat").addEventListener("click",startLiveChat);await refresh();$("supportChatPanel").classList.remove("hidden");
 const inbox=await supabase.rpc("get_support_inbox",{p_status:null});if(!inbox.error){const link=$("supportInboxLink");if(link)link.classList.remove("hidden");}
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>message(e.message||"Could not load support.",true)),{once:true});
else init().catch(e=>message(e.message||"Could not load support.",true));
})();