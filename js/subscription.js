(function(){
"use strict";
const KEY="yemzy_pay_selected_business_id";
const FOUNDER_USER_ID="f8c089b9-dfdc-4c85-a4fb-13cbfca621c1";
const plans=[
 {code:"free",name:"FREE",desc:"The essentials to organise a growing team.",features:["Up to 10 employees","Individual payroll drafts","1-month payroll history","Employee and salary management","Standard dashboard","1 owner seat · no team invitations"]},
 {code:"starter",name:"STARTER",desc:"More structure for small and growing businesses.",features:["Up to 30 employees","Combined payroll drafts","6-month payroll history","Basic business overview","Basic financial reports","3 team seats · owner included","Standard team roles"]},
 {code:"professional",name:"PROFESSIONAL",desc:"Advanced control for established teams.",featured:true,features:["Up to 500 employees","200 rows per bulk spreadsheet","Advanced payroll preparation and approvals","24-month payroll history","Salary history and employee tools","Detailed reports and exports","8 team seats · owner included","Standard team roles","High-priority support"]},
 {code:"business",name:"BUSINESS / ENTERPRISE",desc:"Organisation-wide capabilities for complex operations.",features:["Up to 5,000 employees","1,000 rows per bulk spreadsheet","26 team seats total · owner + 25 members","Additional team seats available on request","Advanced custom roles and granular permissions","Multi-branch and department controls","Advanced payroll and import approval workflows","Executive business intelligence and workforce analytics","Dedicated enterprise services","Business-level security and audit controls"]}
];
const fmt=n=>new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:0}).format(n);
let client=null,businessId=null,currentPlan="free",catalog=[],period="monthly",isAdmin=false;
const grid=document.getElementById("planGrid"),notice=document.getElementById("subNotice");
function message(text,type){notice.textContent=text;notice.className="notice "+(type||"");notice.hidden=false}
function hideMessage(){notice.hidden=true}
function currentBusiness(userId,businesses){const chosen=localStorage.getItem(KEY+":"+userId)||localStorage.getItem(KEY);return businesses.find(x=>x.business_id===chosen)||businesses[0]}
function render(){
 grid.replaceChildren();
 plans.forEach(plan=>{
  const row=catalog.find(x=>x.plan_code===plan.code)||{};
  const price=(row.prices||{})[period];
  const card=document.createElement("article");card.className="plan-card"+(plan.featured?" featured":"");
  if(plan.featured){const tag=document.createElement("span");tag.className="plan-tag";tag.textContent="MOST POPULAR";card.append(tag)}
  const h=document.createElement("h2");h.textContent=plan.name;card.append(h);
  const d=document.createElement("p");d.className="plan-desc";d.textContent=plan.desc;card.append(d);
  const p=document.createElement("div");p.className="price";p.textContent=price==null?"Contact us":fmt(price/100);
  if(price!=null){const small=document.createElement("small");small.textContent=period==="yearly"?"/ year":"/ "+(period==="daily"?"day":period==="weekly"?"week":"month");p.append(small)}card.append(p);
  const annual=document.createElement("div");annual.className="annual-note";annual.textContent=period==="yearly"&&plan.code!=="free"?"2 months free · billed annually":(plan.code===currentPlan?"Your current plan":"");card.append(annual);
  const rule=document.createElement("div");rule.className="plan-rule";card.append(rule);
  const fh=document.createElement("h3");fh.textContent="WHAT'S INCLUDED";card.append(fh);
  const ul=document.createElement("ul");ul.className="feature-list";plan.features.forEach(t=>{const li=document.createElement("li");li.textContent=t;ul.append(li)});card.append(ul);
  const btn=document.createElement("button");btn.className="plan-action";btn.type="button";
  btn.textContent=plan.code===currentPlan?"Current plan":isAdmin?"Switch to "+plan.name:plan.code==="free"?"Choose Free":"Upgrade to unlock";
  btn.disabled=plan.code===currentPlan;btn.addEventListener("click",()=>choose(plan.code));card.append(btn);grid.append(card);
 });
}
async function choose(code){
 if(code===currentPlan)return;
 if(isAdmin){
  const reason="Development subscription testing from the subscription page";
  message("Applying the selected plan securely…");
  const {data,error}=await client.rpc("platform_admin_assign_business_plan",{p_business_id:businessId,p_plan_code:code,p_reason:reason});
  if(error){message(error.message,"error");return}
  currentPlan=code;message("Development plan changed. The backend will enforce "+code+" entitlements for this business.","success");render();return;
 }
 if(code==="free"){message("Your business is already on Free or the Free plan change must be processed through subscription management. Existing records are preserved.");return}
 message("Upgrade to unlock this plan. Secure payments are coming soon.");
}
async function init(){
 try{
  if(!window.YemzyAuth)throw new Error("Secure sign-in is unavailable. Please sign in again.");
  await window.YemzyAuth.requireAuth();client=window.YemzyAuth.getSupabaseClient();
  const {data:userData,error:userError}=await client.auth.getUser();if(userError||!userData.user)throw new Error("Your session has expired.");
  isAdmin=userData.user.id===FOUNDER_USER_ID && userData.user.app_metadata?.platform_admin===true;
  const {data:businesses,error}=await client.rpc("get_my_businesses");if(error||!Array.isArray(businesses)||!businesses.length)throw new Error("No business workspace is available for this account.");
  const selected=currentBusiness(userData.user.id,businesses);businessId=selected.business_id;
  if(selected.member_role!=="owner"&&!isAdmin){
   grid.replaceChildren();
   const restricted=document.createElement("div");restricted.className="loading";
   restricted.textContent="Subscription and billing controls are reserved for the business owner. This invitation gives you access to assigned work in the business workspace; it does not upgrade your personal account.";
   grid.append(restricted);
   document.querySelectorAll("[data-period]").forEach(button=>{button.hidden=true;button.style.display="none";});
   const hint=document.getElementById("billingHint");if(hint)hint.hidden=true;
   return;
  }
  const {data:ent,error:entError}=await client.rpc("get_business_entitlements",{p_business_id:businessId});if(entError)throw entError;currentPlan=ent.plan_code||"free";
   const lagosDate=value=>value?new Date(value).toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short",timeZone:"Africa/Lagos"}):"";
   if(ent.in_grace_period){message("Your "+String(ent.plan_code||"paid").toUpperCase()+" subscription expired on "+lagosDate(ent.current_period_end)+". Your grace period ends "+lagosDate(ent.grace_period_ends_at)+". You can still view, export and prepare payroll drafts, but payroll execution is paused until renewal.","error");}
   else if(ent.subscription_expired){message("Your paid subscription and grace period ended on "+lagosDate(ent.grace_period_ends_at)+". Your workspace is now using Free entitlements. Existing records are preserved; renew to restore paid features.","error");}
   else if(ent.cancel_at_period_end&&ent.current_period_end){message("Your subscription is scheduled to end on "+lagosDate(ent.current_period_end)+". You can continue using the plan until that exact time.","error");}
  const {data:cat,error:catError}=await client.rpc("get_subscription_catalog");if(catError)throw catError;catalog=Array.isArray(cat)?cat:[];
  render();
 }catch(e){grid.innerHTML="";const el=document.createElement("div");el.className="loading";el.textContent=e.message||"We couldn't load subscription details.";grid.append(el)}
}
document.querySelectorAll("[data-period]").forEach(b=>b.addEventListener("click",()=>{period=b.dataset.period;document.querySelectorAll("[data-period]").forEach(x=>x.classList.toggle("active",x===b));document.getElementById("billingHint").textContent=period==="yearly"?"Pay for 10 months and get 2 months free.":period==="daily"?"Daily access is billed every 24 hours.":period==="weekly"?"Weekly access is billed every 7 days.":"Flexible monthly billing. Cancel before your next renewal.";render()}));
document.getElementById("closeSubscription").addEventListener("click",async()=>{const params=new URLSearchParams(location.search);if(params.get("source")==="onboarding"&&client&&businessId){const {error}=await client.rpc("dismiss_my_first_plan_prompt",{p_business_id:businessId});if(error){message("We couldn't save your choice to view plans later. Please try again.","error");return}}location.href=params.get("source")==="settings"?"settings.html":"dashboard.html"});
init();
})();