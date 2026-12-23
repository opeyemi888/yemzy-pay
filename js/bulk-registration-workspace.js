"use strict";
(() => {
 const auth=window.YemzyAuth, supabase=auth?.getSupabaseClient?.();
 const $=id=>document.getElementById(id);
 const businessKey="yemzy_pay_selected_business_id";
 let columns=[
  ["full_name","Full name","text"],["email","Email","email"],["phone","Phone","tel"],
  ["job_title","Job title","text"],["department","Department","text"],
  ["employment_type","Employment type","select",["full-time","part-time","contract"]],
  ["salary_naira","Salary (₦)","number"],["pay_frequency","Pay frequency","select",["daily","weekly","monthly","quarterly","custom"]],
  ["custom_interval_value","Custom interval","number"],["custom_interval_unit","Interval unit","select",["hours","days","weeks","months","years"]],
  ["start_date","Start date","date"],["payday_weekday","Weekly payday (1–7)","number"],
  ["payday_day_of_month","Monthly payday (1–31)","number"],["payday_month_end","Month end?","select",["false","true"]],
  ["working_days","Working days (1–7)","text"],["payday_time","Payday time","time"],["payday_timezone","Timezone","text"],
  ["bank_name","Bank name","text"],["bank_account_name","Account name","text"],["bank_account_number","Account number","text"]
 ];
 const allColumns=columns.slice();
 let business=null,plan="",capacity=0,features={},currentBatch=null,employeeLimit=null,isOwner=false,permissionKeys=new Set(),teamOptions=null,lastWorkforceAnalytics=null;
 let canManageSalary=false,canManageBankDetails=false,canAssignBranch=false;
 const grid=$("grid"),gridShell=$("gridShell");
 let sheetRows=[],selectedCell={row:0,col:0},selectionAnchor={row:0,col:0},selectedRange=null,renderStart=-1,renderEnd=-1;
 const ROW_HEIGHT=34,OVERSCAN=20;
 let gridLocked=false,restoringFocus=false;
 let branchOptions=[];
 let columnWidths=columns.map(()=>155);
 const meaningfulKeys=["full_name","email","phone","job_title","department","branch_id","salary_naira","bank_name","bank_account_name","bank_account_number"];
 function message(text,error=false){$("status").textContent=text||"";$("status").className="status "+(error?"error":"muted")}
 function notice(text,error=false){const n=$("notice");n.hidden=!text;n.textContent=text||"";n.classList.toggle("bad",error)}
 function uuid(){return crypto.randomUUID?crypto.randomUUID():Date.now()+"-"+Math.random().toString(16).slice(2)}
 function el(tag,attrs={},text=""){const node=document.createElement(tag);Object.entries(attrs).forEach(([k,v])=>node.setAttribute(k,v));node.textContent=text;return node}
 function defaults(data={}){return {branch_id:"",...data,employment_type:data.employment_type||"full-time",pay_frequency:data.pay_frequency||"monthly",custom_interval_unit:data.custom_interval_unit||"days",payday_day_of_month:data.payday_day_of_month??"1",payday_month_end:String(data.payday_month_end===true||data.payday_month_end==="true"),working_days:Array.isArray(data.working_days)?data.working_days.join(","):(data.working_days||"1,2,3,4,5"),payday_time:data.payday_time||"09:00",payday_timezone:data.payday_timezone||"Africa/Lagos"}}
 function columnLetter(index){let n=index+1,out="";while(n){const r=(n-1)%26;out=String.fromCharCode(65+r)+out;n=Math.floor((n-1)/26)}return out}
 function rawSalary(value){return String(value??"").replace(/,/g,"").trim()}
 function formatSalary(value){const raw=rawSalary(value);if(!raw)return "";const parts=raw.split(".");const whole=parts.shift();if(whole!==""&&!/^\d+$/.test(whole))return raw;const grouped=whole===""?"0":Number(whole).toLocaleString("en-NG",{maximumFractionDigits:0});return grouped+(parts.length?"."+parts.join("").slice(0,2):"")}
 function formatSalaryField(input,value){const raw=rawSalary(value),old=input.value,cursor=input.selectionStart??old.length,digitsBefore=old.slice(0,cursor).replace(/\D/g,"").length,formatted=formatSalary(raw);input.value=formatted;if(document.activeElement===input&&typeof input.setSelectionRange==="function"){let pos=0,digits=0;while(pos<formatted.length&&digits<digitsBefore){if(/\d/.test(formatted[pos]))digits++;pos++}input.setSelectionRange(pos,pos)}}
 function makeRows(count){return Array.from({length:count},()=>defaults({}))}
 function renderHeaders(){
  const row=$("headers");row.replaceChildren();row.appendChild(el("th",{class:"corner"},""));
  columns.forEach((c,i)=>{const th=el("th");th.style.width=(columnWidths[i]||155)+"px";th.append(el("span",{class:"letter"},columnLetter(i)),el("span",{class:"heading"},c[1]));row.appendChild(th)});
 }
 function renderWindow(force=false){
  if(!sheetRows.length||!capacity)return;
  const top=gridShell.scrollTop,view=gridShell.clientHeight||600,first=Math.max(0,Math.floor(top/(ROW_HEIGHT*20))*20),count=Math.ceil(view/ROW_HEIGHT)+OVERSCAN*2,last=Math.min(capacity,first+count);
  if(!force&&first===renderStart&&last===renderEnd)return;renderStart=first;renderEnd=last;
  const frag=document.createDocumentFragment(),colspan=columns.length+1;
  if(first){const tr=el("tr",{class:"spacer"}),td=el("td",{colspan:String(colspan)});td.style.height=(first*ROW_HEIGHT)+"px";tr.appendChild(td);frag.appendChild(tr)}
  for(let r=first;r<last;r++){
   const tr=el("tr",{"data-row":String(r)});tr.appendChild(el("td",{class:"row-number"},String(r+1)));
   columns.forEach((c,i)=>{const td=el("td",{"data-cell":r+":"+i});
    if(selectedRange&&r>=Math.min(selectedRange.r1,selectedRange.r2)&&r<=Math.max(selectedRange.r1,selectedRange.r2)&&i>=Math.min(selectedRange.c1,selectedRange.c2)&&i<=Math.max(selectedRange.c1,selectedRange.c2))td.classList.add("range-selected");
    if(selectedCell.row===r&&selectedCell.col===i)td.classList.add("selected");let input;
    if(c[2]==="select"){input=el("select",{"data-field":c[0],"data-row-index":String(r),"data-col-index":String(i)});c[3].forEach(v=>input.appendChild(el("option",{value:typeof v==="string"?v:v.value},typeof v==="string"?v:v.label)));input.value=String(sheetRows[r][c[0]]??"");}
    else{input=el("input",{type:c[0]==="salary_naira"?"text":c[2],"data-field":c[0],"data-row-index":String(r),"data-col-index":String(i),autocomplete:"off",spellcheck:"false"});if(c[0]==="salary_naira")input.inputMode="decimal";if(["salary_naira","custom_interval_value","payday_weekday","payday_day_of_month"].includes(c[0]))input.min="0";input.value=c[0]==="salary_naira"?formatSalary(sheetRows[r][c[0]]):(sheetRows[r][c[0]]??"");}
    input.disabled=gridLocked;td.appendChild(input);tr.appendChild(td);});frag.appendChild(tr);
  }
  if(last<capacity){const tr=el("tr",{class:"spacer"}),td=el("td",{colspan:String(colspan)});td.style.height=((capacity-last)*ROW_HEIGHT)+"px";tr.appendChild(td);frag.appendChild(tr)}
  const active=grid.contains(document.activeElement)?{row:document.activeElement.dataset.rowIndex,col:document.activeElement.dataset.colIndex,start:document.activeElement.selectionStart,end:document.activeElement.selectionEnd}:null;
  grid.replaceChildren(frag);if(active){const restored=grid.querySelector('[data-row-index="'+active.row+'"][data-col-index="'+active.col+'"]');if(restored){restoringFocus=true;restored.focus({preventScroll:true});if(typeof restored.setSelectionRange==="function"&&active.start!==null)restored.setSelectionRange(active.start,active.end);restoringFocus=false}}updateCount();
 }
 function refreshSelection(){
  $("nameBox").value=columnLetter(selectedCell.col)+(selectedCell.row+1);const activeKey=columns[selectedCell.col][0],activeValue=sheetRows[selectedCell.row]?.[activeKey]??"";$("formulaInput").value=activeKey==="salary_naira"?formatSalary(activeValue):activeValue;
  grid.querySelectorAll("td.selected,td.range-selected").forEach(td=>td.classList.remove("selected","range-selected"));
  if(selectedRange){const rlo=Math.min(selectedRange.r1,selectedRange.r2),rhi=Math.max(selectedRange.r1,selectedRange.r2),clo=Math.min(selectedRange.c1,selectedRange.c2),chi=Math.max(selectedRange.c1,selectedRange.c2);grid.querySelectorAll("tr[data-row]").forEach(tr=>{const r=Number(tr.dataset.row);if(r<rlo||r>rhi)return;tr.querySelectorAll("td[data-cell]").forEach(td=>{const c=Number(td.dataset.cell.split(":")[1]);if(c>=clo&&c<=chi)td.classList.add("range-selected")})})}
  const cell=grid.querySelector('td[data-cell="'+selectedCell.row+":"+selectedCell.col+'"]');if(cell){cell.classList.remove("range-selected");cell.classList.add("selected")}
 }
 function updateCount(){const filled=sheetRows.filter(hasContent).length;$("rowCount").textContent=filled+" completed rows"}
 function addRow(data={}){const index=sheetRows.findIndex(r=>!hasContent(r));if(index<0){message("All worksheet rows are occupied.",true);return}sheetRows[index]={...defaults({}),...data};if(sheetRows[index].salary_naira!==undefined)sheetRows[index].salary_naira=rawSalary(sheetRows[index].salary_naira);renderWindow(true)}
 function setGridLocked(locked){gridLocked=locked;grid.querySelectorAll("input,select").forEach(c=>c.disabled=locked);["sheetName","saveDraft","register","importExcel","fileInput","formulaInput"].forEach(id=>$(id).disabled=locked);$("newSheet").disabled=false;$("exportExcel").disabled=false}
 function collectRaw(){return sheetRows.map(r=>({...r}))}
 function hasContent(r){return meaningfulKeys.some(k=>String(r[k]??"").trim()!=="")}
 function normaliseBranch(value){return String(value||"").trim().toLocaleLowerCase()}
 function toPayload(r){
  const salary=canManageSalary?(r.salary_naira===""?null:Math.round(Number(r.salary_naira)*100)):0;
  const working=canManageSalary?(r.working_days||"1,2,3,4,5").split(",").map(x=>Number(x.trim())).filter(Number.isFinite):[1,2,3,4,5];
  return {
   full_name:r.full_name||null,email:r.email||null,phone:r.phone||null,job_title:r.job_title||null,department:r.department||null,
   branch_id:canAssignBranch&&r.branch_id?(branchOptions.find(b=>b.id===r.branch_id||normaliseBranch(b.name)===normaliseBranch(r.branch_id))?.id||r.branch_id):null,
   employment_type:r.employment_type||"full-time",salary_kobo:salary,pay_frequency:canManageSalary?(r.pay_frequency||"monthly"):"monthly",
   custom_interval_value:canManageSalary&&r.custom_interval_value!==""?Number(r.custom_interval_value):null,
   custom_interval_unit:canManageSalary?(r.custom_interval_unit||null):null,start_date:r.start_date||null,
   payday_weekday:canManageSalary&&r.payday_weekday!==""?Number(r.payday_weekday):null,
   payday_day_of_month:canManageSalary&&r.payday_day_of_month!==""?Number(r.payday_day_of_month):null,
   payday_month_end:canManageSalary?r.payday_month_end==="true":true,working_days:working,
   working_days_input:canManageSalary?(r.working_days||"1,2,3,4,5"):"1,2,3,4,5",
   payday_time:canManageSalary?(r.payday_time||"09:00"):"09:00",
   payday_timezone:canManageSalary?(r.payday_timezone||"Africa/Lagos"):"Africa/Lagos",
   bank_details:canManageBankDetails?{bank_name:r.bank_name||null,account_name:r.bank_account_name||null,account_number:r.bank_account_number||null}:{}
  };
 }
 function collectPayload(){return collectRaw().map(toPayload)}
 function employeeRows(){return collectRaw().map((r,i)=>hasContent(r)?{...toPayload(r),_sheet_row:i+1}:null).filter(Boolean)}
 function validate(rows){
  const errors=[],emails=new Set();
  rows.forEach((r,i)=>{
   const row=r._sheet_row||i+1,fail=(field,msg)=>errors.push({row,field,message:msg});
   if(!r.full_name)fail("full_name","Full name is required.");
   if(r.branch_id&&(!canAssignBranch||plan!=="business"))fail("branch_id","Branch assignment is not included in your permissions or plan.");
   if(r.branch_id&&!branchOptions.some(b=>b.id===r.branch_id||normaliseBranch(b.name)===normaliseBranch(r.branch_id)))fail("branch_id","Choose a valid existing branch.");
   if(r.email){const e=r.email.toLowerCase();if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e))fail("email","Enter a valid email address.");if(emails.has(e))fail("email","This email appears more than once.");emails.add(e)}
   if(canManageSalary){
    if(r.salary_kobo===null||!Number.isSafeInteger(r.salary_kobo)||r.salary_kobo<0)fail("salary_naira","Enter a valid non-negative salary.");
    if(!r.payday_time||!r.payday_timezone)fail("payday_time","Payday time and timezone are required.");
    if(r.pay_frequency==="weekly"&&(!Number.isInteger(r.payday_weekday)||r.payday_weekday<1||r.payday_weekday>7))fail("payday_weekday","Choose a weekly payday from 1 to 7.");
    if(["monthly","quarterly"].includes(r.pay_frequency)&&!r.payday_month_end&&(!Number.isInteger(r.payday_day_of_month)||r.payday_day_of_month<1||r.payday_day_of_month>31))fail("payday_day_of_month","Choose a payday from 1 to 31 or select month end.");
    if(r.pay_frequency==="custom"){const limits={hours:[24,17520],days:[1,730],weeks:[1,104],months:[1,24],years:[1,2]},range=limits[r.custom_interval_unit];if(!Number.isInteger(r.custom_interval_value)||!range||r.custom_interval_value<range[0]||r.custom_interval_value>range[1])fail("custom_interval_value","Enter a valid custom interval for the selected unit.");}
    const workInput=String(r.working_days_input||"").split(",").map(x=>x.trim());
    if(!workInput.length||workInput.some(x=>!/^[0-9]+$/.test(x)||Number(x)<1||Number(x)>7)||new Set(workInput).size!==workInput.length)fail("working_days","Working days must be unique numbers from 1 to 7.");
   }
   if(canManageBankDetails){
    const b=r.bank_details,hasBank=!!(b.bank_name||b.account_name||b.account_number);
    if(hasBank&&(!b.bank_name||!b.account_name||!/^\d{10}$/.test(b.account_number||"")))fail("bank_account_number","Complete all bank fields and enter a 10-digit account number.");
   }
  });
  return errors;
 }
 function showErrors(errors){
  const lines=errors.map(e=>"Row "+e.row+" · "+e.field+": "+e.message);
  notice("Please fix these spreadsheet issues before registration:\n"+lines.join("\n"),true);
  let download=$("downloadErrors");if(!download){download=el("button",{id:"downloadErrors",type:"button"},"Download error report");$("notice").after(download);download.addEventListener("click",()=>downloadCsv("yemzy-import-errors.csv",["row","field","message"],errors))}
  download.hidden=false;
 }
 function downloadCsv(name,headers,rows){
  const quote=v=>'"'+String(v??"").replace(/"/g,'""')+'"';
  const csv=[headers.map(quote).join(","),...rows.map(r=>headers.map(h=>quote(r[h])).join(","))].join("\r\n");
  const blob=new Blob(["\ufeff"+csv],{type:"text/csv;charset=utf-8"}),url=URL.createObjectURL(blob),a=el("a",{href:url,download:name});document.body.appendChild(a);a.click();a.remove();URL.revokeObjectURL(url);
 }
 async function persistErrors(errors){
  if(plan!=="business"||!features["employees.bulk_error_reports"]?.enabled||!errors.length)return;
  try{
   if(!currentBatch)currentBatch=uuid();
   await saveDraft();
   const {error}=await supabase.rpc("save_bulk_employee_import_error_report",{p_business_id:business.business_id,p_batch_id:currentBatch,p_errors:errors});
   if(error)throw error;
   await loadErrorReports();
  }catch(e){message("Errors shown, but the secure report could not be saved: "+e.message,true)}
 }
 async function saveDraft(){
  const rows=collectPayload();if(rows.length>capacity)throw Error("This spreadsheet exceeds your plan capacity.");
  if(!currentBatch)currentBatch=uuid();
  const title=$("sheetName").value.trim();
  message("Saving spreadsheet securely…");
  const {data,error}=await supabase.rpc("save_bulk_employee_import_draft_named",{p_business_id:business.business_id,p_batch_id:currentBatch,p_rows:rows,p_title:title||null});
  if(error)throw error;
  $("sheetName").value=data?.title||title||"Spreadsheet";
  $("sheetHint").textContent="Saved · "+new Date().toLocaleString();
  message("Saved — not registered. You can reopen and continue editing this spreadsheet.");notice("");await loadHistory();
 }
 async function register(){
  const rows=employeeRows();
  if(!rows.length)throw Error("Enter at least one employee before registration. You can still save this empty or incomplete spreadsheet as a draft.");
  const errors=validate(rows);if(errors.length){showErrors(errors);await persistErrors(errors);throw Error(errors.length+" issue(s) need attention.");}
  if(rows.length>capacity)throw Error("This spreadsheet exceeds your plan's row capacity.");
  const remaining=await refreshRemaining();
  if(remaining!==null&&rows.length>remaining)throw Error("You have only "+remaining+" employee registration slots remaining. Draft saving is still available.");
  await saveDraft();
  if(plan==="business"&&features["employees.bulk_approval_workflow"]?.enabled){
   const {error}=await supabase.rpc("submit_bulk_employee_import_for_approval",{p_business_id:business.business_id,p_batch_id:currentBatch});if(error)throw error;
   setGridLocked(true);message("Import submitted for approval. No employees have been created yet.");notice("Pending approval. This spreadsheet is locked until an authorised approver decides. Open Business Tools → Import Approvals to review it.");await loadHistory();return;
  }
  if(!confirm("Register "+rows.length+" employees for "+business.business_name+"? This creates employee records."))return;
  message("Registering employee records securely…");
  const {data,error}=await supabase.rpc("bulk_register_employees",{p_business_id:business.business_id,p_batch_id:currentBatch,p_rows:rows.map(({_sheet_row,...row})=>row)});if(error)throw error;
  message("Successfully registered "+Number(data?.created_count||0)+" employees.");
  notice("Registration completed. "+Number(data?.created_count||0)+" employee records created. Start a new spreadsheet to register another group.");
  currentBatch=null;setGridLocked(true);await refreshRemaining();await loadHistory();
 }
 async function refreshRemaining(){
  if(!isOwner){$("remaining").textContent="Managed by business owner";return null;}
  const {data,error}=await supabase.rpc("get_employee_summary",{p_business_id:business.business_id});if(error)throw error;
  const total=Number(data?.active_count||0)+Number(data?.inactive_count||0),left=employeeLimit==null?null:Math.max(0,employeeLimit-total);
  $("remaining").textContent=left===null?"Not limited":left;
  return left;
 }
 async function loadHistory(){
  const box=$("history");box.replaceChildren();
  const {data,error}=await supabase.rpc("list_bulk_employee_import_workbooks",{p_business_id:business.business_id});
  if(error){box.textContent="Saved spreadsheet history is unavailable: "+error.message;return}
  (data||[]).forEach((b,index)=>{
   const item=el("div",{class:"history-item"}),info=el("div",{class:"history-info"});
   info.appendChild(el("strong",{},b.title||("Spreadsheet "+(index+1))));
   const statusText=b.status==="draft"?"Saved · ready to continue":b.status==="pending_approval"?"Pending approval":b.status==="rejected"?"Rejected · ready to revise":"Registered";
   info.appendChild(el("div",{class:"muted"},statusText+" · Created "+new Date(b.created_at).toLocaleString()));
   const actions=el("div",{class:"history-actions"});
   if(b.status==="draft"||b.status==="rejected")actions.appendChild(el("button",{ "data-open":b.batch_id,class:"primary"},"Open spreadsheet"));
   else actions.appendChild(el("span",{class:"history-status"},b.status==="pending_approval"?"Awaiting approval":"Registered"));
   item.append(info,actions);box.appendChild(item);
  });
  if(!box.children.length)box.textContent="No saved spreadsheets yet. Create a sheet and press Save to keep it here.";
 }
 async function openDraft(id){
  message("Opening encrypted spreadsheet…");
  const {data,error}=await supabase.rpc("get_bulk_employee_import_draft",{p_business_id:business.business_id,p_batch_id:id});if(error)throw error;
  currentBatch=id;setGridLocked(false);sheetRows=makeRows(capacity);selectedCell={row:0,col:0};selectionAnchor={row:0,col:0};selectedRange=null;
  (data.rows||[]).forEach((r,index)=>{sheetRows[index]={...defaults({}),...{
   ...r,salary_naira:r.salary_kobo==null?"":(Number(r.salary_kobo)/100).toFixed(2),
   bank_name:r.bank_details?.bank_name||"",bank_account_name:r.bank_details?.account_name||"",bank_account_number:r.bank_details?.account_number||""
  }};});
  gridShell.scrollTop=0;renderWindow(true);
  $("sheetName").value=data.title||"Spreadsheet";$("sheetHint").textContent="Saved workbook · ready to edit";
  message("Opened "+$("sheetName").value+". Continue editing and press Save when ready.");
 }
 async function loadApprovals(){
  if(plan!=="business"||!features["employees.bulk_approval_workflow"]?.enabled||!permissionKeys.has("employees.bulk_import.approve"))return;
  const box=$("approvals");box.replaceChildren();
  const {data,error}=await supabase.rpc("list_bulk_employee_import_approvals",{p_business_id:business.business_id});
  if(error){box.textContent=error.message;return}
  const pending=(data||[]).filter(a=>a.status==="pending");
  pending.forEach(a=>{
   const item=el("div",{class:"queue-item"}),info=el("div");
   info.appendChild(el("strong",{},"Import awaiting approval"));
   info.appendChild(el("div",{class:"muted"},a.row_count+" spreadsheet rows · submitted "+new Date(a.submitted_at).toLocaleString()));
   const actions=el("div"),approve=el("button",{class:"primary","data-approve":a.batch_id},"Approve & register"),reject=el("button",{class:"danger","data-reject":a.batch_id},"Reject");
   actions.append(approve,reject);item.append(info,actions);box.appendChild(item);
  });
  if(!pending.length)box.textContent="No imports are waiting for approval.";
 }
 async function decide(batch,decision){
  const prompt=decision==="approve"?"Approve this import and register its completed employee rows?":"Reason for rejecting this import (optional):";
  const reason=prompt===undefined?"":(decision==="approve"?"":window.prompt(prompt)||"");
  if(decision==="approve"&&!confirm(prompt))return;
  message(decision==="approve"?"Approving and registering…":"Rejecting import…");
  const {data,error}=await supabase.rpc("decide_bulk_employee_import_approval",{p_business_id:business.business_id,p_batch_id:batch,p_decision:decision,p_reason:reason});if(error)throw error;
  message(decision==="approve"?"Approved. "+Number(data?.registration?.created_count||0)+" employees registered.":"Import rejected.");
  if(decision==="approve"&&currentBatch===batch){currentBatch=null;setGridLocked(true)}
  if(decision==="reject"&&currentBatch===batch)setGridLocked(false);
  if(decision==="approve"&&currentBatch===batch)currentBatch=null;
  await loadHistory();await refreshRemaining();
 }
 function auditSummary(a){
  const d=a.details||{};
  if(d.old_salary_kobo!==undefined||d.new_salary_kobo!==undefined){const fmt=v=>"₦"+(Number(v||0)/100).toLocaleString("en-NG",{minimumFractionDigits:2,maximumFractionDigits:2});return "Salary: "+fmt(d.old_salary_kobo)+" → "+fmt(d.new_salary_kobo);}
  if(d.account_number_last4)return "Bank account ending "+d.account_number_last4;
  if(d.before||d.after){const before=d.before||{},after=d.after||{};const changed=[...new Set([...Object.keys(before),...Object.keys(after)])].filter(k=>JSON.stringify(before[k])!==JSON.stringify(after[k]));return changed.length?"Changed fields: "+changed.join(", "):"Record created or updated";}
  if(d.created_count!==undefined)return "Employees registered: "+d.created_count;
  if(d.reason)return "Reason: "+d.reason;
  const keys=Object.keys(d);return keys.length?"Details: "+keys.join(", "):"";
 }
 async function loadAudit(){
  if(!features["security.audit_trails"]?.enabled||!isOwner)return;
  const box=$("audit");box.replaceChildren();
  const {data,error}=await supabase.rpc("get_business_audit_trail",{p_business_id:business.business_id,p_limit:100,p_offset:0});
  if(error){box.textContent=error.message;return}
  (Array.isArray(data)?data:[]).forEach(a=>{
   const item=el("div",{class:"audit-item"}),left=el("div");
   left.appendChild(el("strong",{},String(a.action||"activity").replaceAll("_"," ")));
   left.appendChild(el("div",{class:"muted"},(a.actor_name||"System")+" · "+String(a.event_source||"event")+" · "+new Date(a.created_at).toLocaleString()));
   const detail=auditSummary(a);if(detail)left.appendChild(el("div",{class:"muted"},detail));
   item.append(left,el("span",{class:"muted"},a.entity_id?String(a.entity_id).slice(0,8):"—"));box.appendChild(item);
  });
  if(!box.children.length)box.textContent="No employee or business audit events yet.";
 }
 async function loadAnalytics(){
  if(!features["reports.executive_intelligence"]?.enabled||!features["workforce.advanced_management"]?.enabled||!permissionKeys.has("reports.view"))return;
  const start=$("analyticsStart").value||null,end=$("analyticsEnd").value||null;
  const {data,error}=await supabase.rpc("get_enterprise_workforce_analytics",{p_business_id:business.business_id,p_start_date:start,p_end_date:end});
  if(error){$("metrics").textContent=error.message;return}
  lastWorkforceAnalytics=data;
  const money=kobo=>"₦"+(Number(kobo||0)/100).toLocaleString("en-NG",{minimumFractionDigits:2,maximumFractionDigits:2});
  const entries=[["Total employees",data.total_employees||0],["Active",data.active_employees||0],["Inactive",data.inactive_employees||0],["Archived",data.archived_employees||0],["Registrations in range",data.registrations_in_range||0]];
  if(data.salary_visible)entries.push(["Monthly base salary · monthly-paid staff",money(data.monthly_base_salary_kobo)]);
  $("metrics").replaceChildren(...entries.map(([label,value])=>{const m=el("div",{class:"metric"});m.append(el("span",{class:"muted"},label),el("strong",{},String(value)));return m}));
  const months=data.monthly_registrations||[];
  $("monthly").textContent=months.length?"Employee registrations by month: "+months.map(m=>m.month+": "+m.employees).join(" · "):"No employee registrations in this date range.";
  const details=$("workforceDetails");details.replaceChildren();
  const groups=[["Departments",data.department_distribution||[],"department"],["Branches",data.branch_distribution||[],"branch"],["Pay frequency",data.pay_frequency_distribution||[],"frequency"]];
  groups.forEach(([title,items,key])=>{
   const card=el("div",{class:"metric"});card.appendChild(el("strong",{},title));
   if(!items.length)card.appendChild(el("div",{class:"muted"},"No records yet."));
   items.forEach(item=>card.appendChild(el("div",{class:"muted"},item[key]+": "+item.employees)));
   details.appendChild(card);
  });
 }
 function exportAnalytics(){
  if(!lastWorkforceAnalytics||!window.XLSX)throw Error("Refresh workforce analytics before exporting.");
  const d=lastWorkforceAnalytics,wb=XLSX.utils.book_new();
  const summary=[["Metric","Value"],["Total employees",d.total_employees],["Active",d.active_employees],["Inactive",d.inactive_employees],["Archived",d.archived_employees],["Registrations in range",d.registrations_in_range]];
  if(d.salary_visible)summary.push(["Monthly base salary (kobo)",d.monthly_base_salary_kobo]);
  const sheets=[["Summary",summary],["Departments",[["Department","Employees"],...(d.department_distribution||[]).map(x=>[x.department,x.employees])]],["Branches",[["Branch","Employees"],...(d.branch_distribution||[]).map(x=>[x.branch,x.employees])]],["Pay frequency",[["Frequency","Employees"],...(d.pay_frequency_distribution||[]).map(x=>[x.frequency,x.employees])]],["Monthly hires",[["Month","Employees"],...(d.monthly_registrations||[]).map(x=>[x.month,x.employees])]]];
  sheets.forEach(([name,rows])=>XLSX.utils.book_append_sheet(wb,XLSX.utils.aoa_to_sheet(rows),name));
  XLSX.writeFile(wb,"YEMZY-PAY-workforce-analytics.xlsx");
 }
 async function loadErrorReports(){
  if(!features["employees.bulk_error_reports"]?.enabled)return;
  const box=$("errorReports");box.replaceChildren();
  const {data,error}=await supabase.rpc("list_bulk_employee_import_error_reports",{p_business_id:business.business_id});
  if(error){box.textContent=error.message;return}
  (data||[]).forEach(report=>{
   const item=el("div",{class:"history-item"}),info=el("div");
   info.append(el("strong",{},"Import validation report"));
   info.append(el("div",{class:"muted"},report.error_count+" issues · "+new Date(report.created_at).toLocaleString()));
   const button=el("button",{"data-report":report.report_id},"Download CSV");
   button.addEventListener("click",()=>downloadCsv("YEMZY-import-errors-"+String(report.report_id).slice(0,8)+".csv",["row","field","message"],report.errors||[]));
   item.append(info,button);box.appendChild(item);
  });
  if(!box.children.length)box.textContent="No saved error reports yet.";
 }
 async function loadTeamPermissions(){
  const {data:options,error}=await supabase.rpc("get_business_team_options",{p_business_id:business.business_id});if(error)throw error;
  if(!options?.can_manage_roles)throw Error("Your role does not have permission to manage team roles.");
  const {data:members,error:memberError}=await supabase.rpc("get_business_team",{p_business_id:business.business_id});if(memberError)throw memberError;
  teamOptions=options;
  const choices=$("permissionChoices");choices.replaceChildren();
  const allowed=(options.permissions||[]).filter(p=>["employees","workforce","salary","payroll","team","reports","settings"].includes(String(p.category||"").toLowerCase())||p.permission_key==="employees.bulk_import.approve");
  const categoryNames={employees:"Employee operations",workforce:"Workforce management",salary:"Salary & bank details",payroll:"Payroll operations",team:"Team administration",reports:"Reports & analytics",settings:"Business settings"};
  const grouped=new Map();
  allowed.forEach(p=>{const key=String(p.category||"").toLowerCase();const title=categoryNames[key]||"Other permissions";if(!grouped.has(title))grouped.set(title,[]);grouped.get(title).push(p)});
  [...grouped.entries()].sort((a,b)=>a[0].localeCompare(b[0])).forEach(([title,items])=>{
   const group=el("section",{class:"permission-group",style:"display:grid;gap:7px;align-content:start"});
   group.appendChild(el("strong",{style:"font-size:11px;color:var(--yp-accent-strong)"},title));
   items.sort((a,b)=>String(a.description||a.permission_key).localeCompare(String(b.description||b.permission_key))).forEach(p=>{
    const label=el("label",{style:"display:flex;gap:8px;align-items:flex-start;padding:9px;border:1px solid var(--yp-line);border-radius:8px;font-size:12px;line-height:1.45"});
    const check=el("input",{type:"checkbox",value:p.permission_key,"data-permission":p.permission_key});
    label.append(check,el("span",{},p.description||"Additional permission"));group.appendChild(label);
   });
   choices.appendChild(group);
  });
  const roleSelect=$("teamRole");roleSelect.replaceChildren();
  (options.roles||[]).forEach(r=>roleSelect.appendChild(el("option",{value:r.id},r.name+" ("+r.scope+")")));
  const memberSelect=$("teamMember");memberSelect.replaceChildren();
  const unique=new Map();(members||[]).forEach(m=>{if(m.legacy_role!=="owner"&&!unique.has(m.user_id))unique.set(m.user_id,m)});
  unique.forEach(m=>memberSelect.appendChild(el("option",{value:m.user_id},m.email+" · "+(m.role_name||m.legacy_role||"Member"))));
  const fill=(id,items,label)=>{const select=$(id);select.replaceChildren(el("option",{value:""},label));(items||[]).forEach(x=>select.appendChild(el("option",{value:x.id},x.name)))};
  fill("branchScope",options.branches,"Choose branch");fill("departmentScope",options.departments,"Choose department");
  $("teamStatus").textContent=(options.roles||[]).length+" custom roles · "+unique.size+" assignable team members";
 }
 async function createAdvancedRole(){
  const keys=[...$("permissionChoices").querySelectorAll("input:checked")].map(x=>x.value);
  const name=$("roleName").value.trim(),scope=$("roleScope").value;
  if(!name||!keys.length)throw Error("Enter a role name and select at least one permission.");
  const {data,error}=await supabase.rpc("create_business_role",{p_business_id:business.business_id,p_name:name,p_scope:scope,p_description:$("roleDescription").value.trim()||null,p_permission_keys:keys});
  if(error)throw error;
  $("roleName").value="";$("roleDescription").value="";
  $("permissionChoices").querySelectorAll("input").forEach(x=>x.checked=false);
  await loadTeamPermissions();$("teamStatus").textContent="Role created securely.";
 }
 async function assignAdvancedRole(){
  const member=$("teamMember").value,roleId=$("teamRole").value;
  const role=(teamOptions?.roles||[]).find(r=>r.id===roleId);
  if(!member||!role)throw Error("Choose a team member and a custom role.");
  const branch=role.scope==="branch"?$("branchScope").value:null;
  const department=role.scope==="department"?$("departmentScope").value:null;
  if(role.scope==="branch"&&!branch)throw Error("Choose the branch this role should cover.");
  if(role.scope==="department"&&!department)throw Error("Choose the department this role should cover.");
  const {error}=await supabase.rpc("replace_business_member_role",{p_business_id:business.business_id,p_user_id:member,p_role_id:roleId,p_branch_id:branch,p_department_id:department});
  if(error)throw error;
  $("teamStatus").textContent="Team member role updated.";await loadTeamPermissions();
 }
 function importExcel(file){
  if(!window.XLSX)throw Error("Excel import library could not load.");
  const reader=new FileReader();
  reader.onload=e=>{
   try{
    const wb=XLSX.read(e.target.result,{type:"array"}),ws=wb.Sheets[wb.SheetNames[0]],matrix=XLSX.utils.sheet_to_json(ws,{header:1,defval:"",raw:false});
    if(!matrix.length)throw Error("The selected spreadsheet is empty.");
    const header=matrix[0].map(v=>String(v).trim().toLowerCase()),fieldNames=columns.map(c=>c[0]);
    const aliases={"name":"full_name","employee name":"full_name","salary":"salary_naira","salary (₦)":"salary_naira","branch":"branch_id","branch name":"branch_id","account name":"bank_account_name","bank account name":"bank_account_name","account number":"bank_account_number","bank account number":"bank_account_number"};
    const normalized=header.map(h=>fieldNames.includes(h)?h:(columns.find(c=>c[1].toLowerCase()===h)?.[0]||aliases[h]||""));
    const hasHeader=normalized.some(Boolean);
    const keys=hasHeader?normalized:fieldNames;
    const body=hasHeader?matrix.slice(1):matrix;
    const converted=body.filter(r=>r.some(v=>String(v).trim()!=="")).map(r=>{
     const o={};keys.forEach((key,i)=>{if(fieldNames.includes(key))o[key]=String(r[i]??"")});
     return o;
    });
    if(plan==="business")converted.forEach(r=>{if(r.branch_id){const found=branchOptions.find(b=>b.id===r.branch_id||normaliseBranch(b.name)===normaliseBranch(r.branch_id));if(!found)throw Error("Unknown branch in imported spreadsheet: "+r.branch_id);r.branch_id=found.id;}});
   const available=sheetRows.filter(r=>!hasContent(r)).length;if(converted.length>available)throw Error("The selected workbook contains more completed rows than this worksheet can hold.");
    converted.forEach(r=>addRow(r));message("Imported "+converted.length+" rows. Review and save your spreadsheet.");
   }catch(err){message(err.message,true)}
  };
  reader.readAsArrayBuffer(file);
 }
 function exportExcel(){
  if(!window.XLSX)throw Error("Excel export library could not load.");
  const data=collectRaw().filter(hasContent);
  const rows=[columns.map(c=>c[0]),...data.map(r=>columns.map(c=>c[0]==="branch_id"?(branchOptions.find(b=>b.id===r.branch_id)?.name||""):(r[c[0]]??"")))];
  const wb=XLSX.utils.book_new(),ws=XLSX.utils.aoa_to_sheet(rows);XLSX.utils.book_append_sheet(wb,ws,"Employees");
  XLSX.writeFile(wb,($("sheetName").value.trim()||"yemzy-employees")+".xlsx");
 }
 function pasteGrid(event){
  const target=event.target.closest("[data-field]");if(!target||!event.clipboardData)return;
  const text=event.clipboardData.getData("text/plain");if(!text.includes("\t")&&!text.includes("\n"))return;event.preventDefault();
  const startRow=Number(target.dataset.rowIndex),startCol=Number(target.dataset.colIndex);
  const matrix=text.replace(/\r/g,"").split("\n").filter((v,i,a)=>v.length||i<a.length-1).map(v=>v.split("\t"));
  matrix.forEach((line,ri)=>line.forEach((value,ci)=>{const r=startRow+ri,c=startCol+ci;if(r<capacity&&c<columns.length){const key=columns[c][0];sheetRows[r][key]=key==="salary_naira"?rawSalary(value):value.trim()}}));
  selectedCell={row:startRow,col:startCol};selectedRange={r1:startRow,c1:startCol,r2:Math.min(capacity-1,startRow+matrix.length-1),c2:Math.min(columns.length-1,startCol+Math.max(...matrix.map(x=>x.length))-1)};
  renderWindow(true);refreshSelection();message("Pasted "+matrix.length+" row(s). Review the data before registering.");
 }
 async function init(){
  if(!supabase)throw Error("Application could not initialize.");
  await auth.requireAuth();
  const {data:bs,error:be}=await supabase.rpc("get_my_businesses");if(be)throw be;
  const selected=localStorage.getItem(businessKey);
  business=(bs||[]).find(b=>b.business_id===selected)||(bs||[])[0];if(!business)throw Error("No authorised business was found.");
  $("businessLabel").textContent=business.business_name;
  isOwner=business.member_role==="owner";
  const {data:permissionRows,error:permissionError}=await supabase.rpc("get_my_business_permissions",{p_business_id:business.business_id});if(permissionError)throw permissionError;
  permissionKeys=new Set((permissionRows||[]).map(p=>p.permission_key));
  if(!isOwner&&!permissionKeys.has("employees.create"))throw Error("Your team permissions do not include employee registration.");
  const {data:e,error}=await supabase.rpc("get_business_entitlements",{p_business_id:business.business_id});if(error)throw error;
  plan=e?.plan_code||"";features=e?.features||{};
  if(!features["employees.bulk_import_export"]?.enabled||!["professional","business"].includes(plan))throw Error("Bulk registration is available on Professional and Business/Enterprise plans.");
  canManageSalary=isOwner||(permissionKeys.has("salary.manage")&&permissionKeys.has("salary.view"));
  canManageBankDetails=isOwner||permissionKeys.has("employees.bank_details.manage");
  canAssignBranch=isOwner||(permissionKeys.has("employees.move")&&(permissionKeys.has("branches.view")||permissionKeys.has("branches.manage")));
  const salaryFields=["salary_naira","pay_frequency","custom_interval_value","custom_interval_unit","payday_weekday","payday_day_of_month","payday_month_end","working_days","payday_time","payday_timezone"];
  const bankFields=["bank_name","bank_account_name","bank_account_number"];
  columns=allColumns.filter(column=>(canManageSalary||!salaryFields.includes(column[0]))&&(canManageBankDetails||!bankFields.includes(column[0]))&&(column[0]!=="branch_id"||(canAssignBranch&&plan==="business"&&features["business.branches"]?.enabled===true)));
  columnWidths=columns.map(()=>155);
  renderHeaders();
  branchOptions=[];
  if(canAssignBranch&&plan==="business"&&features["business.branches"]?.enabled===true){
   const {data:structure,error:structureError}=await supabase.rpc("get_business_structure",{p_business_id:business.business_id});
   if(structureError)throw structureError;
   branchOptions=(structure?.branches||[]).filter(b=>b.status==="active"&&!b.archived_at).map(b=>({id:b.id,name:b.name}));
   columns=[...columns.slice(0,5),["branch_id","Branch","select",[{value:"",label:"Unassigned"},...branchOptions.map(b=>({value:b.id,label:b.name}))]],...columns.slice(5)];
   columnWidths=columns.map(()=>155);
   renderHeaders();
  }
  capacity=plan==="business"?1000:200;
  employeeLimit=features["workforce.employee_limit"]?.limit??null;
  $("planName").textContent=plan==="business"?"Business/Enterprise":"Professional";
  $("capacity").textContent="";
  // Specialist Business/Enterprise tools now live in their own focused workspaces.
  // Keep the worksheet picker limited to saved spreadsheets and import history.
  $("approvalPanel").hidden=true;$("analyticsPanel").hidden=true;$("errorReportsPanel").hidden=true;
  $("auditPanel").hidden=true;$("enterpriseSupportPanel").hidden=true;$("teamPanel").hidden=true;
  await refreshRemaining();renderHeaders();sheetRows=makeRows(capacity);renderWindow(true);
  await loadHistory();
  $("newSheet").disabled=false;
  document.body.classList.add("picker-open");
  if(typeof $("workbookDialog").showModal==="function")$("workbookDialog").showModal();else $("workbookDialog").setAttribute("open","");
 }
 renderHeaders();
 $("newSheet").addEventListener("click",()=>{document.body.classList.remove("picker-open");document.body.classList.add("workbook-active");if($("workbookDialog").open)$("workbookDialog").close();currentBatch=null;setGridLocked(false);sheetRows=makeRows(capacity);selectedCell={row:0,col:0};selectionAnchor={row:0,col:0};selectedRange=null;gridShell.scrollTop=0;renderWindow(true);$("sheetName").value="";$("sheetName").placeholder="Name this spreadsheet (optional)";$("sheetHint").textContent="New unsaved workbook";notice("");message("New worksheet ready. Save it to keep it in your saved spreadsheets.")});
 $("openWorkbook").addEventListener("click",async()=>{try{await loadHistory();document.body.classList.add("picker-open");if(typeof $("workbookDialog").showModal==="function")$("workbookDialog").showModal();else $("workbookDialog").setAttribute("open","")}catch(e){message(e.message,true)}});
 $("closeWorkbook").addEventListener("click",()=>$("workbookDialog").close());
 $("workbookDialog").addEventListener("close",()=>document.body.classList.remove("picker-open"));
 $("newWorkbookFromPicker").addEventListener("click",()=>$("newSheet").click());
 $("workbookDialog").addEventListener("click",e=>{if(e.target===$("workbookDialog"))$("workbookDialog").close()});
 $("saveDraft").addEventListener("click",()=>saveDraft().catch(e=>message(e.message,true)));
 $("register").addEventListener("click",()=>register().catch(e=>message(e.message,true)));
 $("refreshHistory").addEventListener("click",()=>loadHistory());
 $("history").addEventListener("click",async e=>{const b=e.target.closest("[data-open]");if(!b)return;b.disabled=true;try{await openDraft(b.dataset.open);document.body.classList.add("workbook-active");document.body.classList.remove("picker-open");$("workbookDialog").close()}catch(x){message(x.message,true)}finally{b.disabled=false}});
 gridShell.addEventListener("scroll",()=>renderWindow(),{passive:true});
 $("grid").addEventListener("input",e=>{const input=e.target.closest("[data-field]");if(!input)return;const r=Number(input.dataset.rowIndex),c=Number(input.dataset.colIndex),key=columns[c][0],value=key==="salary_naira"?rawSalary(input.value):input.value;sheetRows[r][key]=value;if(key==="salary_naira")formatSalaryField(input,value);selectedCell={row:r,col:c};$("nameBox").value=columnLetter(c)+(r+1);$("formulaInput").value=key==="salary_naira"?formatSalary(value):value;updateCount()});
 $("grid").addEventListener("focusout",e=>{const input=e.target.closest("[data-field=\"salary_naira\"]");if(input)input.value=formatSalary(sheetRows[Number(input.dataset.rowIndex)].salary_naira)});
 $("grid").addEventListener("change",e=>{const input=e.target.closest("[data-field]");if(!input)return;const r=Number(input.dataset.rowIndex),c=Number(input.dataset.colIndex),key=columns[c][0];sheetRows[r][key]=key==="salary_naira"?rawSalary(input.value):input.value;if(key==="salary_naira")input.value=formatSalary(sheetRows[r][key]);updateCount()});
 $("grid").addEventListener("focusin",e=>{const input=e.target.closest("[data-field]");if(!input||restoringFocus)return;selectedCell={row:Number(input.dataset.rowIndex),col:Number(input.dataset.colIndex)};selectedRange=null;refreshSelection()});
 $("grid").addEventListener("click",e=>{const input=e.target.closest("[data-field]");if(!input)return;const r=Number(input.dataset.rowIndex),c=Number(input.dataset.colIndex);if(e.shiftKey)selectedRange={r1:selectionAnchor.row,c1:selectionAnchor.col,r2:r,c2:c};else{selectionAnchor={row:r,col:c};selectedCell={row:r,col:c};selectedRange=null}refreshSelection()});
 $("grid").addEventListener("paste",pasteGrid);
 $("grid").addEventListener("copy",e=>{if(!selectedRange)return;const r1=Math.min(selectedRange.r1,selectedRange.r2),r2=Math.max(selectedRange.r1,selectedRange.r2),c1=Math.min(selectedRange.c1,selectedRange.c2),c2=Math.max(selectedRange.c1,selectedRange.c2);const tsv=sheetRows.slice(r1,r2+1).map(row=>columns.slice(c1,c2+1).map(c=>String(row[c[0]]??"").replace(/\t|\r?\n/g," ")).join("\t")).join("\n");e.clipboardData.setData("text/plain",tsv);e.preventDefault()});
 $("clearCells").addEventListener("click",()=>{const r1=selectedRange?Math.min(selectedRange.r1,selectedRange.r2):selectedCell.row,r2=selectedRange?Math.max(selectedRange.r1,selectedRange.r2):selectedCell.row,c1=selectedRange?Math.min(selectedRange.c1,selectedRange.c2):selectedCell.col,c2=selectedRange?Math.max(selectedRange.c1,selectedRange.c2):selectedCell.col;for(let r=r1;r<=r2;r++)for(let c=c1;c<=c2;c++)sheetRows[r][columns[c][0]]="";renderWindow(true);refreshSelection();updateCount()});
 $("fillDown").addEventListener("click",()=>{if(!selectedRange||selectedRange.r1===selectedRange.r2){message("Select a multi-row range first, then use Fill down.");return}const r1=Math.min(selectedRange.r1,selectedRange.r2),r2=Math.max(selectedRange.r1,selectedRange.r2),c1=Math.min(selectedRange.c1,selectedRange.c2),c2=Math.max(selectedRange.c1,selectedRange.c2);for(let c=c1;c<=c2;c++){const value=sheetRows[r1][columns[c][0]];for(let r=r1+1;r<=r2;r++)sheetRows[r][columns[c][0]]=value}renderWindow(true);refreshSelection();updateCount()});
 $("grid").addEventListener("keydown",e=>{const input=e.target.closest("[data-field]");if(!input)return;const r=Number(input.dataset.rowIndex),c=Number(input.dataset.colIndex);let nr=r,nc=c;if(e.key==="Enter")nr=Math.min(capacity-1,r+1);else if(e.key==="Tab"){nc=c+1;if(nc>=columns.length){nc=0;nr=Math.min(capacity-1,r+1)}}else if(e.key==="ArrowDown"&&e.target.selectionStart===e.target.selectionEnd)nr=Math.min(capacity-1,r+1);else if(e.key==="ArrowUp"&&e.target.selectionStart===e.target.selectionEnd)nr=Math.max(0,r-1);else if(e.key==="ArrowRight"&&e.target.selectionStart===e.target.selectionEnd&&e.target.selectionEnd===e.target.value.length)nc=Math.min(columns.length-1,c+1);else if(e.key==="ArrowLeft"&&e.target.selectionStart===0&&e.target.selectionEnd===0)nc=Math.max(0,c-1);else return;e.preventDefault();focusCell(nr,nc)});
 function focusCell(r,c){const top=42+r*ROW_HEIGHT,bottom=top+ROW_HEIGHT;if(top<gridShell.scrollTop)gridShell.scrollTop=top;else if(bottom>gridShell.scrollTop+gridShell.clientHeight)gridShell.scrollTop=bottom-gridShell.clientHeight;renderWindow(true);selectedCell={row:r,col:c};selectionAnchor={row:r,col:c};selectedRange=null;refreshSelection();const target=grid.querySelector('[data-row-index="'+r+'"][data-col-index="'+c+'"]');if(target)target.focus()}
 $("formulaInput").addEventListener("input",()=>{const key=columns[selectedCell.col][0],value=$("formulaInput").value;sheetRows[selectedCell.row][key]=key==="salary_naira"?rawSalary(value):value;const input=grid.querySelector('[data-row-index="'+selectedCell.row+'"][data-col-index="'+selectedCell.col+'"]');if(input)input.value=key==="salary_naira"?formatSalary(value):value;updateCount()});
 $("formulaInput").addEventListener("focusout",()=>{if(columns[selectedCell.col][0]==="salary_naira")$("formulaInput").value=formatSalary(sheetRows[selectedCell.row].salary_naira)});
 $("importExcel").addEventListener("click",()=>$("fileInput").click());
 $("fileInput").addEventListener("change",e=>{if(e.target.files?.[0])importExcel(e.target.files[0]);e.target.value=""});
 $("exportExcel").addEventListener("click",()=>{try{exportExcel()}catch(e){message(e.message,true)}});
 $("refreshApprovals").addEventListener("click",()=>loadApprovals());
 $("approvals").addEventListener("click",e=>{
  const approve=e.target.closest("[data-approve]"),reject=e.target.closest("[data-reject]");
  if(approve)decide(approve.dataset.approve,"approve").catch(x=>message(x.message,true));
  if(reject)decide(reject.dataset.reject,"reject").catch(x=>message(x.message,true));
 });
 $("refreshAudit").addEventListener("click",()=>loadAudit());
 $("refreshAnalytics").addEventListener("click",()=>loadAnalytics());
 $("applyAnalytics").addEventListener("click",()=>loadAnalytics());
 $("exportAnalytics").addEventListener("click",()=>{try{exportAnalytics()}catch(e){message(e.message,true)}});
 $("printAnalytics").addEventListener("click",()=>window.print());
 $("refreshErrorReports").addEventListener("click",()=>loadErrorReports());
 $("createRole").addEventListener("click",()=>createAdvancedRole().catch(e=>$("teamStatus").textContent=e.message));
 $("assignRole").addEventListener("click",()=>assignAdvancedRole().catch(e=>$("teamStatus").textContent=e.message));
 $("roleScope").addEventListener("change",()=>{const v=$("roleScope").value;$("branchScopeWrap").hidden=v!=="branch";$("departmentScopeWrap").hidden=v!=="department"});
 $("teamRole").addEventListener("change",()=>{const role=(teamOptions?.roles||[]).find(r=>r.id===$("teamRole").value);const v=role?.scope;$("branchScopeWrap").hidden=v!=="branch";$("departmentScopeWrap").hidden=v!=="department"});
 init().catch(e=>{notice(e.message,true);message("Spreadsheet workspace could not be opened.",true);document.querySelectorAll("button").forEach(b=>b.disabled=true)});
})();