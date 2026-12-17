(function(){
"use strict";
const $=id=>document.getElementById(id);
const key="yemzy_pay_selected_business_id";
function status(title,detail,error){const box=$("toolsStatus");box.replaceChildren();const strong=document.createElement("strong");strong.textContent=title;box.append(strong,document.createTextNode(detail));box.style.borderColor=error?"#F1C9CC":"";box.style.color=error?"#A82028":"";}
async function init(){
 try{
  const auth=window.YemzyAuth;if(!auth)throw Error("Secure sign-in is unavailable. Refresh and sign in again.");
  await auth.requireAuth();const db=auth.getSupabaseClient();
  const {data:userData,error:userError}=await db.auth.getUser();if(userError||!userData.user)throw Error("Your session has expired. Please sign in again.");
  const {data:bs,error:be}=await db.rpc("get_my_businesses");if(be)throw be;
  const stored=localStorage.getItem(key+":"+userData.user.id)||localStorage.getItem(key);const business=(bs||[]).find(x=>x.business_id===stored)||(bs||[])[0];
  if(!business)throw Error("No business is available for this account.");
  const [{data:e,error:ee},{data:p,error:pe}]=await Promise.all([
   db.rpc("get_business_entitlements",{p_business_id:business.business_id}),
   db.rpc("get_my_business_permissions",{p_business_id:business.business_id})
  ]);
  if(ee)throw ee;if(pe&&business.member_role!=="owner")throw pe;
  const features=e?.features||{},permissions=new Set((p||[]).map(x=>x.permission_key)),owner=business.member_role==="owner";
  const config=features["payroll.bulk_workspace"]?.config||{};
  const canManageEmployees=owner||permissions.has("employees.manage");
  const canUseBulk=owner||["employees.manage","salary.manage","salary.view"].every(x=>permissions.has(x));
  const canApproveImports=owner||["employees.bulk_import.approve","employees.manage","salary.manage","salary.view"].every(x=>permissions.has(x));
  const rules={
   bulk:!!features["employees.bulk_import_export"]?.enabled&&canUseBulk,
   approvals:!!features["employees.bulk_approval_workflow"]?.enabled&&["employees.bulk_import.approve","employees.manage","salary.manage","salary.view"].every(x=>permissions.has(x)),
   errors:!!features["employees.bulk_error_reports"]?.enabled&&canManageEmployees,
   overview:!!config.business_overview&&config.business_overview!=="none"&&(owner||permissions.has("employees.view")),
   payrollReports:owner&&!!config.financial_reports&&config.financial_reports!=="none",
   analytics:!!features["reports.executive_intelligence"]?.enabled&&!!features["workforce.advanced_management"]?.enabled&&permissions.has("reports.view"),
   audit:!!features["security.audit_trails"]?.enabled&&owner,
   team:owner||permissions.has("team.view")||permissions.has("team.manage"),
   support:e?.plan_code==="business"&&!!features["enterprise.account_management"]?.enabled
  };
  let visible=0;
  document.querySelectorAll("[data-tool]").forEach(card=>{const allowed=!!rules[card.dataset.tool];card.hidden=!allowed;if(allowed)visible++});
  document.querySelectorAll(".tool-group").forEach(group=>{group.hidden=!Array.from(group.querySelectorAll("[data-tool]")).some(card=>!card.hidden);});
  $("toolsEmpty").classList.toggle("show",visible===0);
  $("toolsGrid").hidden=visible===0;
  status("You're in "+(e?.plan_name||"your business")+" workspace","Showing "+visible+" tool"+(visible===1?"":"s")+" available to your plan and role.");
 }catch(error){status("Business tools unavailable",error.message||"We couldn't confirm your access.",true);$("toolsGrid").hidden=true;}
}
init();
})();