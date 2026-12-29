(function(){
"use strict";const $=id=>document.getElementById(id);let supabase=null,refreshTimer=null;
function notice(text,error){const el=$("inboxNotice");el.hidden=!text;el.textContent=text||"";el.classList.toggle("error",!!error);}
function pretty(v){return String(v||"").replaceAll("_"," ").replace(/\b\w/g,c=>c.toUpperCase());}
function date(v){const d=new Date(v);return Number.isNaN(d.getTime())?"":d.toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short"});}
function render(items){
 const root=$("inboxList");root.replaceChildren();
 $("totalCount").textContent=items.length+" conversation"+(items.length===1?"":"s");
 $("unreadCount").textContent=items.reduce((n,x)=>n+Number(x.unread_count||0),0)+" unread customer message"+(items.reduce((n,x)=>n+Number(x.unread_count||0),0)===1?"":"s");
 if(!items.length){const p=document.createElement("p");p.className="empty-state";p.textContent="No conversations match this filter.";root.append(p);return;}
 items.forEach(t=>{
  const card=document.createElement("article");card.className="inbox-card";
  const top=document.createElement("div");top.className="inbox-card-top";
  const title=document.createElement("h3");title.textContent=t.subject;
  const status=document.createElement("span");status.className="status-pill";status.textContent=pretty(t.status);top.append(title,status);
  const customer=document.createElement("p");customer.className="customer-line";customer.textContent=(t.customer_name||"Customer")+" · "+(t.customer_email||"No email");
  const meta=document.createElement("p");meta.className="inbox-meta";meta.textContent=[t.support_reference,t.business_name,pretty(t.plan_code),pretty(t.priority)+" priority",pretty(t.category),date(t.updated_at)].filter(Boolean).join(" · ");
  const foot=document.createElement("div");foot.className="inbox-card-foot";
  const unread=document.createElement("span");unread.className="unread-count";unread.textContent=Number(t.unread_count||0)?t.unread_count+" new message"+(Number(t.unread_count)===1?"":"s"):"No unread messages";
  const open=document.createElement("a");open.className="open-conversation";open.href="support-chat.html?id="+encodeURIComponent(t.id);open.textContent="Open conversation";
  foot.append(unread,open);card.append(top,customer,meta,foot);root.append(card);
 });
}
async function refresh(){const status=$("statusFilter").value||null;const {data,error}=await supabase.rpc("get_support_inbox",{p_status:status});if(error)throw error;render(Array.isArray(data)?data:[]);}
async function refreshAiControl(){
 const button=$("aiToggle"),label=$("aiStatus");
 const {data,error}=await supabase.rpc("get_yemzy_ai_runtime_settings");
 if(error)throw error;
 const enabled=data?.ai_enabled===true;
 label.textContent=enabled?"AI is ON · Groq · "+(data.model||""):"AI is OFF · Human support remains available";
 button.textContent=enabled?"Turn AI OFF":"Turn AI ON";
 button.dataset.enabled=enabled?"true":"false";button.disabled=false;
}
async function toggleAi(){
 const button=$("aiToggle"),next=button.dataset.enabled!=="true";
 button.disabled=true;button.textContent="Updating…";
 try{const {data,error}=await supabase.rpc("set_yemzy_ai_enabled",{p_enabled:next});if(error)throw error;
 $("aiStatus").textContent=data?.ai_enabled?"AI is ON · Groq · "+(data.model||""):"AI is OFF · Human support remains available";
 button.dataset.enabled=data?.ai_enabled?"true":"false";button.textContent=data?.ai_enabled?"Turn AI OFF":"Turn AI ON";
 }catch(e){notice(e.message||"Could not update YEMZY AI.",true);await refreshAiControl();}
 finally{button.disabled=false;}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable.");const session=await auth.requireAuth();if(!session)return;supabase=auth.getSupabaseClient();
 // The database RPC is the authorization boundary; client visibility is not trusted.
 const {error}=await supabase.rpc("get_support_inbox",{p_status:null});if(error)throw error;
 $("statusFilter").addEventListener("change",()=>refresh().catch(e=>notice(e.message,true)));
 await refresh();refreshTimer=window.setInterval(()=>refresh().catch(()=>{}),12000);
}
window.addEventListener("pagehide",()=>{if(refreshTimer)clearInterval(refreshTimer);});
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>notice(e.message||"Founder support access is required.",true)),{once:true});else init().catch(e=>notice(e.message||"Founder support access is required.",true));
})();