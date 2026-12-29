(function(){
"use strict";
const $=id=>document.getElementById(id);
let supabase=null,requestId="",channel=null,pollHandle=null,loading=false,lastMessageId=null;
function notice(text,error){const el=$("chatNotice");el.hidden=!text;el.textContent=text||"";el.classList.toggle("error",!!error);}
function pretty(v){return String(v||"").replaceAll("_"," ").replace(/\b\w/g,c=>c.toUpperCase());}
function date(v){const d=new Date(v);return Number.isNaN(d.getTime())?"":d.toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short"});}
function render(messages){
 const root=$("messageList"),wasNearBottom=root.scrollHeight-root.scrollTop-root.clientHeight<90;
 root.replaceChildren();
 if(!messages.length){const p=document.createElement("p");p.className="empty-state";p.textContent="No messages yet. Send your first message below.";root.append(p);return;}
 messages.forEach(m=>{
  const wrap=document.createElement("article");wrap.className="message "+(m.sender_role==="support"?"from-support":m.sender_role==="ai"?"from-ai":"from-customer");
  const label=document.createElement("div");label.className="message-author";label.textContent=m.sender_name|| (m.sender_role==="support"?"YEMZY PAY Support":m.sender_role==="ai"?"YEMZY AI":"You");
  const body=document.createElement("p");body.textContent=m.message;
  const time=document.createElement("time");time.textContent=date(m.created_at);
  wrap.append(label,body,time);root.append(wrap);
 });
 if(wasNearBottom||!lastMessageId)root.scrollTop=root.scrollHeight;
 lastMessageId=messages[messages.length-1]?.id||lastMessageId;
}
async function refresh(silent){
 if(loading)return;loading=true;
 try{
  const {data,error}=await supabase.rpc("get_support_conversation_messages",{p_request_id:requestId});
  if(error)throw error;
  render(Array.isArray(data)?data:[]);
  $("connectionState").textContent="Live updates enabled";
 }catch(e){if(!silent)notice(e.message||"Could not load this conversation.",true);$("connectionState").textContent="Reconnecting…";}
 finally{loading=false;}
}
function connect(){
 try{
  channel=supabase.channel("support-chat-"+requestId)
   .on("postgres_changes",{event:"INSERT",schema:"private",table:"support_conversation_messages",filter:"request_id=eq."+requestId},()=>refresh(true))
   .subscribe(status=>{$("connectionState").textContent=status==="SUBSCRIBED"?"Live updates enabled":"Reconnecting…";});
 }catch(e){$("connectionState").textContent="Checking for new messages";}
 pollHandle=window.setInterval(()=>refresh(true),8000);
}
async function send(event){
 event.preventDefault();const input=$("messageInput"),button=$("sendMessage"),value=input.value.trim();if(!value||button.disabled)return;
 button.disabled=true;button.textContent="Sending…";notice("");
 try{
  const {data:messageId,error}=await supabase.rpc("send_support_message",{p_request_id:requestId,p_message:value});if(error)throw error;
  input.value="";await refresh(true);
  const {error:mailError}=await supabase.functions.invoke("send-support-message-notification",{body:{message_id:messageId}});if(mailError)console.warn("Support message was saved, but email notification was not delivered:",mailError);
  const {data:aiData,error:aiError}=await supabase.functions.invoke("yemzy-ai-support",{body:{request_id:requestId}});
  if(!aiError&&aiData?.message_id){await refresh(true);}
  else if(aiError)console.info("Automated support did not reply; the conversation remains available to human support.",aiError);
 }catch(e){notice(e.message||"Your message could not be sent. Please try again.",true);}
 finally{button.disabled=false;button.textContent="Send message";input.focus();}
}
async function init(){
 requestId=new URLSearchParams(location.search).get("id")||"";
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId))throw new Error("This support conversation link is invalid.");
 const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable.");const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();
 // This RPC enforces customer ownership or founder-only support access.
 const {data,error}=await supabase.rpc("get_support_conversation_messages",{p_request_id:requestId});if(error)throw error;
 const msgs=Array.isArray(data)?data:[];
 if(!msgs.length)throw new Error("This conversation has no messages yet.");
 render(msgs);
 // Load safe ticket metadata through the customer's own request list or founder inbox.
 const inbox=await supabase.rpc("get_support_inbox",{p_status:null});
 let ticket=!inbox.error&&Array.isArray(inbox.data)?inbox.data.find(x=>x.id===requestId):null;
 if(!ticket){const trash=await supabase.rpc("get_support_trash");if(!trash.error&&Array.isArray(trash.data))ticket=trash.data.find(x=>x.id===requestId)||null;}
 if(ticket){const t=ticket;$("chatBrandLink").href="support-inbox.html";$("chatBrandSub").textContent="Founder workspace";$("chatBackLink").href="support-inbox.html";$("chatBackLink").textContent="Back to inbox";$("chatSubject").textContent=t.subject;$("chatMeta").textContent=t.support_reference+" · "+pretty(t.plan_code)+" · "+t.customer_name;$("chatStatus").textContent=pretty(t.status);
  const profile=$("chatCustomerProfile");profile.hidden=false;
  $("profileBusinessName").textContent=t.business_name||"Business profile";
  $("profilePlan").textContent=t.plan_code?pretty(t.plan_code):"Plan unavailable";
  $("profileCustomer").textContent=t.customer_name||"Customer";
  $("profileEmail").textContent=t.customer_email||"Not provided";
  $("profilePhone").textContent=t.business_phone||"Not provided";
  $("profileAddress").textContent=t.business_address||"Not provided";
  $("profileIndustry").textContent=t.business_industry||"Not provided";
  $("profileSize").textContent=t.business_size||"Not provided";
  const control=$("resolveConversation");control.hidden=false;control.textContent=t.status==="resolved"||t.status==="closed"?"Reopen conversation":"Mark resolved";
  const handoffButton=document.createElement("button");handoffButton.type="button";handoffButton.className="resolve-button";handoffButton.id="aiHandoffButton";handoffButton.textContent="Checking AI…";control.before(handoffButton);
  const handoffState=await supabase.rpc("get_support_ai_handoff",{p_request_id:requestId});
  let aiHandedOff=handoffState.data===true;
  handoffButton.textContent=aiHandedOff?"Resume AI replies":"Take over from AI";
  handoffButton.addEventListener("click",async()=>{handoffButton.disabled=true;try{const next=!aiHandedOff;const {error}=await supabase.rpc("set_support_ai_handoff",{p_request_id:requestId,p_handoff:next});if(error)throw error;aiHandedOff=next;handoffButton.textContent=next?"Resume AI replies":"Take over from AI";notice(next?"Human takeover enabled. YEMZY AI will stop replying in this conversation.":"AI replies may resume when enabled globally and a customer sends a new message.");}catch(e){notice(e.message||"Could not update AI handoff.",true);}finally{handoffButton.disabled=false;}});
  control.addEventListener("click",async()=>{control.disabled=true;try{const next=t.status==="resolved"||t.status==="closed"?"open":"resolved";const {error}=await supabase.rpc("set_support_conversation_status",{p_request_id:requestId,p_status:next});if(error)throw error;t.status=next;$("chatStatus").textContent=pretty(next);control.textContent=next==="resolved"?"Reopen conversation":"Mark resolved";notice(next==="resolved"?"Conversation marked as resolved.":"Conversation reopened.");}catch(e){notice(e.message||"Could not update conversation status.",true);}finally{control.disabled=false;}});}
 if($("chatSubject").textContent==="Loading conversation…"){
  const {data:businesses}=await supabase.rpc("get_my_businesses");
  const rows=Array.isArray(businesses)?businesses:[];
  for(const b of rows){const r=await supabase.rpc("get_my_plan_support_requests",{p_business_id:b.business_id});if(!r.error){const t=(r.data?.requests||[]).find(x=>x.id===requestId);if(t){$("chatSubject").textContent=t.subject;$("chatMeta").textContent=t.support_reference+" · "+pretty(t.plan_code)+" · "+date(t.created_at);$("chatStatus").textContent=pretty(t.status);break;}}}
 }
 $("messageForm").addEventListener("submit",send);connect();
}
window.addEventListener("pagehide",()=>{if(pollHandle)clearInterval(pollHandle);if(channel&&supabase)supabase.removeChannel(channel);});
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>notice(e.message||"Could not open this conversation.",true)),{once:true});else init().catch(e=>notice(e.message||"Could not open this conversation.",true));
})();