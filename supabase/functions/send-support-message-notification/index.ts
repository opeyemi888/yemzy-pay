import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,x-client-info,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS"};
const json=(body:Record<string,unknown>,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
const esc=(v:unknown)=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]??c));
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"Method not allowed"},405);
 const auth=req.headers.get("Authorization");
 if(!auth?.startsWith("Bearer "))return json({error:"Authentication required"},401);
 const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_ANON_KEY")??Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
 const api=Deno.env.get("MAILJET_API_KEY"),secret=Deno.env.get("MAILJET_SECRET_KEY");
 if(!url||!key||!api||!secret)return json({error:"Email notification is not configured."},503);
 const client=createClient(url,key,{global:{headers:{Authorization:auth}},auth:{persistSession:false,autoRefreshToken:false}});
 try{
  const {data:userData,error:userError}=await client.auth.getUser();
  if(userError||!userData.user)return json({error:"Invalid session."},401);
  const body=await req.json().catch(()=>({})),id=typeof body?.message_id==="string"?body.message_id:"";
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id))return json({error:"A valid message ID is required."},400);
  const {data:p,error}=await client.rpc("get_support_message_email_payload",{p_message_id:id});
  if(error||!p)return json({error:"Message notification details are unavailable."},403);
  const isCustomer=p.sender_role==="customer",to=String(p.recipient_email||"");
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(to))return json({error:"Recipient email is invalid."},422);
  const ref=String(p.support_reference||"YEMZY PAY Support"),subject=String(p.subject||"Support conversation"),name=String(p.submitter_name||"Customer");
  const message=String(p.message||""),label=isCustomer?"New customer message":"YEMZY PAY Support replied";
  const html=`<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.65"><h2 style="color:#142B4A">${label}</h2><p><strong>Ticket:</strong> ${esc(ref)}<br><strong>Subject:</strong> ${esc(subject)}</p><p>${isCustomer?"Customer "+esc(name)+" sent a new message:":"YEMZY PAY Support sent you a reply:"}</p><div style="white-space:pre-wrap;padding:14px;background:#F3F6FA;border-radius:10px">${esc(message)}</div><p>Open YEMZY PAY Help &amp; Support to view the full conversation and reply.</p></div>`;
  const text=[label,"Ticket: "+ref,"Subject: "+subject,"",message,"","Open YEMZY PAY Help & Support to view the full conversation."].join("\n");
  const response=await fetch("https://api.mailjet.com/v3.1/send",{method:"POST",headers:{"Authorization":"Basic "+btoa(api+":"+secret),"Content-Type":"application/json"},body:JSON.stringify({Messages:[{From:{Email:"yemzycare@outlook.com",Name:"YEMZY PAY Support"},To:[{Email:to,Name:String(p.recipient_name||"")}],ReplyTo:{Email:String(p.reply_to||"yemzycare@outlook.com"),Name:"YEMZY PAY Support"},Subject:"["+ref+"] "+label+" — "+subject,TextPart:text,HTMLPart:html,CustomID:"YEMZY-PAY-Support-Chat"}]})});
  const result=await response.json().catch(()=>({})),status=result?.Messages?.[0]?.Status;
  if(!response.ok||status!=="success")throw new Error(String(result?.Messages?.[0]?.Errors?.[0]?.ErrorMessage||"Mailjet did not accept the notification.").slice(0,300));
  return json({sent:true});
 }catch(e){console.error("Support chat email notification failed:",e);return json({error:e instanceof Error?e.message:"Email notification failed."},502);}
});