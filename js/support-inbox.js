(function(){
"use strict";
const $=id=>document.getElementById(id);
let supabase=null,refreshTimer=null,allItems=[],trashItems=[],displayLimit=5,currentView="";
function notice(text,error){const el=$("inboxNotice");el.hidden=!text;el.textContent=text||"";el.classList.toggle("error",!!error);}
function confirmAction(message,actionLabel){
 const dialog=$("inboxConfirmDialog");
 if(!dialog||typeof dialog.showModal!=="function")return Promise.resolve(window.confirm(message));
 $("inboxConfirmText").textContent=message;
 $("inboxConfirmAccept").textContent=actionLabel||"Continue";
 $("inboxConfirmAccept").classList.toggle("is-danger",actionLabel==="Delete");
 return new Promise(resolve=>{
  const finish=value=>{dialog.close();resolve(value);};
  const accept=$("inboxConfirmAccept"),cancel=$("inboxConfirmCancel");
  const yes=()=>finish(true),no=()=>finish(false);
  accept.addEventListener("click",yes,{once:true});
  cancel.addEventListener("click",no,{once:true});
  dialog.addEventListener("cancel",event=>{event.preventDefault();no();},{once:true});
  dialog.addEventListener("click",event=>{if(event.target===dialog)no();},{once:true});
  dialog.showModal();
 });
}
function pretty(v){return String(v||"").replaceAll("_"," ").replace(/\b\w/g,c=>c.toUpperCase());}
function shortDate(v){const d=new Date(v);if(Number.isNaN(d.getTime()))return "";return d.toLocaleString("en-NG",{hour:"numeric",minute:"2-digit",day:"numeric",month:"short"});}
function planName(v){return v?pretty(v):"Plan unavailable";}
function makeButton(label,action,kind){const b=document.createElement("button");b.type="button";b.className="inbox-action "+(kind||"");b.textContent=label;b.addEventListener("click",action);return b;}
function render(){
 const root=$("inboxList"),q=($("conversationSearch")?.value||"").trim().toLowerCase();
 root.replaceChildren();
 const isTrash=currentView==="trash";
 const source=isTrash?trashItems:allItems;
 const items=source.filter(t=>[t.customer_name,t.customer_email,t.subject,t.business_name,t.support_reference,t.last_message].join(" ").toLowerCase().includes(q))
 .sort((a,b)=>isTrash?new Date(b.deleted_at)-new Date(a.deleted_at):(Number(Number(b.unread_count||0)>0)-Number(Number(a.unread_count||0)>0)||new Date(b.updated_at)-new Date(a.updated_at)));
 const unread=allItems.reduce((n,x)=>n+Number(x.unread_count||0),0);
 $("totalCount").textContent=allItems.length+" conversation"+(allItems.length===1?"":"s");
 $("unreadCount").textContent=unread+" unread customer message"+(unread===1?"":"s");
 $("unreadCount").classList.toggle("has-unread",unread>0);
 if(!items.length){const p=document.createElement("p");p.className="empty-state";p.textContent=q?"No conversations match your search.":isTrash?"Trash is empty.":"No conversations match this filter.";root.append(p);$("visibleCount").textContent="";$("seeMore").hidden=true;return;}
 const shown=items.slice(0,displayLimit);
 shown.forEach(t=>{
  const row=document.createElement("article");row.className="inbox-chat-row"+(Number(t.unread_count||0)>0?" has-unread":"");
  const avatar=document.createElement("span");avatar.className="inbox-avatar";avatar.textContent=(t.customer_name||"C").trim().charAt(0).toUpperCase();
  const body=document.createElement("span");body.className="inbox-chat-body";
  const first=document.createElement("span");first.className="inbox-chat-first";
  const name=document.createElement("strong");name.textContent=t.customer_name||"Customer";
  const when=document.createElement("time");when.textContent=shortDate(isTrash?t.deleted_at:t.updated_at);
  first.append(name,when);
  const business=document.createElement("span");business.className="inbox-business-name";business.textContent=t.business_name||"Business account";
  const plan=document.createElement("span");plan.className="inbox-plan-badge";plan.textContent=planName(t.plan_code);
  const planLine=document.createElement("span");planLine.className="inbox-plan-line";planLine.append(business,plan);
  const second=document.createElement("span");second.className="inbox-chat-second";
  const preview=document.createElement("span");preview.className="inbox-chat-subject";preview.textContent=t.last_message||t.subject||"Support conversation";
  const count=document.createElement("span");count.className="inbox-unread-badge";count.textContent=Number(t.unread_count||0)>0?String(t.unread_count):"";count.hidden=isTrash||Number(t.unread_count||0)===0;
  second.append(preview,count);
  const third=document.createElement("span");third.className="inbox-chat-third";third.textContent=[t.subject,t.support_reference].filter(Boolean).join(" · ");
  body.append(first,planLine,second,third);
  const open=document.createElement("a");open.className="inbox-open-link";open.href="support-chat.html?id="+encodeURIComponent(t.id);open.textContent=isTrash?"Open":"Open chat";
  const actions=document.createElement("details");actions.className="inbox-row-menu";
  const summary=document.createElement("summary");summary.textContent="⋯";summary.setAttribute("aria-label","Conversation actions");actions.append(summary);
  const menu=document.createElement("span");menu.className="inbox-row-menu-items";
  if(isTrash){
   menu.append(makeButton("Restore",async()=>{if(!await confirmAction("Restore this conversation to the inbox?","Restore"))return;try{await runAction("set_support_conversation_deleted",{p_request_id:t.id,p_deleted:false});await refresh();}catch(e){notice(e.message||"Could not restore conversation.",true);}}));
  }else{
   menu.append(makeButton(currentView==="archived"?"Unarchive":"Archive",async()=>{try{await runAction("set_support_conversation_archive",{p_request_id:t.id,p_archived:currentView!=="archived"});await refresh();}catch(e){notice(e.message||"Could not update conversation.",true);}}));
   menu.append(makeButton("Mark as unread",async()=>{try{await runAction("set_support_conversation_unread",{p_request_id:t.id});await refresh();}catch(e){notice(e.message||"Could not mark conversation unread.",true);}}));
   menu.append(makeButton("Delete",async()=>{if(!await confirmAction("Move this conversation to Trash? It will remain in Trash for 30 days before permanent deletion.","Delete"))return;try{await runAction("set_support_conversation_deleted",{p_request_id:t.id,p_deleted:true});await refresh();}catch(e){notice(e.message||"Could not move conversation to Trash.",true);}},"danger"));
  }
  actions.append(menu);row.append(avatar,body,open,actions);root.append(row);
 });
 $("visibleCount").textContent="Showing "+shown.length+" of "+items.length+" conversations";
 $("seeMore").hidden=items.length<=5;
 $("seeMore").textContent=displayLimit>=items.length?"See less":"See more ("+(items.length-Math.min(displayLimit,items.length))+" more)";
}
async function runAction(name,args){const {error}=await supabase.rpc(name,args);if(error)throw error;notice("Conversation updated.");}
async function refresh(){
 currentView=$("statusFilter").value||"";
 if(currentView==="trash"){const {data,error}=await supabase.rpc("get_support_trash");if(error)throw error;trashItems=Array.isArray(data)?data:[];}
 else{const {data,error}=await supabase.rpc("get_support_inbox",{p_status:currentView||null});if(error)throw error;allItems=Array.isArray(data)?data:[];}
 render();
}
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
 $("statusFilter").addEventListener("change",()=>{displayLimit=5;refresh().catch(e=>notice(e.message,true));});
 $("conversationSearch").addEventListener("input",()=>{displayLimit=5;render();});
 $("seeMore").addEventListener("click",()=>{const q=($("conversationSearch").value||"").trim().toLowerCase();const source=currentView==="trash"?trashItems:allItems;const filtered=source.filter(t=>[t.customer_name,t.customer_email,t.subject,t.business_name,t.support_reference,t.last_message].join(" ").toLowerCase().includes(q));displayLimit=displayLimit>=filtered.length?5:displayLimit+5;render();});
 $("aiToggle").addEventListener("click",toggleAi);
 await Promise.all([refresh(),refreshAiControl()]);
 refreshTimer=window.setInterval(()=>refresh().catch(e=>notice(e.message,true)),10000);
}
window.addEventListener("pagehide",()=>{if(refreshTimer)clearInterval(refreshTimer);});
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>notice(e.message||"Founder support access is required.",true)),{once:true});else init().catch(e=>notice(e.message||"Founder support access is required.",true));
})();