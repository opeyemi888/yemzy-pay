(function(){
"use strict";
const $=id=>document.getElementById(id),KEY="yemzy_pay_selected_business_id";
let supabase,business,rows=[],offset=0,canCancelDrafts=false;const limit=25;
function date(s){return new Date(s+"T00:00:00").toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"});}
function money(k){return new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(k||0)/100);}
function askCancelReason(run){
 return new Promise(resolve=>{
  const overlay=document.createElement("div");overlay.className="payroll-cancel-overlay";
  const panel=document.createElement("section");panel.className="payroll-cancel-modal";panel.setAttribute("role","dialog");panel.setAttribute("aria-modal","true");panel.setAttribute("aria-labelledby","cancelPayrollTitle");
  const icon=document.createElement("div");icon.className="payroll-cancel-icon";icon.textContent="!";
  const title=document.createElement("h2");title.id="cancelPayrollTitle";title.textContent="Cancel payroll draft?";
  const intro=document.createElement("p");intro.className="payroll-cancel-intro";intro.textContent="This will cancel the entire payroll run and release its employees for a new payroll. The cancelled record will remain in payroll history for audit purposes.";
  const period=document.createElement("div");period.className="payroll-cancel-period";period.textContent=(run.pay_frequency||"Payroll")+" · "+date(run.period_start)+" – "+date(run.period_end);
  const label=document.createElement("label");label.className="payroll-cancel-label";label.textContent="Reason for cancellation";
  const area=document.createElement("textarea");area.className="payroll-cancel-reason";area.rows=3;area.maxLength=500;area.placeholder="Tell us why this payroll is being cancelled…";area.setAttribute("aria-describedby","cancelReasonHint");
  const hint=document.createElement("small");hint.id="cancelReasonHint";hint.className="payroll-cancel-hint";hint.textContent="At least 10 characters. This reason will be saved in the audit log.";
  const count=document.createElement("small");count.className="payroll-cancel-count";count.textContent="0 / 500";
  const field=document.createElement("div");field.className="payroll-cancel-field";field.append(label,area,hint,count);
  const error=document.createElement("p");error.className="payroll-cancel-error";error.setAttribute("role","alert");error.hidden=true;
  const actions=document.createElement("div");actions.className="payroll-cancel-actions";
  const back=document.createElement("button");back.type="button";back.className="payroll-cancel-back";back.textContent="Keep draft";
  const confirm=document.createElement("button");confirm.type="button";confirm.className="payroll-cancel-confirm";confirm.textContent="Cancel entire payroll";confirm.disabled=true;
  actions.append(back,confirm);panel.append(icon,title,intro,period,field,error,actions);overlay.append(panel);document.body.append(overlay);
  let settled=false;const finish=value=>{if(settled)return;settled=true;document.removeEventListener("keydown",onKey);overlay.remove();resolve(value);};
  const onKey=e=>{if(e.key==="Escape")finish(null);};
  area.addEventListener("input",()=>{count.textContent=area.value.length+" / 500";confirm.disabled=area.value.trim().length<10;error.hidden=true;});
  back.addEventListener("click",()=>finish(null));
  overlay.addEventListener("click",e=>{if(e.target===overlay)finish(null);});
  confirm.addEventListener("click",()=>{const value=area.value.trim();if(value.length<10){error.textContent="Please enter at least 10 characters.";error.hidden=false;return;}finish(value);});
  document.addEventListener("keydown",onKey);requestAnimationFrame(()=>area.focus());
 });
}
async function cancelDraft(run,button){
 const reason=await askCancelReason(run);if(reason===null)return;
 button.disabled=true;button.textContent="Cancelling…";$("historyMessage").textContent="";
 try{
  const {error}=await supabase.rpc("cancel_payroll_draft",{p_business_id:business.business_id,p_payroll_run_id:run.id,p_reason:reason});
  if(error)throw error;
  rows=[];offset=0;await loadMore();
  $("historyMessage").textContent="Entire payroll draft cancelled. Its employees are now available for a new payroll.";
 }catch(e){$("historyMessage").textContent=e.message||"Could not cancel this payroll draft.";button.disabled=false;button.textContent="Cancel draft";}
}
function render(){
 const box=$("historyList");box.replaceChildren();const q=$("historySearch").value.trim().toLowerCase(),status=$("statusFilter").value;
 const filtered=rows.filter(r=>(!status||r.status===status)&&(!q||[r.period_start,r.period_end,r.status,r.pay_frequency].some(v=>String(v||"").toLowerCase().includes(q))));
 if(!filtered.length){const empty=document.createElement("div");empty.className="employee-picker-empty";empty.textContent="No payroll records match this filter.";box.append(empty);return;}
 filtered.forEach(r=>{
  const row=document.createElement("div");row.className="history-row";
  const main=document.createElement("div");main.className="history-row-main";
  const title=document.createElement("strong");title.textContent=(r.pay_frequency||"Payroll")+" · "+date(r.period_start)+" – "+date(r.period_end);
  const meta=document.createElement("small");meta.textContent="Created "+date(r.created_at.slice(0,10));main.append(title,meta);
  const amount=document.createElement("strong");amount.className="history-row-amount";amount.textContent=r.is_sandbox?"Sandbox":r.total_obligation_kobo==null?"Salary details restricted":money(r.total_obligation_kobo);
  const status=document.createElement("span");status.className="history-status"+(r.is_sandbox?" sandbox":"");status.textContent=r.is_sandbox?"Development sandbox":r.status.replaceAll("_"," ");
  const actions=document.createElement("div");actions.className="history-row-actions";
  const link=document.createElement("a");link.className="history-open";link.href="payroll-detail.html?run="+encodeURIComponent(r.id);link.textContent="Open →";actions.append(link);
  if(canCancelDrafts&&["draft","rejected"].includes(r.status)){
   const cancel=document.createElement("button");cancel.type="button";cancel.className="history-cancel";cancel.textContent="Cancel draft";cancel.addEventListener("click",()=>cancelDraft(r,cancel));actions.append(cancel);
  }
  row.append(main,amount,status,actions);box.append(row);
 });
}
async function loadMore(){const {data,error}=await supabase.rpc("get_payroll_history",{p_business_id:business.business_id,p_limit:limit,p_offset:offset});if(error)throw error;const next=Array.isArray(data)?data:[];rows=rows.concat(next);offset+=next.length;$("loadMore").hidden=next.length<limit;render();}
async function init(){
 const auth=window.YemzyAuth,session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();const {data:bs,error}=await supabase.rpc("get_my_businesses");if(error||!Array.isArray(bs)||!bs.length)throw new Error("Business access could not be confirmed.");
 const scoped=KEY+":"+session.user.id,saved=localStorage.getItem(scoped)||localStorage.getItem(KEY);business=bs.find(b=>b.business_id===saved)||bs[0];localStorage.setItem(scoped,business.business_id);
 if(business.verification_status!=="verified"){const {data:preview,error:previewError}=await supabase.rpc("is_dev_payroll_preview",{p_business_id:business.business_id});let allowed=!previewError&&preview===true;if(!allowed){const {data:workflowTest,error:workflowTestError}=await supabase.rpc("is_dev_payroll_workflow_test",{p_business_id:business.business_id});allowed=!workflowTestError&&workflowTest===true;}if(!allowed){location.replace("dashboard.html#payroll-locked");return;}}
 if(business.member_role==="owner")canCancelDrafts=true;
 else{
  const {data:permissionRows,error:permissionError}=await supabase.rpc("get_my_business_permissions",{p_business_id:business.business_id});if(permissionError)throw permissionError;
  const keys=new Set((permissionRows||[]).map(x=>x.permission_key));const canViewAll=keys.has("payroll.view"),canViewOwn=keys.has("payroll.prepare")&&keys.has("salary.view");
  if(!canViewAll&&!canViewOwn)throw new Error("Your role does not include permission to view payroll history or your own payroll work.");
  canCancelDrafts=keys.has("payroll.prepare");
 }
 $("statusFilter").value=new URLSearchParams(location.search).get("status")||"";
 $("historySearch").addEventListener("input",render);$("statusFilter").addEventListener("change",render);
 $("loadMore").addEventListener("click",()=>loadMore().catch(e=>$("historyMessage").textContent=e.message));
 await loadMore();
 const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");
 btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});
 overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>$("historyMessage").textContent=e.message),{once:true});else init().catch(e=>$("historyMessage").textContent=e.message);
})();