(function(){
"use strict";
const FOUNDER="f8c089b9-dfdc-4c85-a4fb-13cbfca621c1";
const KEY="yemzy_pay_selected_business_id";
const LAST_USER_KEY="yemzy_pay_last_user_id";
const PLAN_HINT_KEY="yemzy_pay_visual_plan:";
const authPage=/\/(login|register|forgot-password|reset-password)\.html$/.test(location.pathname);
const allowed=new Set(["free","starter","professional","business"]);
let activeUser=null;
function selectedBusiness(userId,list){const saved=localStorage.getItem(KEY+":"+userId)||localStorage.getItem(KEY);return list.find(x=>x.business_id===saved)||list[0]||null;}
function setPlan(plan,remember=false){const value=allowed.has(plan)?plan:"free";document.documentElement.dataset.plan=value;if(remember&&activeUser){try{localStorage.setItem(PLAN_HINT_KEY+activeUser,value);}catch(_){}}}
function addMenuLinks(){
 const drawer=document.getElementById("sideMenu");if(!drawer)return;
 const account=Array.from(drawer.querySelectorAll(".drawer-section")).find(x=>/ACCOUNT & SUPPORT/i.test(x.textContent));if(!account)return;
 if(!account.querySelector('[data-yp-subscription-link]')){
  const a=document.createElement("a");a.className="drawer-item";a.href="subscription.html?source=settings";a.dataset.ypSubscriptionLink="1";a.innerHTML='<span class="drawer-label">✦ Subscription & Plans</span>';const anchor=account.querySelector(".notification-drawer-link");account.insertBefore(a,anchor||account.firstChild);
 }
 if(activeUser===FOUNDER&&!account.querySelector('[data-yp-preview-link]')){
  const a=document.createElement("a");a.className="drawer-item";a.href="plan-preview.html";a.dataset.ypPreviewLink="1";a.innerHTML='<span class="drawer-label">◈ Plan Design Preview</span>';const subscription=account.querySelector('[data-yp-subscription-link]');account.insertBefore(a,subscription?subscription.nextSibling:null);
 }
}
function loadPremiumUiStyles(){
 const styles=[
  ["polish","./assets/plan-ui-polish.css"],
  ["workspace","./assets/premium-workspace.css"]
 ];
 styles.forEach(([name,href])=>{
  if(document.querySelector('link[data-yp-premium-ui="'+name+'"]'))return;
  const link=document.createElement("link");
  link.rel="stylesheet";
  link.href=href;
  link.dataset.ypPremiumUi=name;
  document.head.appendChild(link);
 });
}
function loadPremiumStylesForActivePlan(){
 const plan=document.documentElement.dataset.plan;
 if(plan==="professional"||plan==="business")loadPremiumUiStyles();
}
function applyCachedPlanBeforePaint(){
 try{
  const last=localStorage.getItem(LAST_USER_KEY);
  const hint=last&&localStorage.getItem(PLAN_HINT_KEY+last);
  setPlan(allowed.has(hint)?hint:"free");
 }catch(_){setPlan("free");}
 loadPremiumStylesForActivePlan();
}
applyCachedPlanBeforePaint();
async function init(){
 if(authPage){loadPremiumStylesForActivePlan();return;}
 if(!window.YemzyAuth||typeof window.YemzyAuth.getSession!=="function")return;
 try{
  const session=await window.YemzyAuth.getSession();const user=session&&session.user;if(!user)return;activeUser=user.id;try{localStorage.setItem(LAST_USER_KEY,user.id);}catch(_){}
  const client=window.YemzyAuth.getSupabaseClient();if(!client)return;
  const {data:businesses,error}=await client.rpc("get_my_businesses");
  if(!error&&Array.isArray(businesses)&&businesses.length){
   const business=selectedBusiness(user.id,businesses);
   if(business){const {data,error:entError}=await client.rpc("get_business_entitlements",{p_business_id:business.business_id});if(!entError&&data){setPlan(String(data.plan_code||"free").toLowerCase(),true);document.documentElement.dataset.planSource="server";}}
  }
  loadPremiumStylesForActivePlan();
  addMenuLinks();
  const drawer=document.getElementById("sideMenu");if(drawer)new MutationObserver(addMenuLinks).observe(drawer,{childList:true,subtree:true});
 }catch(error){console.warn("YEMZY PAY appearance: keeping the last known visual plan until the server can confirm it.",error);}
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",init,{once:true});else init();
window.YemzyPlanAppearance={refresh:init,setPreview:setPlan,clearPreview:function(){delete document.documentElement.dataset.plan;init();}};
})();