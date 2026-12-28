import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const corsHeaders={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,x-client-info,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS"};
function json(body:Record<string,unknown>,status=200){return new Response(JSON.stringify(body),{status,headers:{...corsHeaders,"Content-Type":"application/json"}});}
function escapeHtml(value:unknown){return String(value??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]??c));}
function planLabel(code:string){if(code==="business"||code==="enterprise")return "Business/Enterprise";if(code==="professional")return "Professional";if(code==="starter")return "Starter";return "Free";}
async function sendMail(apiKey:string,secretKey:string,to:string,toName:string,subject:string,html:string,text:string,replyTo:string){
 const response=await fetch("https://api.mailjet.com/v3.1/send",{method:"POST",headers:{"Authorization":"Basic "+btoa(apiKey+":"+secretKey),"Content-Type":"application/json"},body:JSON.stringify({Messages:[{From:{Email:"yemzycare@outlook.com",Name:"YEMZY PAY Support"},To:[{Email:to,Name:toName}],ReplyTo:{Email:replyTo,Name:"YEMZY PAY Support"},Subject:subject,TextPart:text,HTMLPart:html,CustomID:"YEMZY-PAY-Support"}]})});
 const result=await response.json().catch(()=>({}));const message=result?.Messages?.[0];
 if(!response.ok||message?.Status!=="success"){const detail=message?.Errors?.map((item:any)=>item?.ErrorMessage).filter(Boolean).join("; ");throw new Error(String(detail||result?.ErrorMessage||"Mailjet did not accept the email.").slice(0,400));}
}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:corsHeaders});
 if(req.method!=="POST")return json({error:"Method not allowed"},405);
 const authorization=req.headers.get("Authorization");if(!authorization?.startsWith("Bearer "))return json({error:"Authentication required"},401);
 const supabaseUrl=Deno.env.get("SUPABASE_URL"),anonKey=Deno.env.get("SUPABASE_ANON_KEY")??Deno.env.get("SUPABASE_PUBLISHABLE_KEY"),apiKey=Deno.env.get("MAILJET_API_KEY"),secretKey=Deno.env.get("MAILJET_SECRET_KEY");
 if(!supabaseUrl||!anonKey||!apiKey||!secretKey)return json({error:"Mailjet email delivery is not configured yet. Your support request is saved."},503);
 const userClient=createClient(supabaseUrl,anonKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
 try{
  const {data:authData,error:authError}=await userClient.auth.getUser();if(authError||!authData.user)return json({error:"Invalid or expired session."},401);
  const body=await req.json().catch(()=>({})),requestId=typeof body?.request_id==="string"?body.request_id:"";
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId))return json({error:"A valid support request reference is required."},400);
  const {data:ticket,error:ticketError}=await userClient.rpc("get_support_request_email_payload",{p_request_id:requestId});if(ticketError||!ticket)return json({error:"Support request not found."},404);
  const reference=String(ticket.support_reference??"YEMZY PAY support"),plan=planLabel(String(ticket.plan_code??"free")),priority=String(ticket.priority??"normal").toUpperCase(),customer=String(ticket.submitter_name??"YEMZY PAY customer"),customerEmail=String(ticket.submitter_email??"");
  if(!customerEmail||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(customerEmail))return json({error:"The support request does not contain a valid customer email address."},422);
  const business=String(ticket.business_name??"Business not provided"),category=String(ticket.category??"other").replaceAll("_"," "),subject=String(ticket.subject??"Support request"),description=String(ticket.description??"");
  const createdAt=new Date(String(ticket.created_at??Date.now())).toLocaleString("en-NG",{dateStyle:"medium",timeStyle:"short",timeZone:"Africa/Lagos"});
  let supportStatus=String(ticket.support_notification_status??"pending"),ackStatus=String(ticket.customer_ack_status??"pending");const errors:string[]=[];
  if(supportStatus!=="sent"){try{
   const html=`<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6"><h2 style="color:#142B4A">New YEMZY PAY support request</h2><p><strong>Ticket:</strong> ${escapeHtml(reference)}</p><p><strong>Customer:</strong> ${escapeHtml(customer)}<br><strong>Email:</strong> ${escapeHtml(customerEmail)}<br><strong>Business:</strong> ${escapeHtml(business)}<br><strong>Plan:</strong> ${escapeHtml(plan)}<br><strong>Priority:</strong> ${escapeHtml(priority)}<br><strong>Category:</strong> ${escapeHtml(category)}<br><strong>Submitted:</strong> ${escapeHtml(createdAt)}</p><hr><h3>${escapeHtml(subject)}</h3><p style="white-space:pre-wrap">${escapeHtml(description)}</p></div>`;
   const text=[`New YEMZY PAY support request`,`Ticket: ${reference}`,`Customer: ${customer}`,`Email: ${customerEmail}`,`Business: ${business}`,`Plan: ${plan}`,`Priority: ${priority}`,`Category: ${category}`,`Submitted: ${createdAt}`,"",subject,"",description].join("\n");
   await sendMail(apiKey,secretKey,"yemzycare@outlook.com","YEMZY PAY Support",`[${plan} · ${priority}] ${reference} — ${subject}`,html,text,customerEmail);
   const {error}=await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"support_notification",p_status:"sent",p_error:null});if(error)throw error;supportStatus="sent";
  }catch(error){const detail=error instanceof Error?error.message:"Support notification failed.";errors.push(detail);await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"support_notification",p_status:"failed",p_error:detail});supportStatus="failed";}}
  if(ackStatus!=="sent"){try{
   const html=`<div style="font-family:Arial,sans-serif;color:#263445;line-height:1.6"><h2 style="color:#142B4A">We've received your request</h2><p>Hello ${escapeHtml(customer)},</p><p>Thank you for contacting YEMZY PAY. Your support request has been recorded successfully.</p><p><strong>Ticket reference:</strong> ${escapeHtml(reference)}<br><strong>Subject:</strong> ${escapeHtml(subject)}</p><p>Our team will review your request and respond as soon as possible. Response times may vary depending on the nature and volume of requests.</p><p>Thank you for your patience,<br>YEMZY PAY Support</p></div>`;
   const text=`Hello ${customer},\n\nWe've received your YEMZY PAY support request.\nTicket reference: ${reference}\nSubject: ${subject}\n\nOur team will review your request and respond as soon as possible. Response times may vary depending on the nature and volume of requests.\n\nYEMZY PAY Support`;
   await sendMail(apiKey,secretKey,customerEmail,customer,`We received your YEMZY PAY request — ${reference}`,html,text,"yemzycare@outlook.com");
   const {error}=await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"customer_acknowledgement",p_status:"sent",p_error:null});if(error)throw error;ackStatus="sent";
  }catch(error){const detail=error instanceof Error?error.message:"Customer acknowledgement failed.";errors.push(detail);await userClient.rpc("record_support_email_delivery",{p_request_id:requestId,p_email_kind:"customer_acknowledgement",p_status:"failed",p_error:detail});ackStatus="failed";}}
  return json({support_reference:reference,support_notification_status:supportStatus,customer_ack_status:ackStatus,...(errors.length?{email_errors:errors}:{})},supportStatus==="sent"?200:502);
 }catch(error){console.error("Mailjet support delivery failed:",error);return json({error:error instanceof Error?error.message:"Support request saved, but email delivery failed."},502);}
});
