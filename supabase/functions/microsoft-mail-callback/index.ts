import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const expectedMailbox="yemzycare@outlook.com";
const redirectUri=Deno.env.get("MICROSOFT_REDIRECT_URI")
 ?? "https://ufvgojmafmmwgfuohxph.supabase.co/functions/v1/microsoft-mail-callback";
function base64url(bytes:Uint8Array){let b="";for(const x of bytes)b+=String.fromCharCode(x);return btoa(b).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");}
function decode(value:string){const b=value.replace(/-/g,"+").replace(/_/g,"/");return new TextDecoder().decode(Uint8Array.from(atob(b+"=".repeat((4-b.length%4)%4)),c=>c.charCodeAt(0)));}
async function sign(value:string,secret:string){const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);return base64url(new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(value))));}
function page(title:string,message:string,success=false){const color=success?"#0F9D75":"#B42318";return new Response(`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title></head><body style="font-family:system-ui;background:#F4F7FA;color:#263445;padding:24px"><main style="max-width:520px;margin:8vh auto;background:white;border:1px solid #E2E8F0;border-radius:14px;padding:24px"><h2 style="color:#142B4A">YEMZY PAY · Outlook connection</h2><p style="color:${color};line-height:1.6">${message}</p><p><a href="https://opeyemi888.github.io/yemzy-pay/dev/support.html" style="color:#142B4A;font-weight:700">Return to YEMZY PAY</a></p></main></body></html>`,{status:success?200:400,headers:{"Content-Type":"text/html; charset=utf-8","Cache-Control":"no-store"} });}
Deno.serve(async(req:Request)=>{
 if(req.method!=="GET")return page("Invalid request","This Microsoft sign-in callback must be opened by Microsoft.");
 const u=new URL(req.url),code=u.searchParams.get("code"),state=u.searchParams.get("state"),providerError=u.searchParams.get("error_description");
 if(providerError)return page("Connection cancelled","Microsoft did not complete the connection. You can return to YEMZY PAY and try again.");
 const clientId=Deno.env.get("MICROSOFT_CLIENT_ID"),clientSecret=Deno.env.get("MICROSOFT_CLIENT_SECRET");
 const supabaseUrl=Deno.env.get("SUPABASE_URL"),serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 if(!code||!state||!clientId||!clientSecret||!supabaseUrl||!serviceKey)return page("Connection unavailable","The Outlook connection could not be completed. Please check the setup and try again.");
 try{
  const [payload,provided]=state.split(".");
  if(!payload||!provided||provided!==await sign(payload,clientSecret))return page("Invalid connection","The sign-in state could not be verified. Start the connection again.");
  const stateData=JSON.parse(decode(payload));
  if(!stateData.uid||Date.now()-Number(stateData.iat)>10*60*1000||Date.now()<Number(stateData.iat))return page("Connection expired","This sign-in request expired. Start the connection again.");
  const tokenResponse=await fetch("https://login.microsoftonline.com/consumers/oauth2/v2.0/token",{
   method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},
   body:new URLSearchParams({client_id:clientId,client_secret:clientSecret,grant_type:"authorization_code",code,redirect_uri:redirectUri,scope:"openid profile offline_access User.Read Mail.Send"})
  });
  const tokens=await tokenResponse.json().catch(()=>({}));
  if(!tokenResponse.ok||!tokens.refresh_token)throw new Error("Microsoft did not return a renewable mail authorization.");
  const meResponse=await fetch("https://graph.microsoft.com/v1.0/me?$select=displayName,mail,userPrincipalName",{
   headers:{Authorization:"Bearer "+tokens.access_token}
  });
  const me=await meResponse.json().catch(()=>({}));
  const mailbox=String(me.mail||me.userPrincipalName||"").toLowerCase();
  if(!meResponse.ok||mailbox!==expectedMailbox)throw new Error("Please sign in with yemzycare@outlook.com. The connected Microsoft mailbox did not match.");
  const admin=createClient(supabaseUrl,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
  const {error}=await admin.rpc("store_support_mail_refresh_token",{p_refresh_token:tokens.refresh_token,p_mailbox_email:expectedMailbox});
  if(error)throw new Error("Microsoft authorized the mailbox, but secure token storage failed. Please retry.");
  return page("Outlook connected","Your YEMZY PAY support mailbox yemzycare@outlook.com is connected successfully. Automatic support emails can now be sent from this mailbox.",true);
 }catch(error){
  console.error("Microsoft support mailbox connection failed:",error);
  const message=error instanceof Error?error.message:"The Outlook connection failed.";
  return page("Connection failed",message);
 }
});
