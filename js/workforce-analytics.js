(function(){
"use strict";
const KEY="yemzy_pay_selected_business_id";
const $=id=>document.getElementById(id);
let supabase=null,businessId=null,lastReport=null;
function setStatus(title,message,isError=false){const box=$("analyticsStatus");box.hidden=false;$("analyticsContent").hidden=true;box.replaceChildren();const strong=document.createElement("strong");strong.textContent=title;box.append(strong,document.createTextNode(message));box.setAttribute("role",isError?"alert":"status");}
function el(tag,cls,txt){const n=document.createElement(tag);if(cls)n.className=cls;if(txt!==undefined)n.textContent=txt;return n;}
function money(kobo){if(kobo===null||kobo===undefined)return "Restricted by your role";return new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:0}).format(Number(kobo)/100);}
function localDateValue(date){return date.getFullYear()+"-"+String(date.getMonth()+1).padStart(2,"0")+"-"+String(date.getDate()).padStart(2,"0");}
function renderBars(id,rows,labelKey){
 const host=$(id);host.replaceChildren();if(!rows?.length){host.append(el("div","control-empty","No records for this section yet."));return;}
 const max=Math.max(1,...rows.map(x=>Number(x.employees||0)));
 rows.forEach(row=>{const wrap=el("div","control-chart-row"),label=el("span","control-chart-label",row[labelKey]||"Unassigned"),track=el("div","control-chart-track"),fill=el("div","control-chart-fill"),value=el("strong","control-chart-value",String(row.employees||0));fill.style.width=(Number(row.employees||0)/max*100)+"%";track.append(fill);wrap.append(label,track,value);host.append(wrap);});
}
function render(report){
 lastReport=report;
 $("metricTotal").textContent=Number(report.total_employees||0).toLocaleString("en-NG");
 $("metricActive").textContent=Number(report.active_employees||0).toLocaleString("en-NG");
 $("metricInactive").textContent=Number(report.inactive_employees||0).toLocaleString("en-NG");
 $("metricArchived").textContent=Number(report.archived_employees||0).toLocaleString("en-NG");
 $("metricRegistrations").textContent=Number(report.registrations_in_range||0).toLocaleString("en-NG");
 $("metricSalary").textContent=report.salary_visible?money(report.monthly_base_salary_kobo):"Restricted";
 renderBars("departmentBars",report.department_distribution||[],"department");
 renderBars("branchBars",report.branch_distribution||[],"branch");
 renderBars("frequencyBars",(report.pay_frequency_distribution||[]).map(x=>({frequency:String(x.frequency||"Unspecified").replaceAll("_"," "),employees:x.employees})),"frequency");
 const monthly=(report.monthly_registrations||[]).map(x=>({month:x.month,employees:x.employees}));
 renderBars("monthlyBars",monthly,"month");
}
async function loadReport(){
 const start=$("analyticsStart").value||null,end=$("analyticsEnd").value||null;
 if(start&&end&&start>end)throw new Error("The start date must be before the end date.");
 $("applyAnalytics").disabled=true;$("applyAnalytics").textContent="Loading…";
 try{
  const {data,error}=await supabase.rpc("get_enterprise_workforce_analytics",{p_business_id:businessId,p_start_date:start,p_end_date:end});
  if(error)throw error;
  render(data||{});$("analyticsContent").hidden=false;$("analyticsStatus").hidden=true;
 }finally{$("applyAnalytics").disabled=false;$("applyAnalytics").textContent="Apply range";}
}
async function init(){
 const auth=window.YemzyAuth;if(!auth)throw new Error("Secure sign-in is unavailable. Please sign in again.");
 const session=await auth.requireAuth();if(!session)return;
 supabase=auth.getSupabaseClient();
 const {data:userData,error:userError}=await supabase.auth.getUser();if(userError||!userData.user)throw new Error("Your session has expired. Please sign in again.");
 const {data:businesses,error:businessError}=await supabase.rpc("get_my_businesses");if(businessError||!Array.isArray(businesses))throw new Error("We couldn't load your business access.");
 const stored=localStorage.getItem(KEY+":"+userData.user.id)||localStorage.getItem(KEY);
 const selected=businesses.find(x=>x.business_id===stored)||businesses[0];if(!selected)throw new Error("Register or select a business before opening workforce analytics.");
 businessId=selected.business_id;$("analyticsBusinessName").textContent=selected.business_name+" · Workforce report";
 const {data:entitlements,error:entitlementError}=await supabase.rpc("get_business_entitlements",{p_business_id:businessId});if(entitlementError)throw entitlementError;
 if(!entitlements?.features?.["reports.executive_intelligence"]?.enabled||!entitlements?.features?.["workforce.advanced_management"]?.enabled)throw new Error("Advanced workforce analytics are available on Business/Enterprise.");
 const {data:permissions,error:permissionError}=await supabase.rpc("get_my_business_permissions",{p_business_id:businessId});if(permissionError)throw permissionError;
 if(!(permissions||[]).some(x=>x.permission_key==="reports.view"))throw new Error("Your team role does not include Reports access. Ask your business owner to update your permissions.");
 const now=new Date(),start=new Date(now.getFullYear(),now.getMonth()-11,1);
 $("analyticsStart").value=localDateValue(start);$("analyticsEnd").value=localDateValue(now);
 document.documentElement.dataset.plan="business";document.documentElement.dataset.planSource="server";
 await loadReport();
}
$("applyAnalytics").addEventListener("click",()=>loadReport().catch(e=>setStatus("Report unavailable",e.message,true)));
$("printAnalytics").addEventListener("click",()=>window.print());
$("exportAnalytics").addEventListener("click",()=>{
 if(!lastReport||!window.XLSX){setStatus("Export unavailable","Refresh the report and try again. The Excel export library is not available.",true);return;}
 const d=lastReport,wb=XLSX.utils.book_new();
 const summary=[{Metric:"Total employees",Value:d.total_employees},{Metric:"Active",Value:d.active_employees},{Metric:"Inactive",Value:d.inactive_employees},{Metric:"Archived",Value:d.archived_employees},{Metric:"Registrations in range",Value:d.registrations_in_range},{Metric:"Monthly base salary (NGN)",Value:d.salary_visible?Number(d.monthly_base_salary_kobo||0)/100:"Restricted"}];
 const add=(name,rows)=>XLSX.utils.book_append_sheet(wb,XLSX.utils.json_to_sheet(rows||[]),name);
 add("Summary",summary);add("Departments",d.department_distribution);add("Branches",d.branch_distribution);add("Pay Frequency",d.pay_frequency_distribution);add("Monthly Registrations",d.monthly_registrations);
 XLSX.writeFile(wb,"YEMZY-PAY-workforce-analytics.xlsx");
});
init().catch(e=>setStatus("Workforce analytics unavailable",e.message||"We couldn't load this report.",true));
})();