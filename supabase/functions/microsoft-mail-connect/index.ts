import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const allowedAdmins = new Set(["opeyemirufai884@gmail.com","rufaimuhammed234@gmail.com"]);
const redirectUri = Deno.env.get("MICROSOFT_REDIRECT_URI")
  ?? "https://ufvgojmafmmwgfuohxph.supabase.co/functions/v1/microsoft-mail-callback";

function base64url(bytes: Uint8Array) {
  let binary = ""; for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
}
async function sign(value: string, secret: string) {
  const key = await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
  return base64url(new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(value))));
}
function json(body: Record<string,unknown>,status=200) {
  return new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS"}});
}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:{"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS"}});
 if(req.method!=="POST") return json({error:"Method not allowed"},405);
 const auth=req.headers.get("Authorization");
 if(!auth?.startsWith("Bearer ")) return json({error:"Sign in required"},401);
 const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY")??Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
 const clientId=Deno.env.get("MICROSOFT_CLIENT_ID"),clientSecret=Deno.env.get("MICROSOFT_CLIENT_SECRET");
 if(!url||!anon||!clientId||!clientSecret) return json({error:"Microsoft email connection is not configured yet."},503);
 const supabase=createClient(url,anon,{global:{headers:{Authorization:auth}},auth:{persistSession:false,autoRefreshToken:false}});
 const {data,error}=await supabase.auth.getUser();
 if(error||!data.user) return json({error:"Your session is invalid. Sign in again."},401);
 if(!allowedAdmins.has((data.user.email??"").toLowerCase())) return json({error:"Only the YEMZY PAY founder can connect the support mailbox."},403);
 const requestBody=await req.json().catch(()=>({}));
 if(requestBody?.action==="status"){
  const serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!serviceKey)return json({error:"Support mailbox status is unavailable."},503);
  const admin=createClient(url,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data:status,error:statusError}=await admin.rpc("get_support_mail_connection_status");
  if(statusError)return json({error:"Could not read support mailbox status."},500);
  return json(status??{connected:false,mailbox_email:"yemzycare@outlook.com"});
 }
 const stateSecret=clientSecret;
 const payload=base64url(new TextEncoder().encode(JSON.stringify({uid:data.user.id,iat:Date.now(),nonce:crypto.randomUUID()})));
 const signature=await sign(payload,stateSecret);
 const state=payload+"."+signature;
 const params=new URLSearchParams({
  client_id:clientId,response_type:"code",redirect_uri:redirectUri,response_mode:"query",
  scope:"openid profile offline_access User.Read Mail.Send",state,
  prompt:"select_account"
 });
 return json({authorization_url:"https://login.microsoftonline.com/consumers/oauth2/v2.0/authorize?"+params.toString()});
});
