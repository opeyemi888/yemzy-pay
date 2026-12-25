(function(){
  "use strict";
  const BUCKET="yemzy-verification-documents";
  const app=document.getElementById("businessVerificationApp");
  const form=document.getElementById("businessVerificationForm");
  const businessFields=document.getElementById("verificationBusinessFields");
  const docFields=document.getElementById("verificationDocumentFields");
  const typeInput=document.getElementById("verificationType");
  const sendButton=document.getElementById("sendBusinessVerification");
  const formMessage=document.getElementById("verificationFormMessage");
  const choices=[...document.querySelectorAll("[data-verification-type]")];
  if(!app||!form)return;
  let supabase=null,businessId=null,business=null,selectedType=null,busy=false;
  const forcedType=app?.dataset.verificationPageType||null;
  const $=id=>document.getElementById(id);
  function message(target,title,body,kind){
    if(!target)return;
    target.hidden=false;target.className="info-banner"+(kind?" message-"+kind:"");
    target.replaceChildren();
    const strong=document.createElement("strong"),p=document.createElement("p");
    strong.textContent=title;p.textContent=body;target.append(strong,p);
  }
  function field(label,name,type,required,placeholder,options,helpText){
    const wrap=document.createElement("label");wrap.className="verification-field";
    const caption=document.createElement("span");caption.className="verification-field-label";caption.textContent=label;wrap.append(caption);
    let input;
    if(type==="select"){
      input=document.createElement("select");input.className="verification-native-select";input.name=name;input.required=!!required;
      const first=document.createElement("option");first.value="";first.textContent="Select an option";input.append(first);
      options.forEach(value=>{const o=document.createElement("option");o.value=value;o.textContent=value;input.append(o);});
      const picker=document.createElement("div");picker.className="modern-select";
      const trigger=document.createElement("button");trigger.type="button";trigger.className="modern-select-trigger";trigger.setAttribute("aria-haspopup","listbox");trigger.setAttribute("aria-expanded","false");
      const valueText=document.createElement("span");valueText.textContent=placeholder||"Select an option";
      const chevron=document.createElement("span");chevron.className="modern-select-chevron";chevron.setAttribute("aria-hidden","true");chevron.textContent="⌄";
      trigger.append(valueText,chevron);
      const menu=document.createElement("div");menu.className="modern-select-menu";menu.setAttribute("role","listbox");menu.hidden=true;
      options.forEach(value=>{
        const option=document.createElement("button");option.type="button";option.className="modern-select-option";option.setAttribute("role","option");option.setAttribute("aria-selected","false");option.textContent=value;
        option.addEventListener("click",()=>{
          input.value=value;input.dispatchEvent(new Event("change",{bubbles:true}));valueText.textContent=value;
          menu.querySelectorAll(".modern-select-option").forEach(item=>item.setAttribute("aria-selected",String(item===option)));
          menu.hidden=true;trigger.setAttribute("aria-expanded","false");trigger.focus();
        });
        menu.append(option);
      });
      trigger.addEventListener("click",()=>{
        const open=menu.hidden;menu.hidden=!open;trigger.setAttribute("aria-expanded",String(open));
      });
      trigger.addEventListener("keydown",event=>{
        if(event.key==="Escape"){menu.hidden=true;trigger.setAttribute("aria-expanded","false");}
        if(event.key==="ArrowDown"){event.preventDefault();menu.hidden=false;trigger.setAttribute("aria-expanded","true");menu.querySelector(".modern-select-option")?.focus();}
      });
      menu.addEventListener("keydown",event=>{
        const items=[...menu.querySelectorAll(".modern-select-option")],index=items.indexOf(document.activeElement);
        if(event.key==="Escape"){menu.hidden=true;trigger.setAttribute("aria-expanded","false");trigger.focus();}
        if(event.key==="ArrowDown"){event.preventDefault();items[Math.min(index+1,items.length-1)]?.focus();}
        if(event.key==="ArrowUp"){event.preventDefault();items[Math.max(index-1,0)]?.focus();}
      });
      picker.append(trigger,menu);wrap.append(input,picker);input.maxLength=250;return wrap;
    }
    input=document.createElement("input");input.type=type||"text";input.name=name;input.maxLength=type==="date"?10:250;input.required=!!required;
    if(placeholder)input.placeholder=placeholder;
    wrap.append(input);if(helpText){const help=document.createElement("small");help.className="verification-field-hint";help.textContent=helpText;wrap.append(help);}return wrap;
  }
  function enhanceExistingSelect(input){
    if(!input||input.dataset.modernized==="true")return;
    input.dataset.modernized="true";input.classList.add("verification-native-select");
    const picker=document.createElement("div");picker.className="modern-select";
    const trigger=document.createElement("button");trigger.type="button";trigger.className="modern-select-trigger";trigger.setAttribute("aria-haspopup","listbox");trigger.setAttribute("aria-expanded","false");
    const current=input.options[input.selectedIndex];const valueText=document.createElement("span");valueText.textContent=current&&current.value?current.textContent:"Select an option";
    const chevron=document.createElement("span");chevron.className="modern-select-chevron";chevron.setAttribute("aria-hidden","true");chevron.textContent="⌄";trigger.append(valueText,chevron);
    const menu=document.createElement("div");menu.className="modern-select-menu";menu.setAttribute("role","listbox");menu.hidden=true;
    [...input.options].filter(option=>option.value).forEach(optionData=>{
      const option=document.createElement("button");option.type="button";option.className="modern-select-option";option.setAttribute("role","option");option.setAttribute("aria-selected",String(optionData.value===input.value));option.textContent=optionData.textContent;
      option.addEventListener("click",()=>{input.value=optionData.value;input.dispatchEvent(new Event("change",{bubbles:true}));valueText.textContent=optionData.textContent;menu.querySelectorAll(".modern-select-option").forEach(item=>item.setAttribute("aria-selected",String(item===option)));menu.hidden=true;trigger.setAttribute("aria-expanded","false");trigger.focus();});
      menu.append(option);
    });
    trigger.addEventListener("click",()=>{const open=menu.hidden;menu.hidden=!open;trigger.setAttribute("aria-expanded",String(open));});
    trigger.addEventListener("keydown",event=>{if(event.key==="Escape"){menu.hidden=true;trigger.setAttribute("aria-expanded","false");}if(event.key==="ArrowDown"){event.preventDefault();menu.hidden=false;trigger.setAttribute("aria-expanded","true");menu.querySelector("button")?.focus();}});
    menu.addEventListener("keydown",event=>{const items=[...menu.querySelectorAll("button")],index=items.indexOf(document.activeElement);if(event.key==="Escape"){menu.hidden=true;trigger.setAttribute("aria-expanded","false");trigger.focus();}if(event.key==="ArrowDown"){event.preventDefault();items[Math.min(index+1,items.length-1)]?.focus();}if(event.key==="ArrowUp"){event.preventDefault();items[Math.max(index-1,0)]?.focus();}});
    input.insertAdjacentElement("afterend",picker);picker.append(trigger,menu);
  }
  function addDocument(label,kind,required,description){
    const wrap=document.createElement("label");wrap.className="verification-document";
    const title=document.createElement("strong"),hint=document.createElement("small"),input=document.createElement("input");
    title.textContent=label;hint.textContent=description||"PDF, JPG or PNG · Maximum 10 MB";
    input.type="file";input.accept="application/pdf,image/jpeg,image/png";input.dataset.documentKind=kind;input.required=!!required;
    wrap.append(title,hint,input);docFields.append(wrap);
  }
  function renderFields(type){
    businessFields.replaceChildren();docFields.replaceChildren();
    if(type==="cac_registered"){
      businessFields.append(
        field("CAC registration type","registration_type","select",true,"",["Business Name (BN)","Private Limited Company (Ltd)","Public Limited Company (Plc)","Limited Liability Partnership (LLP)","Incorporated Trustees","Other CAC registration type"]),
        field("Registered business name","registered_name","text",true),
        field("CAC registration number","registration_number","text",true),
        field("Registration date","registration_date","date",true),
        field("Principal business activity","business_activity","text",true,"e.g. Retail sale of skincare products",null,"Example: Retail sale of skincare products or catering services."),
        field("Registered office address","registered_address","text",true)
      );
      addDocument("CAC certificate","cac_certificate",true,"Required · The certificate issued by CAC.");
      addDocument("Owner / representative government ID","government_id",true,"Required · A valid government-issued identity document.");
      addDocument("CAC status report / certified extract","cac_status_report",false,"Optional supporting document.");
      $("verificationDocumentHelp").textContent="Upload the CAC certificate and representative ID. A current CAC status report is recommended. PDF, JPG or PNG, maximum 10 MB each.";
    }else{
      businessFields.append(
        field("Trading / business name","trading_name","text",true),
        field("Business type","business_type","select",true,"",["Sole proprietor","Partnership","Small business","Freelancer / Independent operator","Online business","Other"]),
        field("Nature of business / description","business_description","text",true,"Briefly describe what the business does",null,"Example: We sell skincare products online and in-store."),
        field("Date business commenced","commenced_on","date",true),
        field("Operating business address","operating_address","text",true),
        field("City","operating_city","text",true),
        field("State","operating_state","text",true),
        field("LGA","operating_lga","text",true),
        field("Website or social media page (optional)","business_web_presence","url",false)
      );
      addDocument("Owner / representative government ID","government_id",true,"Required · A valid government-issued identity document.");
      addDocument("Business evidence — document 1","business_evidence_1",true,"For example: invoice, receipt, permit, tenancy or utility evidence.");
      addDocument("Business evidence — document 2","business_evidence_2",true,"A second, different type of evidence supporting active operations.");
      $("verificationDocumentHelp").textContent="Non-CAC applications require a valid representative ID and at least two different types of business evidence. PDF, JPG or PNG, maximum 10 MB each.";
    }
  }
  function choose(type){
    selectedType=type;typeInput.value=type;renderFields(type);form.hidden=false;
    $("verificationProfileNote").textContent="Business profile: "+(business.name||"Business")+(business.email?" · "+business.email:"")+(business.phone?" · "+business.phone:"")+". Update your existing Business Information section if these details are incorrect.";
    choices.forEach(button=>button.setAttribute("aria-pressed",String(button.dataset.verificationType===type)));
    form.scrollIntoView({behavior:"smooth",block:"start"});
  }
  function statusText(status){
    return ({pending:"Your application has been submitted and is awaiting review.",under_review:"Your application is currently being reviewed.",verified:"Your business verification is complete.",rejected:"Your application was not approved. Review the feedback and submit updated information.",requires_information:"YEMZY needs additional information before completing this review.",requires_api_verification:"This application needs a future official registration check."})[status]||"Your application status is being checked.";
  }
  async function init(){
    try{
      const auth=window.YemzyAuth;if(!auth||!auth.requireAuth||!auth.getSupabaseClient)throw new Error("Please sign in again.");
      await auth.requireAuth();supabase=auth.getSupabaseClient();
      const {data:userData,error:userError}=await supabase.auth.getUser();if(userError||!userData.user)throw new Error("Your session has expired.");
      const {data:businesses,error}=await supabase.rpc("get_my_businesses");if(error||!Array.isArray(businesses))throw new Error("We couldn't load your business workspace.");
      const key="yemzy_pay_selected_business_id";
      const stored=localStorage.getItem(key+":"+userData.user.id)||localStorage.getItem(key);
      const selected=businesses.find(item=>item.business_id===stored)||businesses[0];
      if(!selected)throw new Error("No business is linked to this account.");
      if(selected.member_role!=="owner"){app.hidden=true;message($("businessVerificationMessage"),"Owner access required","Only the business owner can submit verification for this workspace.","error");return;}
      businessId=selected.business_id;
      const {data:profile,error:profileError}=await supabase.from("businesses").select("id,name,email,phone,address,city,state,industry,company_size,verification_status").eq("id",businessId).maybeSingle();
      if(profileError||!profile)throw new Error("We couldn't load your business profile.");
      business=profile;
      const {data:applications,error:applicationError}=await supabase.from("business_verification_applications").select("id,application_type,status,review_notes,submitted_at").eq("business_id",businessId).order("submitted_at",{ascending:false}).limit(1);
      if(applicationError)throw applicationError;
      const latest=applications&&applications[0];
      form.querySelectorAll("select:not(.verification-native-select)").forEach(enhanceExistingSelect);
      if(latest){
        const note=$("verificationSubmittedNote");note.hidden=false;
        note.textContent="Latest application: "+latest.application_type.replace("_"," ")+" · "+latest.status.replaceAll("_"," ")+" · "+statusText(latest.status)+(latest.review_notes?" Reviewer feedback: "+latest.review_notes:"");
        if(["pending","under_review","verified"].includes(latest.status)){
          choices.forEach(button=>button.disabled=true);form.hidden=true;
        }
      }
      choices.forEach(button=>button.addEventListener("click",()=>{const type=button.dataset.verificationType;window.location.href=type==="cac_registered"?"cac-business-verification.html":"non-cac-business-verification.html";}));
      $("cancelBusinessVerification").addEventListener("click",()=>{if(forcedType){window.location.href="business-verification.html";return;}form.hidden=true;selectedType=null;choices.forEach(button=>{button.disabled=false;button.setAttribute("aria-pressed","false");});});
      if(profile.verification_status==="verified"){choices.forEach(button=>button.disabled=true);form.hidden=true;}
      if(profile.verification_status==="pending"&&!latest){choices.forEach(button=>button.disabled=true);form.hidden=true;const note=$("verificationSubmittedNote");note.hidden=false;note.textContent="This business already has a verification submission awaiting review. The previous submission was made before the detailed application form became available. Please contact YEMZY support if you need help.";}
      if(forcedType && profile.verification_status!=="verified" && !(latest && ["pending","under_review","verified"].includes(latest.status))){choose(forcedType);}
    }catch(error){console.error("Business verification initialisation failed:",error);message($("businessVerificationMessage"),"Verification unavailable",error.message||"Please refresh and try again.","error");}
  }
  form.addEventListener("submit",async event=>{
    event.preventDefault();if(busy||!supabase||!businessId||!selectedType)return;
    const values=Object.fromEntries(new FormData(form).entries());
    const fileInputs=[...docFields.querySelectorAll('input[type="file"]')];
    const requiredMissing=fileInputs.some(input=>input.required&&(!input.files||!input.files[0]));
    if(requiredMissing){message(formMessage,"Documents required","Upload every document marked as required before submitting.","error");return;}
    const files=fileInputs.filter(input=>input.files&&input.files[0]);
    if(files.some(input=>input.files[0].size>10*1024*1024)){message(formMessage,"File too large","Each document must be 10 MB or smaller.","error");return;}
    if(files.length<(selectedType==="cac_registered"?2:3)){message(formMessage,"Supporting documents missing","Please upload the required identity and business documents.","error");return;}
    busy=true;sendButton.disabled=true;sendButton.textContent="Uploading documents…";
    const uploaded=[];
    try{
      for(const input of files){
        const file=input.files[0];
        if(!["application/pdf","image/jpeg","image/png"].includes(file.type))throw new Error("Only PDF, JPG and PNG documents are accepted.");
        const ext=file.name.split(".").pop().toLowerCase().replace(/[^a-z0-9]/g,"")||"file";
        const path=businessId+"/"+crypto.randomUUID()+"."+ext;
        const {error:uploadError}=await supabase.storage.from(BUCKET).upload(path,file,{upsert:false,contentType:file.type});
        if(uploadError)throw uploadError;
        uploaded.push({kind:input.dataset.documentKind,name:file.name,path,mime_type:file.type,size_bytes:file.size});
      }
      sendButton.textContent="Submitting application…";
      const data={
        ...values,
        declaration_accepted:values.declaration_accepted==="on",
        profile_business_name:business.name,
        profile_business_email:business.email,
        profile_business_phone:business.phone
      };
      const {data:result,error}=await supabase.rpc("submit_business_verification_application",{
        p_business_id:businessId,p_application_type:selectedType,p_application_data:data,p_documents:uploaded
      });
      if(error)throw error;
      message(formMessage,"Application submitted","Your documents have been uploaded securely. Your application is now awaiting YEMZY review.","success");
      const note=$("verificationSubmittedNote");note.hidden=false;note.textContent="Application submitted · Pending review. "+statusText("pending");
      choices.forEach(button=>button.disabled=true);form.hidden=true;
      const state=$("businessVerificationState");if(state)state.textContent="Under review";
      message($("businessVerificationMessage"),"Verification submitted","Your application is awaiting review. You do not need to submit it again.","success");
    }catch(error){
      console.error("Business verification submission failed:",error);
      message(formMessage,"Submission unsuccessful",error.message||"We couldn't submit your application. Please try again.","error");
      // Keep uploaded documents private; orphaned files can be removed by a later retry cleanup.
    }finally{busy=false;sendButton.disabled=false;sendButton.textContent="Submit for review";}
  });
  init();
})();