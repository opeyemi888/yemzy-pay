(function(){
  "use strict";
  if(window.__YEMZY_PAY_TRANSITION__)return;
  window.__YEMZY_PAY_TRANSITION__=true;
  var reduced=window.matchMedia&&window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var root=document.documentElement;
  var overlay=document.createElement("div");
  overlay.id="yp-page-transition";
  overlay.setAttribute("role","status");
  overlay.setAttribute("aria-live","polite");
  overlay.setAttribute("aria-label","YEMZY PAY is loading");
  overlay.innerHTML='<div class="yp-transition-inner"><svg class="yp-transition-mark" viewBox="0 0 384 313" aria-hidden="true"><path d="M0 0H100L192 112L160 144L0 0Z"/><path d="M284 0H384L224 144L192 112Z"/><path d="M160 140H224V313H160Z"/></svg><div class="yp-transition-wordmark">YEMZY <span>PAY</span></div><p class="yp-transition-caption">Business made simple</p></div>';
  root.appendChild(overlay);
  var hidden=false;
  var started=Date.now();
  function hide(){
    if(hidden)return;
    hidden=true;
    overlay.classList.add("yp-transition-leaving");
    window.setTimeout(function(){if(overlay.parentNode)overlay.parentNode.removeChild(overlay);},420);
  }
  function minimumDelay(){
    return reduced?180:Math.max(0,1780-(Date.now()-started));
  }
  function readyToHide(){
    window.setTimeout(hide,minimumDelay());
  }
  if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",readyToHide,{once:true});
  else readyToHide();

  function isInternalPageLink(anchor,event){
    if(!anchor||!anchor.href||anchor.target&&anchor.target!=="_self"||anchor.hasAttribute("download"))return false;
    if(event.defaultPrevented||event.button!==0||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return false;
    var url;try{url=new URL(anchor.href,location.href);}catch(_){return false;}
    if(url.origin!==location.origin||url.pathname===location.pathname&&url.search===location.search||url.hash&&url.pathname===location.pathname&&url.search===location.search)return false;
    if(url.protocol!=="http:"&&url.protocol!=="https:")return false;
    return true;
  }
  document.addEventListener("click",function(event){
    var anchor=event.target&&event.target.closest?event.target.closest("a[href]"):null;
    if(!isInternalPageLink(anchor,event))return;
    event.preventDefault();
    hidden=false;
    overlay.classList.remove("yp-transition-leaving");
    overlay.style.display="grid";
    window.setTimeout(function(){location.assign(anchor.href);},reduced?80:1450);
  },true);
  window.addEventListener("pageshow",function(event){
    if(event.persisted){
      hidden=false;started=Date.now();overlay.style.display="grid";overlay.classList.remove("yp-transition-leaving");
      window.setTimeout(hide,reduced?120:1650);
    }
  });
})();