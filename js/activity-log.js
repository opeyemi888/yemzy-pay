(function(){
"use strict";
const KEY="yemzy_pay_selected_business_id",LIMIT=100;
const $=id=>document.getElementById(id);
let supabase=null,businessId=null,offset=0,loading=false,hasMore=true;
function status(title,message,isError=false){const box=$("auditStatus");box.hidden=false;$("auditContent").hidden=true;box.replaceChildren();const h=document.createElement("strong");h.textContent=title;box.append(h,document.createTextNode(message));box.setAttribute("role",isError?"alert":"status");}
function make(tag,cls,txt){const n=document.createElement(tag);if(cls)n.className=cls;if(txt!==undefined)n.textContent=txt;return n;}
function title(action){
 const labels={"team.member_invited":"Team invitation created","team.member_removed":"Team member removed","team.member_role_replaced":"Team role changed","team.invitation_revoked":"Team invitation revoked","role.created":"Custom role created","employee.created":"Employee registered","employee.updated":"Employee record updated","employee.archived":"Employee archived","employee.restored":"Employee restored","bulk_import.approval_submitted":"Spreadsheet submitted for approval","approval_approve":"Spreadsheet approved","approval_reject":"Spreadsheet rejected","payroll.created":"Payroll draft created","payroll.updated":"Payroll draft updated","payroll.approved":"Payroll approved","payroll.released":"Payroll released"};
 if(labels[action])return labels[action];
 return String(action||"Business activity").replace(/[._]+/g," ").replace(/\b\w/g,x=>x.toUpperCase());
}
function detailLine(row){
 const d=row.details||{};
 if(row.event_source==="bank_details"&&d.account_number_last4)return "Bank account details changed · ending "+d.account_number_last4;
 if(row.event_source==="employee_salary"){
  const fmt=value=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",minimumFractionDigits:2,maximumFractionDigits:2}).format(Number(value||0)/100);
  if(d.old_salary_kobo!==undefined||d.new_salary_kobo!==undefined)return "Salary changed: "+fmt(d.old_salary_kobo)+" → "+fmt(d.new_salary_kobo);
  return "Employee salary or pay schedule history updated.";
 }
 if(row.event_source==="bulk_employee_import")return "Bulk spreadsheet activity recorded.";
 if(d.before||d.after){
  const before=d.before||{},after=d.after||{};
  const labels={full_name:"employee name",email:"email",phone:"phone number",job_title:"job title",department_id:"department",status:"status",salary_kobo:"salary",pay_frequency:"pay frequency",name:"business name",address:"business address",city:"city",state:"state",industry:"industry",company_size:"company size",verification_status:"verification status",plan_code:"subscription plan"};
  const changed=[...new Set([...Object.keys(before),...Object.keys(after)])].filter(key=>JSON.stringify(before[key])!==JSON.stringify(after[key])).map(key=>labels[key]||key.replaceAll("_"," "));
  if(changed.length)return "Updated: "+changed.join(", ");
 }
 if(row.reason)return row.reason;
 return row.entity_type?String(row.entity_type).replaceAll("_"," "):"Business record updated.";
}
function appendRows(rows){
 const host=$("auditList");
 rows.forEach(row=>{
  const card=make("article","control-item"),main=make("div","control-item-main");
  main.append(make("strong","",title(row.action)));
  main.append(make("p","",(row.actor_name||"Business user")+" · "+new Date(row.created_at).toLocaleString()));
  main.append(make("p","",detailLine(row)));
  if(row.reason)main.append(make("p","","Reason: "+row.reason));
  main.append(make("span","control-pill",String(row.event_source||"business").replaceAll("_"," ")));
  card.append(main);host.append(card);
 });
}
async function load(reset){
 if(loading||(!hasMore&&!reset))return;loading=true;
 $("loadOlderAudit").disabled=true;
 try{
  if(reset){offset=0;hasMore=true;$("auditList").replaceChildren();}
  const {data,error}=await supabase.rpc("get_business_audit_trail",{p_business_id:businessId,p_limit:LIMIT,p_offset:offset});
  if(error)throw error;
  const batch=Array.isArray(data)?data:[];
  appendRows(batch);offset+=batch.length;hasMore=batch.length===LIMIT;
  $("loadOlderAudit").hidden=!hasMore;
  if(offset===0)$("auditList").append(make("div","control-empty","No business activity has been recorded yet."));
  $("auditContent").hidden=false;$("auditStatus").hidden=true;
 }finally{loading=false;$("loadOlderAudit").disabled=false;}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Secure sign-in is unavailable. Please sign in again.");
 const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();
 const {data:userData,error:userError}=await supabase.auth.getUser();if(userError||!userData.user)throw new Error("Your session has expired. Please sign in again.");
 const {data:businesses,error:businessError}=await supabase.rpc("get_my_businesses");if(businessError||!Array.isArray(businesses))throw new Error("We couldn't load your business access.");
 const stored=localStorage.getItem(KEY+":"+userData.user.id)||localStorage.getItem(KEY);
 const selected=businesses.find(x=>x.business_id===stored)||businesses[0];if(!selected)throw new Error("Register or select a business before opening audit history.");
 if(selected.member_role!=="owner")throw new Error("Activity and audit logs are restricted to the business owner.");
 businessId=selected.business_id;
 const {data:entitlements,error:entitlementError}=await supabase.rpc("get_business_entitlements",{p_business_id:businessId});if(entitlementError)throw entitlementError;
 if(!entitlements?.features?.["security.audit_trails"]?.enabled)throw new Error("Activity and audit logs are included with Business/Enterprise.");
 await load(true);
}
$("refreshAudit").addEventListener("click",()=>load(true).catch(e=>status("Audit history unavailable",e.message,true)));
$("loadOlderAudit").addEventListener("click",()=>load(false).catch(e=>status("Could not load older activity",e.message,true)));
init().catch(e=>status("Audit history unavailable",e.message||"We couldn't load audit history.",true));
})();