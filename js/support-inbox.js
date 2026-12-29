(function(){
"use strict";
const $=id=>document.getElementById(id);let supabase=null,refreshTimer=null,allItems=[];
function notice(text,error){const el=$("inboxNotice");el.hidden=!text;el.textContent=text||"";el.classList.toggle("error",!!error);}
function pretty(v){return String(v||"").replaceAll("_"," ").replace(/\\b\\w/g,c=>c.toUpperCase());}
function date(v){const d=new Date(v);return Number.isNaN(d.getTime())?"":d.toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short"});}
function shortDate(v){const d=new Date(v);if(Number.isNaN(d.getTime()))return "";return d.toLocaleString("en-NG",{hour:"numeric",minute:"2-digit",day:"numeric",month:"short"});}
function render(){
 const root=$("inboxList"),q=($("conversationSearch")?.value||"").trim().toLowerCase();
 root.replaceChildren();
 const items=allItems.filter(t=>[t.customer_name,t.customer_email,t.subject,t.business_name,t.support_reference].join(" ").toLowerCase().includes(q))
 .sort((a,b)=>Number(Number(b.unread_count||0)>0)-Number(Number(a.unread_count||0)>0)||new Date(b.updated_at)-new Date(a.updated_at));
 const unread=allItems.reduce((n,x)=>n+Number(x.unread_count||0),0);
 $("totalCount").textContent=allItems.length+" conversation"+(allItems.length===1?"":"s");
 $("unreadCount").textContent=unread+" unread customer message"+(unread===1?"":"s");
 $("unreadCount").classList.toggle("has-unread",unread>0);
 if(!items.length){const p=document.createElement("p");p.className="empty-state";p.textContent=q?"No conversations match your search.":"No conversations match this filter.";root.append(p);return;}
 items.forEach(t=>{
  const card=document.createElement("a");card.className="inbox-chat-row"+(Number(t.unread_count||0)>0?" has-unread":"");card.href="support-chat.html?id="+encodeURIComponent(t.id);
  const avatar=document.createElement("span");avatar.className="inbox-avatar";avatar.textContent=(t.customer_name||"C").trim().charAt(0).toUpperCase();
  const body=document.createElement("span");body.className="inbox-chat-body";
  const first=document.createElement("span");first.className="inbox-chat-first";
  const name=document.createElement("strong");name.textContent=t.customer_name||"Customer";
  const when=document.createElement("time");when.textContent=shortDate(t.updated_at);
  first.append(name,when);
  const second=document.createElement("span");second.className="inbox-chat-second";
  const subject=document.createElement("span");subject.className="inbox-chat-subject";subject.textContent=t.subject||"Support conversation";
  const count=document.createElement("span");count.className="inbox-unread-badge";count.textContent=Number(t.unread_count||0)>0?String(t.unread_count):"";count.hidden=Number(t.unread_count||0)===0;
  second.append(subject,count);
  const third=document.createElement("span");third.className="inbox-chat-third";third.textContent=[t.business_name,pretty(t.plan_code),t.support_reference].filter(Boolean).join(" · ");
  body.append(first,second,third);card.append(avatar,body);root.append(card);
 });
}
async function refresh(){const status=$("statusFilter").value||null;const {data,error}=await supabase.rpc("get_support_inbox",{p_status:status});if(error)throw error;allItems=Array.isArray(data)?data:[];render();}
async function refreshAiControl(){
 const button=$("aiToggle"),label=$("aiStatus");const {data,error}=await supabase.rpc("get_yemzy_ai_runtime_settings");if(error)throw error;
 const enabled=data?.ai_enabled===true;label.textContent=enabled?"AI is ON · Groq · "+(data.model||""):"AI is OFF · Human support remains available";
 button.textContent=enabled?"Turn AI OFF":"Turn AI ON";button.dataset.enabled=enabled?"true":"false";button.disabled=false;
}
async function toggleAi(){
 const button=$("aiToggle"),next=button.dataset.enabled!=="true";button.disabled=true;button.textContent="Updating…";
 try{const {data,error}=await supabase.rpc("set_yemzy_ai_enabled",{p_enabled:next});if(error)throw error;
 $("aiStatus").textContent=data?.ai_enabled?"AI is ON · Groq · "+(data.model||""):"AI is OFF · Human support remains available";
 button.dataset.enabled=data?.ai_enabled?"true":"false";button.textContent=data?.ai_enabled?"Turn AI OFF":"Turn AI ON";
 }catch(e){notice(e.message||"Could not update YEMZY AI.",true);await refreshAiControl();}finally{button.disabled=false;}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable.");const session=await auth.requireAuth();if(!session)return;supabase=auth.getSupabaseClient();
 const {error}=await supabase.rpc("get_support_inbox",{p_status:null});if(error)throw error;
 $("statusFilter").addEventListener("change",()=>refresh().catch(e=>notice(e.message,true)));
 $("conversationSearch").addEventListener("input",render);
 $("aiToggle").addEventListener("click",toggleAi);
 await Promise.all([refresh(),refreshAiControl()]);
 refreshTimer=window.setInterval(()=>refresh().catch(e=>notice(e.message,true)),10000);
}
window.addEventListener("pagehide",()=>{if(refreshTimer)clearInterval(refreshTimer);});
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>notice(e.message||"Founder support access is required.",true)),{once:true});else init().catch(e=>notice(e.message||"Founder support access is required.",true));
})();