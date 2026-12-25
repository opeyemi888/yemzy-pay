/* YEMZY PAY Business Finances: owner-only manual transaction ledger. */
(()=>{"use strict";
const auth=window.YemzyAuth;if(!auth||typeof auth.getSupabaseClient!=="function"){console.error("YEMZY PAY: Authentication module unavailable.");return;}
const supabase=auth.getSupabaseClient(),KEY="yemzy_pay_selected_business_id";
const $=id=>document.getElementById(id),form=$("transactionForm"),message=$("message"),list=$("transactions");
let businessId=null,editingId=null,correctionOfId=null,busy=false,financeBranches=[];
function createIdempotencyKey(){return window.crypto&&typeof window.crypto.randomUUID==="function"?window.crypto.randomUUID():Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)+Math.random().toString(36).slice(2);}
let idempotencyKey=createIdempotencyKey();
const methods={bank_transfer:"Bank transfer",cash:"Cash",card:"Card",other:"Other"};
function localToday(){const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-");}
function showError(msg){message.textContent=msg;message.classList.add("show");}
function clearError(){message.textContent="";message.classList.remove("show");}
function naira(kobo){const n=Number(kobo)/100;return "₦"+new Intl.NumberFormat("en-NG",{minimumFractionDigits:2,maximumFractionDigits:2}).format(n);}
function toKobo(value){const s=String(value||"").trim().replace(/,/g,"");if(!/^\d{1,14}(\.\d{1,2})?$/.test(s))throw new Error("Enter a valid amount with no more than 2 decimal places.");const [whole,frac=""]=s.split(".");const k=BigInt(whole)*100n+BigInt((frac+"00").slice(0,2));if(k<=0n||k>9223372036854775807n)throw new Error("Enter an amount greater than zero.");return k.toString();}
function dateText(value){const d=new Date(value+"T00:00:00");return Number.isFinite(d.getTime())?d.toLocaleDateString("en-NG",{day:"numeric",month:"short",year:"numeric"}):"Date unavailable";}
function resetForm(){editingId=null;correctionOfId=null;idempotencyKey=createIdempotencyKey();form.reset();if($("branch"))$("branch").value="";$("type").disabled=false;$("amount").disabled=false;$("date").disabled=false;$("date").value=localToday();$("formTitle").textContent="Record a transaction";$("saveButton").textContent="Save transaction";$("reasonField").hidden=true;$("reason").required=false;$("cancelEdit").style.display="none";}
function beginEdit(tx){editingId=tx.id;correctionOfId=null;if($("branch"))$("branch").value=tx.branch_id||"";$("type").value=tx.transaction_type;$("amount").value=(Number(tx.amount_kobo)/100).toFixed(2);$("method").value=tx.payment_method;$("category").value=tx.category;$("date").value=tx.transaction_date;$("description").value=tx.description||"";$("type").disabled=true;$("amount").disabled=true;$("date").disabled=true;$("reason").value="";$("reasonField").hidden=false;$("reason").required=true;$("formTitle").textContent="Edit transaction details";$("saveButton").textContent="Save details";$("cancelEdit").style.display="block";$("category").focus();}
function beginCorrection(tx){resetForm();correctionOfId=tx.id;if($("branch"))$("branch").value=tx.branch_id||"";$("type").value=tx.transaction_type;$("amount").value=(Number(tx.amount_kobo)/100).toFixed(2);$("method").value=tx.payment_method;$("category").value=tx.category;$("date").value=tx.transaction_date;$("description").value=tx.description||"";$("formTitle").textContent="Record corrected transaction";$("saveButton").textContent="Save corrected transaction";$("cancelEdit").style.display="block";$("category").focus();}
function renderTransactions(rows){list.replaceChildren();if(!rows.length){const empty=document.createElement("div");empty.className="empty";empty.textContent="No transactions recorded in this period. Add income or an expense to start building your records.";list.append(empty);return;}
rows.forEach(tx=>{const card=document.createElement("article");card.className="transaction";const top=document.createElement("div");top.className="tx-top";const left=document.createElement("div");const title=document.createElement("div");title.className="tx-title";title.textContent=(tx.transaction_type==="income"?"Income · ":"Expense · ")+tx.category;const meta=document.createElement("div");meta.className="tx-meta";meta.textContent=dateText(tx.transaction_date)+" · "+(methods[tx.payment_method]||"Other")+(tx.branch_name?" · "+tx.branch_name:"")+(tx.description?" · "+tx.description:"");left.append(title,meta);const right=document.createElement("div");right.style.textAlign="right";const amount=document.createElement("div");amount.className="amount "+tx.transaction_type;amount.textContent=(tx.transaction_type==="income"?"+":"−")+naira(tx.amount_kobo);const status=document.createElement("span");status.className="status"+(tx.status==="voided"?" voided":"");status.textContent=tx.status==="voided"?"Voided":"Recorded";right.append(amount,status);top.append(left,right);card.append(top);
const actions=document.createElement("div");actions.className="tx-actions";if(tx.status==="completed"){const edit=document.createElement("button");edit.type="button";edit.textContent="Edit details";edit.addEventListener("click",()=>beginEdit(tx));const voidBtn=document.createElement("button");voidBtn.type="button";voidBtn.className="void";voidBtn.textContent="Void record";voidBtn.addEventListener("click",()=>voidTransaction(tx));actions.append(edit,voidBtn);card.append(actions);}else if(tx.status==="voided"){const correct=document.createElement("button");correct.type="button";correct.textContent="Record corrected transaction";correct.addEventListener("click",()=>beginCorrection(tx));actions.append(correct);card.append(actions);}
list.append(card);});}
function renderSummary(data){
const summary=data.summary||{};
const income=Number(summary.total_income_kobo||0),expenses=Number(summary.total_expenses_kobo||0),net=Number(summary.net_kobo||0),count=Number(summary.transaction_count||0);
$("financeIncome").textContent=naira(income);
$("financeExpenses").textContent=naira(expenses);
$("financeNet").textContent=(net>0?"+":net<0?"−":"")+naira(Math.abs(net));
$("financeNetLabel").textContent=net>0?"Net surplus":net<0?"Net deficit":"Break-even";
$("financeNetCard").classList.toggle("positive",net>0);
$("financeNetCard").classList.toggle("negative",net<0);
$("financeCount").textContent=new Intl.NumberFormat("en-NG").format(count);
const days=Number(data.days||$("range").value||30);
const notes=document.querySelectorAll(".finance-kpi-note");
notes[0].textContent="Completed income · last "+days+" days";
notes[1].textContent="Completed expenses · last "+days+" days";
notes[2].textContent="Income minus expenses · last "+days+" days";
notes[3].textContent="Records in last "+days+" days";
}
function renderBranchBreakdown(rows,enabled){const panel=$("branchFinancePanel"),container=$("financeBranchBreakdown");if(!panel||!container)return;panel.hidden=!enabled;if(!enabled)return;container.replaceChildren();if(!financeBranches.length){const p=document.createElement("p");p.className="branch-empty";p.textContent="No active branches have been created for this business yet. Current and older transactions remain in the unassigned business total until a branch is created and new records are assigned.";container.append(p);const link=document.createElement("a");link.href="employees.html";link.className="branch-setup-link";link.textContent="Open Employees to manage branches →";container.append(link);}if(!Array.isArray(rows)||!rows.length)return;rows.forEach(item=>{const card=document.createElement("article");card.className="branch-finance-row";const head=document.createElement("div");head.className="branch-finance-head";const name=document.createElement("strong");name.textContent=item.branch_name;const net=document.createElement("b");const n=Number(item.net_kobo||0);net.textContent=(n>0?"+":n<0?"−":"")+naira(Math.abs(n));net.className=n>0?"positive":n<0?"negative":"neutral";head.append(name,net);const detail=document.createElement("p");detail.textContent="Income "+naira(item.total_income_kobo)+" · Expenses "+naira(item.total_expenses_kobo)+" · "+Number(item.transaction_count||0)+" transactions";card.append(head,detail);container.append(card);});}
async function loadData(){
list.innerHTML='<div class="empty">Loading your records…</div>';
const days=Number($("range").value)||30;
const {data,error}=await supabase.rpc("get_business_financial_overview",{p_business_id:businessId,p_days:days});
if(error||!data)throw new Error("We couldn't load the transaction history. Please try again.");
renderSummary(data);
renderBranchBreakdown(data.branch_financials||[],data.branch_analytics_enabled===true);
renderTransactions(Array.isArray(data.transactions)?data.transactions:[]);
}
async function voidTransaction(tx){const reason=window.prompt("Why are you voiding this transaction? Enter at least 10 characters. If you need to correct it, you can record a new transaction afterwards.");if(reason===null)return;if(reason.trim().length<10){showError("Please enter a reason of at least 10 characters.");return;}if(!window.confirm("Void this record? It will remain in your history but will no longer count in the graphs and totals."))return;try{const {error}=await supabase.rpc("void_business_transaction",{p_business_id:businessId,p_transaction_id:tx.id,p_reason:reason.trim()});if(error)throw error;clearError();await loadData();}catch(e){showError(e.message||"We couldn't void this transaction.");}}
form.addEventListener("submit",async e=>{e.preventDefault();if(busy)return;clearError();let amount;try{amount=toKobo($("amount").value);}catch(err){showError(err.message);return;}
const payload={p_business_id:businessId,p_transaction_type:$("type").value,p_amount_kobo:amount,p_payment_method:$("method").value,p_category:$("category").value.trim(),p_transaction_date:$("date").value,p_description:$("description").value.trim()||null};
if(!payload.p_category||!payload.p_transaction_date){showError("Please complete the category and transaction date.");return;}
let metadataPayload=null;if(editingId){const reason=$("reason").value.trim();if(reason.length<10){showError("Please explain the metadata correction in at least 10 characters.");return;}metadataPayload={p_business_id:businessId,p_transaction_id:editingId,p_payment_method:payload.p_payment_method,p_category:payload.p_category,p_description:payload.p_description,p_reason:reason,p_branch_id:$("branch")?.value||null};}else{payload.p_idempotency_key=idempotencyKey;payload.p_correction_of_transaction_id=correctionOfId;payload.p_branch_id=$("branch")?.value||null;}
busy=true;$("saveButton").disabled=true;$("saveButton").textContent=editingId?"Saving correction…":"Saving transaction…";
try{const {error}=editingId?await supabase.rpc("update_transaction_metadata_by_branch",metadataPayload):await supabase.rpc("record_business_transaction_by_branch",payload);if(error)throw error;resetForm();clearError();try{await loadData();}catch(refreshError){showError("Your transaction was saved, but the history could not refresh. Please reload the page.");}}catch(err){showError(err.message||"We couldn't save this transaction. Please try again.");}finally{busy=false;$("saveButton").disabled=false;$("saveButton").textContent=editingId?"Save details":correctionOfId?"Save corrected transaction":"Save transaction";}});
$("cancelEdit").addEventListener("click",resetForm);$("range").addEventListener("change",()=>loadData().catch(e=>showError(e.message)));
async function init(){$("date").value=localToday();try{const session=await auth.requireAuth();if(!session)return;const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error||!Array.isArray(businesses))throw new Error("We couldn't verify your business access. Please try again.");const available=businesses.filter(x=>typeof x.business_id==="string");if(!available.length)throw new Error("No business is linked to this account yet.");const stored=localStorage.getItem(KEY),selected=available.find(x=>x.business_id===stored)||available[0];businessId=selected.business_id;localStorage.setItem(KEY,businessId);if(selected.member_role!=="owner")throw new Error("Business Finances is currently available to the business owner only.");
const {data:entitlements,error:planError}=await supabase.rpc("get_business_entitlements",{p_business_id:businessId});
if(planError||!entitlements?.features)throw new Error("The subscription's Business Finances access could not be confirmed.");
const overviewTier=entitlements.features["payroll.bulk_workspace"]?.config?.business_overview||"none";
document.documentElement.dataset.overviewTier=overviewTier;
if(overviewTier==="none")throw new Error("Business Finances are not included in this subscription. Upgrade to Starter or above to access them.");
if(overviewTier==="basic"){const option=$("range").querySelector('option[value="90"]');if(option)option.disabled=true;if($("range").value==="90")$("range").value="30";}
$("businessName").textContent=selected.business_name+" · Owner access";
const {data:branches,error:branchError}=await supabase.rpc("get_business_finance_branches",{p_business_id:businessId});
if(!branchError&&Array.isArray(branches)){financeBranches=branches;const select=$("branch");if(select){select.replaceChildren(new Option("Unassigned / general business",""));branches.forEach(item=>select.add(new Option(item.branch_name,item.branch_id)));$("branchField").hidden=branches.length===0;}}
await loadData();}catch(e){showError(e.message||"Unable to open Business Finances.");list.innerHTML='<div class="empty">Your financial records could not be loaded.</div>';}}
init();
})();