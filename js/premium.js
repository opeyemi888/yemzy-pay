(function(){
"use strict";
const reduceMotion=window.matchMedia&&window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const authPages=/\/(login|register|setup|forgot-password|reset-password)\.html$/.test(location.pathname);
function wordmarkMarkup(){return '<div class="yemzy-brand-stage" role="img" aria-label="YEMZY PAY. Business made simple."><svg class="yp-writing-mark" viewBox="0 0 430 76" role="presentation" aria-hidden="true"><text class="yp-write-yemzy" x="44" y="55">YEMZY</text><text class="yp-write-pay" x="270" y="55">PAY</text></svg><span class="yp-tagline">Business made simple.</span></div>';}
function installBranding(){
 if(authPages){const wrap=document.querySelector(".auth-wrap,.setup-wrap");const heading=wrap&&wrap.querySelector(".auth-heading,.setup-heading");if(heading&&!wrap.querySelector(".yemzy-brand-stage"))heading.insertAdjacentHTML("beforebegin",wordmarkMarkup());}
 if(/\/dashboard\.html$/.test(location.pathname)){const brand=document.querySelector(".brand-name");if(brand&&!brand.querySelector(".yp-header-wordmark")){brand.innerHTML='<span class="yp-header-wordmark">YEMZY PAY</span>';brand.setAttribute("aria-label","YEMZY PAY");}}
 document.querySelectorAll(".brand-motto,.brand-sub").forEach(el=>{if(el.textContent.trim()==="Payroll. Simplified.")el.textContent="Business made simple.";});
}
function animateMetric(el){
 if(reduceMotion||!el||el.dataset.ypAnimating==="1"||el.dataset.ypCounted===el.textContent.trim())return;
 const raw=el.textContent.trim(),match=raw.match(/^([^0-9−-]*)(-?\d[\d,]*(?:\.\d+)?)(.*)$/);if(!match)return;
 const target=Number(match[2].replace(/,/g,""));if(!Number.isFinite(target)||Math.abs(target)>1e12)return;
 const decimals=(match[2].split(".")[1]||"").length;el.dataset.ypCounted=raw;el.dataset.ypAnimating="1";
 const start=performance.now(),duration=650,formatter=new Intl.NumberFormat("en-NG",{minimumFractionDigits:decimals,maximumFractionDigits:decimals});
 function frame(now){const p=Math.min(1,(now-start)/duration),eased=1-Math.pow(1-p,3);el.textContent=match[1]+formatter.format(target*eased)+match[3];if(p<1)requestAnimationFrame(frame);else{el.textContent=raw;delete el.dataset.ypAnimating;}}
 requestAnimationFrame(frame);
}
function observeMetrics(){if(reduceMotion)return;document.querySelectorAll(".stat-value,.metric-value,.overview-value").forEach(el=>{if(el.textContent.trim()!=="—")animateMetric(el);const observer=new MutationObserver(()=>animateMetric(el));observer.observe(el,{childList:true,characterData:true,subtree:true});});}
function animateProfitLossChart(){
 if(reduceMotion)return;
 const container=document.getElementById("profitLossChart");
 if(!container)return;
 const draw=()=>{
  const paths=Array.from(container.querySelectorAll("svg path"));
  const line=paths.find(path=>path.getAttribute("fill")==="none"&&path.getAttribute("stroke")&&path.getAttribute("stroke")!=="none");
  if(!line||line.dataset.ypDrawn==="1")return;
  try{
   const length=line.getTotalLength();
   if(!Number.isFinite(length)||length<=0)return;
   line.dataset.ypDrawn="1";
   line.style.setProperty("--yp-line-length",String(length));
   line.classList.add("yp-draw-line");
  }catch(_){}
 };
 const observer=new MutationObserver(draw);
 observer.observe(container,{childList:true,subtree:true});
 draw();
}
function init(){installBranding();observeMetrics();animateProfitLossChart();}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",init,{once:true});else init();
})();