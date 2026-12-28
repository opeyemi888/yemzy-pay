import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,x-client-info,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS"};
function json(body:Record<string,unknown>,status=200){return new Response(JSON.stringify(body),{status,headers:{...corsHeaders,"Content-Type":"application/json"}});}
function escapeHtml(value:unknown){return String(value??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]??c));}
function planLabel(code:string){if(code==="business"||code==="enterprise")return "Business/Enterprise";if(code==="professional")return "Professional";if(code==="starter")return "Starter";return "Free";}
async function sendGraphMail(accessToken:string,to:string,subject:string,html:string,text:string){
 const response=await fetch("https://graph.microsoft.com/v1.0/me/sendMail",{
  method:"POST",headers:{Authorization:"Bearer "+accessToken,"Content-Type":"application/json"},
  body:JSON.stringify({message:{subject,body:{contentType:"HTML",content:html},toRecipients:[{emailAddress:{address:to}}],internetMessageHeaders:[{name:"X-YEMZY-PAY-Support",value:"YEMZY-PAY"}]},saveToSentItems:true})
 });
 if(response.status!==202){const result=await response.json().catch(()=>({}));throw new Error(String(result?.error?.message??"Microsoft Graph did not accept the email.").slice(0,400));}
}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:corsHeaders});
 if(req.method!=="POST")return json({error:"Method not allowed"},405);
 const authorization=req.headers.get("Authorization");
 if(!authorization?.startsWith("Bearer "))return json({error:"Authentication required"},401);
 const supabaseUrl=Deno.env.get("SUPABASE_URL"),anonKey=Deno.env.get("SUPABASE_ANON_KEY")??Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
 const serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),clientId=Deno.env.get("MICROSOFT_CLIENT_ID"),clientSecret=Deno.env.get("MICROSOFT_CLIENT_SECRET");
 if(!supabaseUrl||!anonKey||!serviceKey||!clientId||!clientSecret)return json({error:"Outlook email delivery is not configured yet. Your support request is saved."},503);
 const userClient=createClient(supabaseUrl,anonKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
 const admin=createClient(supabaseUrl,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
 try{
  const {data:authData,error:authError}=await userClient.auth.getUser();
  if(authError||!authData.user)return json({error:"Invalid or expired session."},401);
  const body=await req.json().catch(()=>({}));
  const requestId=typeof body?.request_id==="string"?body.request_id:"";
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId))return json({error:"A valid support request reference is required."},400);
  const {data:ticket,error:ticketError}=await userClient.rpc("get_support_request_email_payload",{p_request_id:requestId});
  if(ticketError||!ticket)return json({error:"Support request not found."},404);
  const {data:refreshToken,error:refreshError}=await admin.rpc("get_support_mail_refresh_token");
  if(refreshError||!refreshToken)return json({error:"The YEMZY support Outlook mailbox has not been connected yet. Your request is safely saved."},503);
  const tokenResponse=await fetch("https://login.microsoftonline.com/consumers/oauth2/v2.0/token",{
   method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},
   body:new URLSearchParams({client_id:clientId,client_secret:clientSecret,grant_type:"refresh_token",refresh_token:refreshToken,scope:"openid profile offline_access User.Read Mail.Send"})
  });
  const tokens=await tokenResponse.json().catch(()=>({}));
  if(!tokenResponse.ok||!tokens.access_token)throw new Error("Outlook authorization expired or was revoked. Reconnect the support mailbox.");
  if(tokens.refresh_token){
   const {error}=await admin.rpc("store_support_mail_refresh_token",{p_refresh_token:tokens.refresh_token,p_mailbox_email:"yemzycare@outlook.com"});
   if(error)throw new Error("Outlook refreshed, but the renewed authorization could not be stored securely.");
  }
  const accessToken=String(tokens.access_token),reference=String(ticket.support_reference??"YEMZY PAY support");
  const plan=planLabel(String(ticket.plan_code??"free")),priority=String(ticket.priority??"normal").toUpperCase();
  const customer=String(ticket.submitter_name??"YEMZY PAY customer"),business=String(ticket.business_name??"Business not provided");
  const category=String(ticket.category??"other").replaceAll("_"," "),subject=String(ticket.subject??"Support request");
  const description=String(ticket.description??"");
  const createdAt=new Date(String(ticket.created_at??Date.now())).toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short",timeZone:"Africa/Lagos"});
  let supportStatus=String(ticket.support_notification_status??"pending"),ackStatus=String(ticket.customer_ack_status??"pending");
  const errors:string[]=[];
  if(supportStatus!=="sent"){
   try{
    const html=`<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6"><h2 style="color:#142B4A">New YEMZY PAY support request</h2><p><strong>Ticket:</strong> ${escapeHtml(reference)}</p><p><strong>Customer:</strong> ${escapeHtml(customer)}<br><strong>Email:</strong> ${escapeHtml(ticket.submitter_email)}<br><strong>Business:</strong> ${escapeHtml(business)}<br><strong>Plan:</strong> ${escapeHtml(plan)}<br><strong>Priority:</strong> ${escapeHtml(priority)}<br><strong>Category:</strong> ${escapeHtml(category)}<br><strong>Submitted:</strong> ${escapeHtml(createdAt)}</p><hr><h3>${escapeHtml(subject)}</h3><p style="white-space:pre-wrap">${escapeHtml(description)}</p></div>`;
    const text=[`New YEMZY PAY support request`,`Ticket: ${reference}`,`Customer: ${customer}`,`Email: ${ticket.submitter_email}`,`Business: ${business}`,`Plan: ${plan}`,`Priority: ${priority}`,`Category: ${category}`,`Submitted: ${createdAt}`,"",subject,"",description].join("\n");
    await sendGraphMail(accessToken,"yemzycare@outlook.com",`[${plan} · ${priority}] ${reference} — ${subject}`,html,text);
    const {error}=await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"support_notification",p_status:"sent",p_error:null});
    if(error)throw error;supportStatus="sent";
   }catch(error){const detail=error instanceof Error?error.message:"Support notification failed.";errors.push(detail);await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"support_notification",p_status:"failed",p_error:detail});supportStatus="failed";}
  }
  if(ackStatus!=="sent"){
   try{
    const html=`<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6"><h2 style="color:#142B4A">We've received your request</h2><p>Hello ${escapeHtml(customer)},</p><p>Thank you for contacting YEMZY PAY. Your support request has been recorded successfully.</p><p><strong>Ticket reference:</strong> ${escapeHtml(reference)}<br><strong>Subject:</strong> ${escapeHtml(subject)}</p><p>Our team will review your request and respond as soon as possible. Response times may vary depending on the nature and volume of requests.</p><p>Thank you for your patience,<br>YEMZY PAY Support</p></div>`;
    const text=`Hello ${customer},\n\nWe've received your YEMZY PAY support request.\nTicket reference: ${reference}\nSubject: ${subject}\n\nOur team will review your request and respond as soon as possible. Response times may vary depending on the nature and volume of requests.\n\nYEMZY PAY Support`;
    await sendGraphMail(accessToken,String(ticket.submitter_email),`We received your YEMZY PAY request — ${reference}`,html,text);
    const {error}=await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"customer_acknowledgement",p_status:"sent",p_error:null});
    if(error)throw error;ackStatus="sent";
   }catch(error){const detail=error instanceof Error?error.message:"Customer acknowledgement failed.";errors.push(detail);await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"customer_acknowledgement",p_status:"failed",p_error:detail});ackStatus="failed";}
  }
  return json({support_reference:reference,support_notification_status:supportStatus,customer_ack_status:ackStatus,...(errors.length?{email_errors:errors}:{})},supportStatus==="sent"?200:502);
 }catch(error){console.error("Microsoft Graph support delivery failed:",error);return json({error:error instanceof Error?error.message:"Support request saved, but Outlook email delivery failed."},502);}
});
