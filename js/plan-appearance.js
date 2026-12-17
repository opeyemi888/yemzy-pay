(function(){
"use strict";
const FOUNDER="f8c089b9-dfdc-4c85-a4fb-13cbfca621c1";
const KEY="yemzy_pay_selected_business_id";
const allowed=new Set(["free","starter","professional","business"]);
function selectedBusiness(userId,list){
 const saved=localStorage.getItem(KEY+":"+userId)||localStorage.getItem(KEY);
 return list.find(x=>x.business_id===saved)||list[0]||null;
}
function setPlan(plan){document.documentElement.dataset.plan=allowed.has(plan)?plan:"free";}
async function init(){
 const root=document.documentElement;
 setPlan("free");
 if(!window.YemzyAuth||typeof window.YemzyAuth.getSession!=="function")return;
 try{
  const session=await window.YemzyAuth.getSession();
  const user=session&&session.user;if(!user)return;
  const client=window.YemzyAuth.getSupabaseClient();if(!client)return;
  const {data:businesses,error}=await client.rpc("get_my_businesses");
  if(error||!Array.isArray(businesses)||!businesses.length)return;
  const business=selectedBusiness(user.id,businesses);if(!business)return;
  const {data,error:entError}=await client.rpc("get_business_entitlements",{p_business_id:business.business_id});
  if(entError||!data)return;
  const plan=String(data.plan_code||"free").toLowerCase();
  setPlan(plan);
  root.dataset.planSource="server";
 }catch(error){console.warn("YEMZY PAY appearance: using safe Free appearance.",error);setPlan("free");}
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",init,{once:true});else init();
window.YemzyPlanAppearance={refresh:init,setPreview:setPlan,clearPreview:function(){delete document.documentElement.dataset.plan;init();}};
})();