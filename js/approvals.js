(function(){
"use strict";
const KEY="yemzy_pay_selected_business_id";
const statusBox=document.getElementById("approvalStatus");
const content=document.getElementById("approvalContent");
let supabase=null,businessId=null,rows=[];
const reviewedBatchIds=new Set();
const $=id=>document.getElementById(id);
function status(title,message,isError=false){
 statusBox.hidden=false;content.hidden=true;statusBox.replaceChildren();
 const strong=document.createElement("strong");strong.textContent=title;
 const copy=document.createTextNode(message);statusBox.append(strong,copy);
 statusBox.setAttribute("role",isError?"alert":"status");
}
function note(message,isError=false){
 statusBox.hidden=false;statusBox.setAttribute("role",isError?"alert":"status");
 statusBox.replaceChildren(document.createTextNode(message));
}
function make(tag,className,text){
 const node=document.createElement(tag);if(className)node.className=className;if(text!==undefined)node.textContent=text;return node;
}
function dateText(value){const d=new Date(value);return Number.isNaN(d.getTime())?"Date unavailable":d.toLocaleString();}
function salaryText(kobo){return kobo===null||kobo===undefined?"—":new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(kobo)/100);}
function previewTable(data){
 const box=make("div","approval-preview");
 const heading=make("div","approval-preview-heading");
 heading.append(make("strong","",data.title||"Employee spreadsheet"));
 heading.append(make("p","","Review "+Number(data.row_count||0)+" employee rows before making a decision. Full bank account numbers are never shown."));
 box.append(heading);
 const wrap=make("div","control-table-wrap approval-preview-table"),table=make("table","control-table");
 const thead=make("thead",""),headRow=make("tr","");
 ["Row","Employee","Email / phone","Job / department","Salary","Pay schedule","Bank details"].forEach(label=>headRow.append(make("th","",label)));
 thead.append(headRow);table.append(thead);
 const tbody=make("tbody","");
 (data.rows||[]).forEach(row=>{
  const tr=make("tr","");
  const frequency=row.pay_frequency==="custom"?[row.custom_interval_value,row.custom_interval_unit].filter(Boolean).join(" "):String(row.pay_frequency||"—").replaceAll("_"," ");
  const bank=[row.bank_name,row.bank_account_name,row.bank_account_last4?"•••• "+row.bank_account_last4:null].filter(Boolean).join(" · ")||"Not supplied";
  [row.row_number,row.full_name||"—",[row.email,row.phone].filter(Boolean).join(" · ")||"—",[row.job_title,row.department].filter(Boolean).join(" · ")||"—",salaryText(row.salary_kobo),frequency,bank].forEach(value=>tr.append(make("td","",String(value??"—"))));
  tbody.append(tr);
 });
 if(!(data.rows||[]).length){const tr=make("tr","");const td=make("td","","No employee rows were found in this submission.");td.colSpan=7;tr.append(td);tbody.append(tr);}
 table.append(tbody);wrap.append(table);box.append(wrap);return box;
}
function render(){
 $("pendingCount").textContent=rows.filter(x=>x.status==="pending").length;
 $("approvedCount").textContent=rows.filter(x=>x.status==="approved").length;
 $("rejectedCount").textContent=rows.filter(x=>x.status==="rejected").length;
 const host=$("approvalList");host.replaceChildren();
 const ordered=[...rows].sort((a,b)=>(a.status==="pending"?0:1)-(b.status==="pending"?0:1)||new Date(b.submitted_at)-new Date(a.submitted_at));
 if(!ordered.length){host.append(make("div","control-empty","There are no import submissions yet."));return;}
 ordered.forEach(item=>{
  const card=make("article","control-item approval-item"),main=make("div","control-item-main");
  main.append(make("strong","","Employee import · "+(item.title|| (item.status==="pending"?"Awaiting approval":item.status))));
  main.append(make("p","","Submitted "+dateText(item.submitted_at)+" · Review the saved spreadsheet before deciding."));
  if(item.decided_at)main.append(make("p","","Decision recorded "+dateText(item.decided_at)));
  if(item.decision_reason)main.append(make("p","","Reason: "+item.decision_reason));
  main.append(make("span","control-pill",String(item.status||"unknown").replaceAll("_"," ")));
  card.append(main);
  if(item.status==="pending"){
   const actions=make("div","control-item-actions");
   const review=make("button","control-button","Review spreadsheet");review.type="button";review.dataset.batch=item.batch_id;review.dataset.review="true";
   const approve=make("button","control-button primary","Approve & register");approve.type="button";approve.dataset.batch=item.batch_id;approve.dataset.decision="approve";approve.disabled=true;
   const reject=make("button","control-button danger","Reject");reject.type="button";reject.dataset.batch=item.batch_id;reject.dataset.decision="reject";reject.disabled=true;
   actions.append(review,approve,reject);card.append(actions);
  }
  host.append(card);
 });
}
async function load(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Secure sign-in is unavailable. Please sign in again.");
 const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();
 const {data:userData,error:userError}=await supabase.auth.getUser();if(userError||!userData.user)throw new Error("Your session has expired. Please sign in again.");
 const {data:businesses,error:businessError}=await supabase.rpc("get_my_businesses");if(businessError||!Array.isArray(businesses))throw new Error("We couldn't load your business access.");
 const stored=localStorage.getItem(KEY+":"+userData.user.id)||localStorage.getItem(KEY);
 const selected=businesses.find(x=>x.business_id===stored)||businesses[0];if(!selected)throw new Error("Register or select a business before opening approvals.");
 businessId=selected.business_id;
 const {data:entitlements,error:entitlementError}=await supabase.rpc("get_business_entitlements",{p_business_id:businessId});if(entitlementError)throw entitlementError;
 if(!entitlements?.features?.["employees.bulk_approval_workflow"]?.enabled)throw new Error("Import approvals are available on the Business/Enterprise plan.");
 const {data:permissions,error:permissionError}=await supabase.rpc("get_my_business_permissions",{p_business_id:businessId});if(permissionError)throw permissionError;
 const keys=new Set((permissions||[]).map(x=>x.permission_key));
 const required=["employees.bulk_import.approve","employees.manage","salary.manage","salary.view"];
 const missing=required.filter(x=>!keys.has(x));
 if(missing.length)throw new Error("Your role needs approval, employee management, salary management and salary viewing permissions to decide import submissions.");
 await refresh();
 content.hidden=false;statusBox.hidden=true;
}
async function refresh(){
 const {data,error}=await supabase.rpc("list_bulk_employee_import_approvals",{p_business_id:businessId});if(error)throw error;
 reviewedBatchIds.clear();rows=Array.isArray(data)?data:[];render();
}
async function preview(batch,button){
 const card=button.closest(".approval-item");
 const existing=card.querySelector(".approval-preview");
 if(existing){existing.hidden=!existing.hidden;button.textContent=existing.hidden?"Show preview":"Hide preview";return;}
 button.disabled=true;button.textContent="Loading preview…";
 try{
  const {data,error}=await supabase.rpc("get_bulk_employee_import_approval_preview",{p_business_id:businessId,p_batch_id:batch});
  if(error)throw error;
  const box=previewTable(data||{});
  const actions=card.querySelector(".control-item-actions");card.insertBefore(box,actions);
  reviewedBatchIds.add(batch);
  card.querySelector('[data-decision="approve"]').disabled=false;
  card.querySelector('[data-decision="reject"]').disabled=false;
  button.disabled=false;button.textContent="Hide preview";
 }catch(e){note(e.message||"The spreadsheet preview could not be loaded.",true);button.disabled=false;button.textContent="Review spreadsheet";}
}
async function decide(batch,decision,button){
 if(!reviewedBatchIds.has(batch)){note("Review the spreadsheet before approving or rejecting it.",true);return;}
 if(decision==="approve"&&!window.confirm("Approve this reviewed spreadsheet and register its valid employee rows?"))return;
 let reason="";
 if(decision==="reject"){
  reason=window.prompt("Enter a reason for rejecting this import (at least 8 characters):");
  if(reason===null)return;
  if(reason.trim().length<8){note("Please provide a rejection reason of at least 8 characters.",true);return;}
 }
 button.disabled=true;button.textContent=decision==="approve"?"Registering…":"Rejecting…";
 try{
  const {data,error}=await supabase.rpc("decide_bulk_employee_import_approval",{p_business_id:businessId,p_batch_id:batch,p_decision:decision,p_reason:reason.trim()||null});
  if(error)throw error;
  await refresh();
  note(decision==="approve"?"Import approved. "+Number(data?.registration?.created_count||0)+" employees registered.":"Import rejected. The submitter can revise the spreadsheet.");
 }catch(e){note(e.message||"The decision could not be saved.",true);button.disabled=false;button.textContent=decision==="approve"?"Approve & register":"Reject";}
}
$("refreshApprovals").addEventListener("click",()=>refresh().catch(e=>note(e.message,true)));
$("approvalList").addEventListener("click",e=>{
 const reviewButton=e.target.closest("button[data-batch][data-review]");
 if(reviewButton){preview(reviewButton.dataset.batch,reviewButton);return;}
 const button=e.target.closest("button[data-batch][data-decision]");if(!button)return;
 decide(button.dataset.batch,button.dataset.decision,button);
});
load().catch(e=>status("Approvals unavailable",e.message||"We couldn't load the approval inbox.",true));
})();