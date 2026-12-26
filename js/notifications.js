(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase=null,business=null,items=[];
function message(text,isError){const el=$("notificationMessage");el.hidden=!text;el.textContent=text||"";el.classList.toggle("error",!!isError);}
function dateLabel(value){const d=new Date(value);return Number.isNaN(d.getTime())?"":d.toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short"});}
function typeLabel(value){return String(value||"Notification").replaceAll("_"," ").replace(/\b\w/g,c=>c.toUpperCase());}
function render(unreadCount){
 const root=$("notificationList");root.replaceChildren();$("unreadSummary").textContent=unreadCount+" unread notification"+(unreadCount===1?"":"");$("markAllRead").disabled=unreadCount===0;
 if(!items.length){const empty=document.createElement("div");empty.className="empty";empty.textContent="You're all caught up. New business activity will appear here.";root.append(empty);return;}
 items.forEach(item=>{const card=document.createElement("article");card.className="item"+(item.read_at?"":" unread");const head=document.createElement("div");head.className="item-head";const title=document.createElement("h2");title.textContent=item.title||typeLabel(item.notification_type);const type=document.createElement("span");type.className="meta";type.textContent=typeLabel(item.notification_type);head.append(title,type);const body=document.createElement("p");body.textContent=item.body||"";const date=document.createElement("span");date.className="meta";date.textContent=dateLabel(item.created_at);card.append(head,body,date);if(item.payload?.payroll_run_id){const open=document.createElement("a");open.className="read-button";open.href="payroll-detail.html?run="+encodeURIComponent(item.payload.payroll_run_id);open.textContent="Open payroll";card.append(open);}if(!item.read_at){const button=document.createElement("button");button.type="button";button.className="read-button";button.textContent="Mark as read";button.addEventListener("click",()=>markOne(item.id,button));card.append(button);}root.append(card);});
}
async function refreshTeamInvitations(){
 const host=$("teamInvitationInbox");if(!host)return;
 const {data,error}=await supabase.rpc("get_my_pending_business_invitations");if(error)throw error;
 const invites=Array.isArray(data)?data:[];host.replaceChildren();host.hidden=!invites.length;
 invites.forEach(invite=>{
  const card=document.createElement("article");card.className="item unread";
  const title=document.createElement("h2");title.textContent=invite.business_name||"Team invitation";
  const detail=document.createElement("p");detail.textContent="Invited by "+(invite.inviter_name||"Business owner")+" · "+(invite.display_name||"Team member");
  const role=document.createElement("span");role.className="meta";role.textContent="Assigned role: "+(invite.role_name||"Role to be confirmed")+(invite.branch_name?" · "+invite.branch_name:"")+(invite.department_name?" · "+invite.department_name:"");
  const actions=document.createElement("div");actions.style.cssText="display:flex;gap:8px;flex-wrap:wrap";
  const accept=document.createElement("button");accept.textContent="Accept invitation";
  const reject=document.createElement("button");reject.textContent="Reject";reject.className="read-button";
  const respond=async(decision,button)=>{button.disabled=true;try{
   const {data:result,error:responseError}=await supabase.rpc("respond_to_business_invitation_v1",{p_invitation_id:invite.invitation_id,p_decision:decision});if(responseError)throw responseError;
   if(result?.status==="accepted"){try{localStorage.setItem(KEY+":"+window.currentUserId,invite.business_id);localStorage.setItem(KEY,invite.business_id);}catch(_){}window.location.reload();return;}
   await refreshTeamInvitations();await refresh();
  }catch(e){button.disabled=false;message(e.message||"Could not respond to this invitation.",true);}};
  accept.addEventListener("click",()=>respond("accepted",accept));reject.addEventListener("click",()=>respond("rejected",reject));
  actions.append(accept,reject);card.append(title,detail,role,actions);host.append(card);
 });
}
async function refresh(){
 message("");
 // Include p_before explicitly to select the cursor-based JSONB overload.
 // The legacy two-argument overload otherwise makes PostgREST resolution ambiguous.
 const {data,error}=await supabase.rpc("get_my_notifications",{p_business_id:business?.business_id||null,p_limit:50,p_before:null});
 if(error)throw error;
 items=Array.isArray(data)?data:(Array.isArray(data?.items)?data.items:[]);
 const unread=Number(data?.unread_count??items.filter(x=>!x.read_at).length);
 render(unread);
}
async function markOne(id,button){button.disabled=true;try{const {error}=await supabase.rpc("mark_my_notification_read",{p_notification_id:id});if(error)throw error;await refresh();}catch(e){button.disabled=false;message(e.message||"Could not mark this notification as read.",true);}}
async function markAll(){const button=$("markAllRead");button.disabled=true;try{const {error}=await supabase.rpc("mark_my_notifications_read",{p_business_id:business?.business_id||null});if(error)throw error;await refresh();message("All notifications marked as read.");}catch(e){button.disabled=false;message(e.message||"Could not mark notifications as read.",true);}}
async function init(){const label=$("businessLabel");try{const auth=window.YemzyAuth;if(!auth)throw new Error("Authentication is unavailable. Reload the page.");const session=await auth.requireAuth();if(!session)return;supabase=auth.getSupabaseClient();const user=await supabase.auth.getUser();window.currentUserId=user.data?.user?.id||null;const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error)throw error;const rows=Array.isArray(businesses)?businesses:(Array.isArray(businesses?.businesses)?businesses.businesses:[]);const scoped=session.user?.id?KEY+":"+session.user.id:null;const saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);business=rows.find(b=>b.business_id===saved)||rows[0]||null;if(scoped&&business?.business_id)localStorage.setItem(scoped,business.business_id);label.textContent=business?"Notifications for "+business.business_name:"Your account notifications";$("markAllRead").addEventListener("click",markAll);await refresh();await refreshTeamInvitations();}catch(e){label.textContent="Notifications could not load";throw e;}}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>message(e.message||"Could not load notifications.",true)),{once:true});else init().catch(e=>message(e.message||"Could not load notifications.",true));
})();