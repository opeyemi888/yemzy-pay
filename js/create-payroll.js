(function () {
  "use strict";
  const $ = id => document.getElementById(id);
  const KEY = "yemzy_pay_selected_business_id";
  let supabase = null, business = null, sandbox = false, employees = [], selected = new Set(), busy = false;
  const fmt = value => new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:2}).format(Number(value||0)/100);
  const today = () => { const d=new Date(); return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-"+String(d.getDate()).padStart(2,"0"); };
  const monthStart = () => { const d=new Date(); return d.getFullYear()+"-"+String(d.getMonth()+1).padStart(2,"0")+"-01"; };
  function showError(message){$("createError").textContent=message||"";}
  function currentFrequency(){return $("payFrequency").value;}
  function eligibleEmployees(){const f=currentFrequency();return employees.filter(e=>e.status==="active" && e.pay_frequency===f && (f!=="custom" || (Number(e.custom_interval_value)===Number($("customIntervalValue").value) && e.custom_interval_unit===$("customIntervalUnit").value)));}
  function selectAllEligible(){selected.clear();eligibleEmployees().forEach(e=>selected.add(e.id));}
  function renderEmployees(){
    const query=$("employeeSearch").value.trim().toLowerCase();
    const list=$("employeeList");list.replaceChildren();
    const eligible=eligibleEmployees();
    eligible.forEach(employee=>{
      if(query && !String(employee.full_name).toLowerCase().includes(query))return;
      const label=document.createElement("label");label.className="payroll-employee-option";
      const check=document.createElement("input");check.type="checkbox";check.checked=selected.has(employee.id);
      check.addEventListener("change",()=>{if(check.checked)selected.add(employee.id);else selected.delete(employee.id);updateSummary();});
      const meta=document.createElement("span");meta.className="payroll-employee-meta";
      const name=document.createElement("strong");name.textContent=employee.full_name;
      const sub=document.createElement("small");sub.textContent=[employee.job_title,employee.department,employee.pay_frequency].filter(Boolean).join(" · ");
      meta.append(name,sub);
      const salary=document.createElement("span");salary.className="payroll-employee-salary";salary.textContent=fmt(employee.salary_kobo);
      label.append(check,meta,salary);list.append(label);
    });
    if(!list.children.length){const empty=document.createElement("div");empty.className="employee-picker-empty";empty.textContent=eligible.length?"No employees match your search.":"No active employees use this pay frequency. Choose another frequency or update employee pay settings.";list.append(empty);}
    $("employeeCount").textContent=eligible.length+" eligible employee(s) for this pay frequency.";
    updateSummary();
  }
  function updateSummary(){
    const eligible=eligibleEmployees();let count=0,total=0;
    eligible.forEach(e=>{if(selected.has(e.id)){count++;total+=Number(e.salary_kobo||0);}});
    $("selectedCount").textContent=String(count);$("salaryTotal").textContent=fmt(total);
    $("createDraftButton").disabled=busy||count===0;
  }
  async function init(){
    const auth=window.YemzyAuth;if(!auth){location.replace("login.html");return;}
    const session=await auth.requireAuth();if(!session)return;
    supabase=auth.getSupabaseClient();
    const {data:businesses,error}=await supabase.rpc("get_my_businesses");
    if(error||!Array.isArray(businesses)||!businesses.length){showError("No business is available for this account.");return;}
    const userId=session.user?.id, scoped=userId?KEY+":"+userId:null;
    const saved=(scoped&&localStorage.getItem(scoped))||localStorage.getItem(KEY);
    business=businesses.find(b=>b.business_id===saved)||businesses[0];
    if(scoped)localStorage.setItem(scoped,business.business_id);
    if(business.member_role!=="owner"){showError("Only the business owner can prepare payroll until team salary permissions are configured.");$("createDraftButton").disabled=true;return;}
    if(business.verification_status!=="verified"){
      const {data,error:previewError}=await supabase.rpc("is_dev_payroll_preview",{p_business_id:business.business_id});
      if(previewError||data!==true){showError("Business verification is required before preparing payroll.");$("createDraftButton").disabled=true;return;}
      sandbox=true;$("previewBanner").hidden=false;
    }
    const {data:rows,error:employeeError}=await supabase.rpc("list_employees_owner",{p_business_id:business.business_id});
    if(employeeError){showError("We couldn't securely load employee salary details.");return;}
    employees=(Array.isArray(rows)?rows:[]).filter(e=>!e.archived_at&&e.status==="active");
    $("periodStart").value=monthStart();$("periodEnd").value=today();
    $("payFrequency").addEventListener("change",()=>{const custom=currentFrequency()==="custom";$("customValueField").hidden=!custom;$("customUnitField").hidden=!custom;selectAllEligible();renderEmployees();});
    ["customIntervalValue","customIntervalUnit"].forEach(id=>$(id).addEventListener("change",()=>{selectAllEligible();renderEmployees();}));
    $("employeeSearch").addEventListener("input",renderEmployees);
    $("selectAllButton").addEventListener("click",()=>{eligibleEmployees().forEach(e=>selected.add(e.id));renderEmployees();});
    $("clearAllButton").addEventListener("click",()=>{selected.clear();renderEmployees();});
    $("createDraftButton").addEventListener("click",createDraft);
    selectAllEligible();
    renderEmployees();
    const menu=document.querySelector(".sidebar"),overlay=$("mobileOverlay"),btn=$("mobileMenuButton");
    btn?.addEventListener("click",()=>{menu.classList.toggle("open");overlay.hidden=!menu.classList.contains("open");btn.setAttribute("aria-expanded",String(menu.classList.contains("open")));});
    overlay?.addEventListener("click",()=>{menu.classList.remove("open");overlay.hidden=true;btn?.setAttribute("aria-expanded","false");});
  }
  async function createDraft(){
    if(busy)return;showError("");
    const start=$("periodStart").value,end=$("periodEnd").value;
    if(!start||!end||end<start){showError("Choose a valid payroll period.");return;}
    const ids=eligibleEmployees().filter(e=>selected.has(e.id)).map(e=>e.id);
    if(!ids.length){showError("Select at least one eligible employee.");return;}
    const f=currentFrequency(),custom=f==="custom";
    const payload={p_business_id:business.business_id,p_period_start:start,p_period_end:end,p_pay_frequency:f,
      p_custom_interval_value:custom?Number($("customIntervalValue").value):null,
      p_custom_interval_unit:custom?$("customIntervalUnit").value:null,p_employee_ids:ids};
    if(custom&&(!payload.p_custom_interval_value||payload.p_custom_interval_value<1)){showError("Enter a valid custom interval.");return;}
    busy=true;$("createDraftButton").disabled=true;$("createDraftButton").textContent="Creating draft…";
    try{
      const {data,error}=await supabase.rpc("create_payroll_draft",payload);
      if(error)throw error;
      location.href="payroll.html?created="+encodeURIComponent(data);
    }catch(error){showError(error.message||"We couldn't create this payroll draft. Please try again.");}
    finally{busy=false;$("createDraftButton").textContent="Create payroll draft";updateSummary();}
  }
  if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",()=>init().catch(e=>showError(e.message)),{once:true});else init().catch(e=>showError(e.message));
})();