(function () {
  "use strict";
  const KEY = "yemzy_pay_selected_business_id";
  const section = document.getElementById("team-section");
  if (!section) return;
  const el = id => document.getElementById(id);
  const state = {
    supabase:null,businessId:null,userId:null,isOwner:false,canManage:false,
    canManagePermissions:false,canUseBranches:false,canUseDepartments:false,
    branches:[],departments:[],permissions:[],roles:[],seatLimit:null,usedSeats:0,activeMember:null
  };

  function message(text,type){
    const box=el("teamMessage");
    box.textContent=text;
    box.className="team-message"+(type?" "+type:"");
  }
  function setText(id,value){const node=el(id);if(node)node.textContent=value;}
  function addOption(select,value,label){
    const item=document.createElement("option");item.value=value;item.textContent=label;select.appendChild(item);
  }
  function currentBusiness(userId,businesses){
    const stored=localStorage.getItem(KEY+":"+userId)||localStorage.getItem(KEY);
    return businesses.find(item=>item.business_id===stored)||businesses[0]||null;
  }
  function permissionLabel(item){
    const labels={
      "employees.create":"Register employees","employees.view":"View employee directory","employees.bank_details.manage":"Manage employee bank details",
      "employees.edit":"Edit employee records","employees.archive":"Archive employees",
      "employees.restore":"Restore archived employees","employees.move":"Move employees between departments or branches",
      "employees.manage":"Manage employee records","salary.view":"View salary and compensation",
      "salary.manage":"Manage salary and compensation","payroll.view":"View payroll",
      "payroll.prepare":"Prepare payroll","payroll.submit":"Submit payroll for review",
      "payroll.approve":"Approve payroll","payroll.release":"Release payroll",
      "payroll.record_payment":"Record payroll payments","payments.view":"View payment activity","payments.initiate":"Authorise and initiate salary payments","payments.manage_access":"Manage team payment access","payments.manage_settings":"Manage payment settings","payments.review_risk":"Review payment security alerts","reports.view":"View business reports",
      "business.view":"View business overview","business.manage":"Manage business information",
      "team.view":"View team members","team.manage":"Manage team invitations",
      "roles.manage":"Manage team permissions","settings.manage":"Manage business settings",
      "departments.view":"View departments","departments.manage":"Manage departments",
      "branches.view":"View branches","branches.manage":"Manage branches",
      "documents.view":"View business documents","documents.manage":"Manage business documents"
    };
    const raw=String(item.description||"").trim();
    if(labels[item.permission_key])return labels[item.permission_key];
    if(raw&&raw!==item.permission_key&&!/^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$/.test(raw))return raw;
    return item.permission_key.split(".").map(part=>part.replace(/_/g," ").replace(/\b\w/g,c=>c.toUpperCase())).join(" · ");
  }

  function normalizeResponsibilityText(value){
    return " "+String(value||"").toLowerCase().replace(/[^a-z0-9]+/g," ").trim().split(" ").filter(Boolean).join(" ")+" ";
  }
  const responsibilityMatchers=[
    ["employees.create",["register employees","register employee","add employees","add employee","add staff","register staff","new employees","new staff","create employee profiles","onboard employees","hire employees"]],
    ["employees.bank_details.manage",["add employee bank details","manage employee bank details","enter bank details","add missing bank details","update bank details I entered","complete employee bank details"]],
    ["employees.view",["view employee records","view employees","employee directory","staff records","see employee records"]],
    ["employees.edit",["edit employee records","edit employees","update employee records","update employee profiles","modify employee records"]],
    ["employees.archive",["archive employees","archive employee","put employees into archive"]],
    ["employees.restore",["restore employees","restore employee","bring back archived employees"]],
    ["employees.move",["move employees","transfer employees","transfer staff","move staff","change employee department"]],
    ["employees.manage",["manage employees","full employee management"]],
    ["employees.bulk_import.approve",["approve bulk employee imports","approve employee spreadsheet uploads","approve bulk staff registration"]],
    ["employees.leave.manage",["manage employee leave","approve leave requests","review staff leave"]],
    ["employees.lifecycle.manage",["manage employee promotions","record employee transfers","manage employee lifecycle"]],
    ["payroll.prepare",["prepare payroll","create payroll","make payroll","build payroll","prepare the payroll"]],
    ["payroll.view",["view payroll","see payroll","access payroll history"]],
    ["payroll.submit",["submit payroll","send payroll for approval"]],
    ["payroll.approve",["approve payroll","reject payroll"]],
    ["payroll.release",["release payroll","authorise payroll release"]],
    ["payroll.record_payment",["record payroll payments","record salary payments","mark payroll paid"]],
    ["payroll.edit_amounts",["edit payroll amounts","change payroll amounts","adjust salary amounts"]],
    ["payroll.guardian.manage",["run payroll anomaly checks","review payroll anomalies","manage payroll guardian checks"]],
    ["payroll.intelligence.view",["view payroll intelligence","view payroll insights","use payroll intelligence insights"]],
    ["salary.view",["view salaries","view salary","see employee salaries","view compensation","view bank details"]],
    ["salary.manage",["change salaries","manage salaries","edit salary settings"]],
    ["salary.components.manage",["manage salary components","manage allowances and deductions","edit recurring allowances"]],
    ["reports.view",["view reports","see business reports","access reports"]],
    ["team.view",["view team members","see the team"]],
    ["team.manage",["invite team members","manage team invitations","invite staff"]],
    ["roles.manage",["manage permissions","assign permissions","manage access permissions"]],
    ["business.view",["view business information","see business information"]],
    ["business.manage",["edit business information","manage business details"]],
    ["departments.view",["view departments","see departments"]],
    ["departments.manage",["create departments","manage departments"]],
    ["branches.view",["view branches","see branches"]],
    ["branches.manage",["create branches","manage branches"]],
    ["documents.view",["view business documents","view employee documents"]],
    ["documents.manage",["upload documents","manage business documents"]],
    ["settings.manage",["manage business settings"]],
    ["api_keys.manage",["manage api keys","create api credentials","revoke api credentials"]],
    ["webhooks.manage",["manage webhooks","create webhook endpoints","revoke webhook endpoints"]],
    ["institutional.manage",["manage institutional staff periods","manage workload assignments","manage institutional workforce"]],
    ["institutional.view",["view institutional workforce","view staff workload summaries"]],
    ["workforce.shifts.manage",["create employee shifts","assign employee shifts","manage shift schedules"]],
    ["workforce.shifts.view",["view shift schedules","view employee shifts","see shift assignments"]]
  ];
  function analyseResponsibility(value){
    const text=normalizeResponsibilityText(value);
    const keys=[];
    responsibilityMatchers.forEach(([key,phrases])=>{
      const found=phrases.some(phrase=>{
        const phraseText=normalizeResponsibilityText(phrase);
        const at=text.indexOf(phraseText);
        if(at<0)return false;
        const before=text.slice(Math.max(0,at-38),at);
        return !/(?:no|not|never|without|cannot|can t|do not|don t)[^.!?]{0,32}$/.test(before);
      });
      if(found&&state.permissions.some(item=>item.permission_key===key))keys.push(key);
    });
    const mentionedDepartments=state.departments.filter(item=>{
      const name=normalizeResponsibilityText(item.name).trim();
      return name.length>=3&&text.includes(" "+name+" ");
    });
    const mentionedBranches=state.branches.filter(item=>{
      const name=normalizeResponsibilityText(item.name).trim();
      return name.length>=3&&text.includes(" "+name+" ");
    });
    const scope=el("teamAccessScope").value;
    const selectedDepartment=el("teamAccessDepartment").value;
    const selectedBranch=el("teamAccessBranch").value;
    let mismatch="";
    const selectedDepartmentItem=state.departments.find(item=>item.id===selectedDepartment);
    const selectedDepartmentName=selectedDepartmentItem?normalizeResponsibilityText(selectedDepartmentItem.name).trim():"";
    if(mentionedDepartments.length&&(scope!=="department"||mentionedDepartments.some(item=>normalizeResponsibilityText(item.name).trim()!==selectedDepartmentName))){
      mismatch="Your written responsibility names "+mentionedDepartments.map(item=>item.name).join(", ")+", but the selected department coverage does not match. Choose the same department or correct the wording.";
    }
    if(!mismatch&&mentionedBranches.length){
      let expectedBranchName="";
      if(scope==="branch"){
        const branch=state.branches.find(item=>item.id===selectedBranch);
        expectedBranchName=branch?normalizeResponsibilityText(branch.name).trim():"";
      }
      if(scope==="department"&&selectedDepartmentItem&&selectedDepartmentItem.branch_id){
        const branch=state.branches.find(item=>item.id===selectedDepartmentItem.branch_id);
        expectedBranchName=branch?normalizeResponsibilityText(branch.name).trim():"";
      }
      if(!expectedBranchName||mentionedBranches.some(item=>normalizeResponsibilityText(item.name).trim()!==expectedBranchName)){
        mismatch="Your written responsibility names "+mentionedBranches.map(item=>item.name).join(", ")+", but the selected branch coverage does not match. Correct the branch or the wording.";
      }
    }
    return {keys,mentionedDepartments,mentionedBranches,mismatch};
  }
  function showPermissionSuggestion(permissionKey){
    const input=Array.from(document.querySelectorAll('input[name="teamAccessPermission"]')).find(item=>item.value===permissionKey);
    if(!input)return;
    const row=input.closest(".team-permission-choice");
    if(row){
      row.classList.add("team-permission-suggested");
      row.scrollIntoView({behavior:"smooth",block:"center"});
      input.focus({preventScroll:true});
      window.setTimeout(()=>row.classList.remove("team-permission-suggested"),3500);
    }
  }
  function renderResponsibilityPresets(){
    const select=el("teamResponsibilityPreset");
    if(!select)return;
    select.replaceChildren();
    addOption(select,"","Choose a YEMZY PAY responsibility");
    state.permissions.forEach(item=>addOption(select,item.permission_key,permissionLabel(item)));
  }
  function renderResponsibilityAnalysis(){
    const host=el("teamResponsibilityAnalysis");
    if(!host||!state.isOwner)return;
    host.replaceChildren();
    const note=el("teamAccessCustomNote").value.trim();
    if(!note){
      const hint=document.createElement("p");
      hint.textContent="You can write naturally. YEMZY PAY will suggest matching permissions and check named department or branch limits.";
      host.appendChild(hint);return;
    }
    const result=analyseResponsibility(note);
    if(result.mismatch){
      const error=document.createElement("p");error.className="team-responsibility-error";error.textContent=result.mismatch;host.appendChild(error);
    }
    if(result.keys.length){
      const heading=document.createElement("strong");heading.textContent="Possible matching permissions — review and select them above:";
      host.appendChild(heading);
      result.keys.forEach(key=>{
        const item=state.permissions.find(permission=>permission.permission_key===key);
        const checked=!!document.querySelector('input[name="teamAccessPermission"][value="'+key+'"]:checked');
        const row=document.createElement("div");row.className="team-responsibility-match";
        const label=document.createElement("span");label.textContent=permissionLabel(item||{permission_key:key});
        const action=document.createElement("button");action.type="button";action.className="team-permission-tool";
        action.textContent=checked?"Selected":"Find permission";
        action.disabled=checked;action.addEventListener("click",()=>showPermissionSuggestion(key));
        row.append(label,action);host.appendChild(row);
      });
    }else{
      const hint=document.createElement("p");hint.textContent="No direct permission match was identified. This wording will remain guidance only; select any required permissions manually above.";
      host.appendChild(hint);
    }
  }
  function addReadyMadeResponsibility(){
    const key=el("teamResponsibilityPreset").value;
    const item=state.permissions.find(permission=>permission.permission_key===key);
    if(!item)return;
    const checkbox=Array.from(document.querySelectorAll('input[name="teamAccessPermission"]')).find(input=>input.value===key);
    if(checkbox&&!checkbox.checked){checkbox.checked=true;checkbox.dispatchEvent(new Event("change",{bubbles:true}));}
    const textarea=el("teamAccessCustomNote");
    const sentence=String(item.description||permissionLabel(item)).trim();
    if(sentence&&!textarea.value.toLowerCase().includes(sentence.toLowerCase())){
      textarea.value=(textarea.value.trim()?textarea.value.trim().replace(/[.;,\\s]+$/,"")+". ":"")+sentence;
    }
    renderResponsibilityAnalysis();
    if(checkbox)showPermissionSuggestion(key);
  }

  function renderPermissionChoices(selected){
    const host=el("teamAccessPermissionChoices");
    host.replaceChildren();
    const chosen=new Set(selected||[]);
    if(!state.permissions.length){
      host.textContent="No permission options are available for this account.";
      return;
    }
    const groups=new Map();
    state.permissions.forEach(item=>{
      const key=String(item.category||item.permission_key.split(".")[0]||"other").toLowerCase();
      if(!groups.has(key))groups.set(key,[]);
      groups.get(key).push(item);
    });
    const labels={
      business:"Business overview & administration",employees:"Employee management",
      workforce:"Employee management",salary:"Salary & compensation",payroll:"Payroll operations",
      reports:"Reports & analytics",settings:"Business settings",team:"Team administration",
      roles:"Access administration",organisation:"Organisation",departments:"Departments",
      branches:"Branches",documents:"Documents"
    };
    groups.forEach((items,key)=>{
      const group=document.createElement("section");group.className="team-permission-group";
      const heading=document.createElement("h4");heading.textContent=labels[key]||key.replace(/[_-]/g," ");
      group.appendChild(heading);
      items.forEach(item=>{
        const label=document.createElement("label");label.className="team-permission-choice";
        const input=document.createElement("input");input.type="checkbox";input.name="teamAccessPermission";
        input.value=item.permission_key;input.checked=chosen.has(item.permission_key);
        const copy=document.createElement("span");copy.textContent=permissionLabel(item);
        label.append(input,copy);group.appendChild(label);
      });
      host.appendChild(group);
    });
    const toolbar=document.createElement("div");toolbar.className="team-permission-toolbar";
    const selectAll=document.createElement("button");selectAll.type="button";selectAll.className="team-permission-tool";
    selectAll.textContent="Select all available";
    const clearAll=document.createElement("button");clearAll.type="button";clearAll.className="team-permission-tool";
    clearAll.textContent="Clear all";
    const counter=document.createElement("span");counter.className="team-permission-count";
    const updateCount=()=>{counter.textContent=host.querySelectorAll('input[name="teamAccessPermission"]:checked').length+" of "+state.permissions.length+" selected";};
    selectAll.addEventListener("click",()=>{host.querySelectorAll('input[name="teamAccessPermission"]').forEach(input=>{input.checked=true;});updateCount();});
    clearAll.addEventListener("click",()=>{host.querySelectorAll('input[name="teamAccessPermission"]').forEach(input=>{input.checked=false;});updateCount();});
    host.onchange=event=>{if(event.target&&event.target.name==="teamAccessPermission"){updateCount();renderResponsibilityAnalysis();}};
    toolbar.append(selectAll,clearAll,counter);host.prepend(toolbar);updateCount();
    const note=document.createElement("p");note.className="team-permission-note";
    note.textContent="There is no artificial selection limit. Select only the access this person needs. Owner-written responsibilities below are guidance, not extra system permissions.";
    host.appendChild(note);
  }
  function renderMembers(rows){
    const list=el("teamMembersList"),ownerCard=el("teamOwnerCard");
    list.replaceChildren();
    const owner=rows.find(row=>row.legacy_role==="owner");
    ownerCard.replaceChildren();
    const mark=document.createElement("span");mark.className="team-owner-mark";mark.textContent="OWNER";
    const ownerName=document.createElement("strong");ownerName.textContent=owner?(owner.full_name||owner.display_name||"Business owner"):"Business owner";
    const ownerDetail=document.createElement("small");ownerDetail.textContent="Full administrative authority";
    ownerCard.append(mark,ownerName,ownerDetail);
    const members=rows.filter(row=>row.legacy_role!=="owner");
    if(!members.length){
      const empty=document.createElement("p");empty.className="team-list-empty";
      empty.textContent="No approved team members yet. Create an invitation to begin building your team.";
      list.appendChild(empty);return;
    }
    members.forEach(member=>{
      const card=document.createElement("article");card.className="team-member-card";
      const display=document.createElement("strong");display.className="team-member-display-name";
      display.textContent=member.display_name||"Team member";
      if(member.full_name){
        const full=document.createElement("span");full.className="team-member-full-name";
        full.textContent=member.full_name;
        card.appendChild(full);
      }
      const joined=document.createElement("small");joined.className="team-member-meta";
      joined.textContent=member.joined_at?"Joined "+new Date(member.joined_at).toLocaleDateString():"Approved team member";
      card.append(display,joined);
      if(state.canManagePermissions){
        const openHint=document.createElement("span");openHint.className="team-member-open-label";
        openHint.textContent="Manage individual access  →";
        card.appendChild(openHint);
        card.tabIndex=0;card.setAttribute("role","button");
        card.setAttribute("aria-label","Open "+(member.display_name||"team member")+" access settings");
        card.addEventListener("click",()=>openAccessEditor(member));
        card.addEventListener("keydown",event=>{
          if(event.target===card&&(event.key==="Enter"||event.key===" ")){
            event.preventDefault();openAccessEditor(member);
          }
        });
      }
      list.appendChild(card);
    });
  }
  function openAccessEditor(member){
    state.activeMember=member;
    setText("teamAccessDisplayName",member.display_name||"Team member");
    setText("teamAccessFullName",member.full_name||"Name not available");
    setText("teamAccessEmail",member.email||"");
    setText("teamAccessPhone",member.phone_number||"Not provided");
    setText("teamAccessJoined",member.joined_at?"Joined "+new Date(member.joined_at).toLocaleDateString():"");
    el("teamAccessCustomNote").value=member.custom_access_note||"";
    el("teamAccessCustomNoteField").hidden=!state.isOwner;
    const scope=el("teamAccessScope");
    scope.value=member.scope||"business";
    el("teamAccessBranch").replaceChildren();
    addOption(el("teamAccessBranch"),"","Choose a branch");
    state.branches.forEach(item=>addOption(el("teamAccessBranch"),item.id,item.name));
    el("teamAccessDepartment").replaceChildren();
    addOption(el("teamAccessDepartment"),"","Choose a department");
    state.departments.forEach(item=>addOption(el("teamAccessDepartment"),item.id,item.name));
    if(member.branch_id)el("teamAccessBranch").value=member.branch_id;
    if(member.department_id)el("teamAccessDepartment").value=member.department_id;
    updateScopeFields();
    renderPermissionChoices(member.permission_keys||[]);
    renderResponsibilityPresets();
    renderResponsibilityAnalysis();
    el("teamMembersPanel").hidden=true;
    el("teamInvitationsPanel").hidden=true;
    el("teamInvitePanel").hidden=true;
    el("teamAccessPanel").hidden=false;
    window.scrollTo({top:0,behavior:"smooth"});
  }
  function updateScopeFields(){
    const scope=el("teamAccessScope").value;
    el("teamAccessBranchField").hidden=scope==="business";
    el("teamAccessDepartmentField").hidden=scope!=="department";
    if(scope==="business"){el("teamAccessBranch").value="";el("teamAccessDepartment").value="";}
    if(scope==="branch")el("teamAccessDepartment").value="";
  }
  function closeAccessEditor(){
    state.activeMember=null;
    el("teamAccessPanel").hidden=true;
    el("teamMembersPanel").hidden=false;
    el("teamInvitationsPanel").hidden=!state.canManage;
    el("teamInvitePanel").hidden=!state.canManage;
    window.scrollTo({top:0,behavior:"smooth"});
  }

  function accessFormValues(){
    const scope=el("teamAccessScope").value;
    const branchId=scope==="branch"?(el("teamAccessBranch").value||null):null;
    const departmentId=scope==="department"?(el("teamAccessDepartment").value||null):null;
    const keys=Array.from(document.querySelectorAll('input[name="teamAccessPermission"]:checked')).map(input=>input.value);
    return {scope,branchId,departmentId,keys,note:el("teamAccessCustomNote").value.trim()};
  }
  function validateAccessValues(values){
    if(values.scope==="branch"&&!values.branchId)return "Choose the branch this member can access.";
    if(values.scope==="department"&&!values.departmentId)return "Choose the department this member can access.";
    const analysis=analyseResponsibility(values.note);
    if(analysis.mismatch)return analysis.mismatch;
    const missing=analysis.keys.filter(key=>!values.keys.includes(key));
    if(missing.length){
      const labels=missing.map(key=>permissionLabel(state.permissions.find(item=>item.permission_key===key)||{permission_key:key}));
      return "Your written responsibility requests "+labels.join(", ")+". Select the matching permission checkbox above or revise the wording before saving.";
    }
    return "";
  }
  function showAccessConfirmation(values){
    const errorBox=el("teamAccessConfirmError");errorBox.hidden=true;errorBox.textContent="";
    const host=el("teamAccessConfirmSummary");host.replaceChildren();
    const addLine=(label,value)=>{
      const row=document.createElement("div");row.className="team-confirm-summary-row";
      const strong=document.createElement("strong");strong.textContent=label;
      const span=document.createElement("span");span.textContent=value||"None selected";
      row.append(strong,span);host.appendChild(row);
    };
    const coverage=values.scope==="department"
      ? "Department: "+(state.departments.find(item=>item.id===values.departmentId)?.name||"Selected department")
      : values.scope==="branch"
        ? "Branch: "+(state.branches.find(item=>item.id===values.branchId)?.name||"Selected branch")
        : "Entire business";
    addLine("Team member",state.activeMember.display_name||state.activeMember.full_name||"Team member");
    addLine("Access coverage",coverage);
    const labels=values.keys.map(key=>permissionLabel(state.permissions.find(item=>item.permission_key===key)||{permission_key:key}));
    addLine("Selected permissions",labels.join(", ")||"No permissions selected");
    if(values.note)addLine("Owner-written responsibility",values.note);
    const dialog=el("teamAccessConfirmDialog");
    if(typeof dialog.showModal==="function")dialog.showModal();else dialog.setAttribute("open","");
  }
  async function saveMemberAccess(event){
    event.preventDefault();
    if(!state.activeMember||!state.canManagePermissions)return;
    const values=accessFormValues();
    const validation=validateAccessValues(values);
    if(validation){message(validation,"error");renderResponsibilityAnalysis();return;}
    if(state.isOwner){
      showAccessConfirmation(values);
      return;
    }
    await persistMemberAccess(values,false);
  }
  async function persistMemberAccess(values,ownerConfirmed){
    const button=ownerConfirmed?el("teamAccessConfirmSave"):el("teamAccessSave");
    button.disabled=true;button.textContent=ownerConfirmed?"Confirming and saving…":"Saving permissions…";
    try{
      if(ownerConfirmed){
        const {error}=await state.supabase.rpc("set_business_member_access_confirmed_v1",{
          p_business_id:state.businessId,p_user_id:state.activeMember.user_id,
          p_permission_keys:values.keys,p_scope:values.scope,p_branch_id:values.branchId,
          p_department_id:values.departmentId,p_note:values.note,p_owner_confirmed:true
        });
        if(error)throw error;
      }else{
        const {error}=await state.supabase.rpc("set_business_member_access_v2",{
          p_business_id:state.businessId,p_user_id:state.activeMember.user_id,
          p_permission_keys:values.keys,p_scope:values.scope,p_branch_id:values.branchId,
          p_department_id:values.departmentId
        });
        if(error)throw error;
      }
      const dialog=el("teamAccessConfirmDialog");
      if(dialog.open&&typeof dialog.close==="function")dialog.close();else dialog.removeAttribute("open");
      await refresh();closeAccessEditor();
      message(ownerConfirmed?"Access confirmed and saved. The owner's approval was recorded.":"Permissions saved securely.","success");
    }catch(error){
      const errorText=error.message||"We couldn't save these permissions.";
      message(errorText,"error");
      if(ownerConfirmed){
        const errorBox=el("teamAccessConfirmError");
        errorBox.textContent=errorText;
        errorBox.hidden=false;
      }
    }finally{
      button.disabled=false;button.textContent=ownerConfirmed?"Yes, confirm access":"Save permissions";
    }
  }
  function renderInvitations(rows){
    const host=el("teamInvitationsList");host.replaceChildren();
    if(!rows.length){
      const empty=document.createElement("p");empty.className="team-list-empty";
      empty.textContent="There are no outstanding or historical invitations to display.";
      host.appendChild(empty);return;
    }
    rows.forEach(invite=>{
      const card=document.createElement("article");card.className="team-invitation-card";
      const title=document.createElement("strong");title.textContent=invite.display_name||"Team invitation";
      const full=document.createElement("p");full.textContent=invite.full_name||"";
      const email=document.createElement("small");email.textContent=invite.email||"";
      const phone=document.createElement("small");phone.textContent=invite.phone_number||"";
      const status=document.createElement("small");status.className="team-invitation-status";status.textContent="Status: "+(invite.status||"unknown");
      card.append(title,full,email,phone,status);
      if(invite.expires_at){const expiry=document.createElement("small");expiry.textContent="Expires "+new Date(invite.expires_at).toLocaleString();card.appendChild(expiry);}
      if(invite.status==="pending"&&state.canManage){
        const revoke=document.createElement("button");revoke.type="button";revoke.className="team-danger";
        revoke.textContent="Revoke invitation";revoke.addEventListener("click",()=>revokeInvitation(invite.id));
        card.appendChild(revoke);
      }
      host.appendChild(card);
    });
  }
  function updateInviteScopeFields(){
    const role=state.roles.find(item=>item.id===el("teamInviteRole").value);
    const scope=role?role.scope:"business";
    el("teamInviteBranchField").hidden=scope!=="branch";
    el("teamInviteDepartmentField").hidden=scope!=="department";
  }
  function populateInviteRoleChoices(){
    const roleSelect=el("teamInviteRole");roleSelect.replaceChildren();addOption(roleSelect,"","Choose a role");
    state.roles.forEach(role=>addOption(roleSelect,role.id,role.name+" · "+String(role.scope||"business").replace(/\b\w/g,c=>c.toUpperCase())));
    const branch=el("teamInviteBranch");branch.replaceChildren();addOption(branch,"","Choose a branch");
    state.branches.forEach(item=>addOption(branch,item.id,item.name));
    const department=el("teamInviteDepartment");department.replaceChildren();addOption(department,"","Choose a department");
    state.departments.forEach(item=>addOption(department,item.id,item.name));
    roleSelect.disabled=state.roles.length===0;updateInviteScopeFields();
  }
  function renderSeatSummary(data){
    const card=el("teamSeatCard");if(!card)return;
    const limit=data.seat_limit==null?null:Number(data.seat_limit);
    const used=Number(data.used_seats||0);
    state.seatLimit=Number.isFinite(limit)?limit:null;state.usedSeats=used;card.hidden=false;
    setText("teamSeatCount",state.seatLimit===null?used+" seats used":used+" / "+state.seatLimit+" seats");
    setText("teamSeatAvailability",data.available_seats==null?"No fixed limit":Number(data.available_seats)+" available");
    setText("teamSeatNote",Number(data.pending_invitation_count||0)+" pending invitations reserve seats. Employees do not use team seats.");
    const progress=el("teamSeatProgress");
    if(progress){const percent=state.seatLimit?Math.min(100,Math.round(used/state.seatLimit*100)):0;progress.style.width=percent+"%";progress.setAttribute("aria-valuenow",String(percent));}
    const invite=el("teamOpenInvite");if(invite)invite.disabled=state.seatLimit!==null&&used>=state.seatLimit;const freeUpgrade=el("teamFreeUpgrade");if(freeUpgrade)freeUpgrade.hidden=!(state.isOwner&&state.seatLimit===1&&used>=1);
  }
  async function refresh(){
    message("Refreshing team information…");
    const results=await Promise.all([
      state.supabase.rpc("get_business_team_workspace_v3",{p_business_id:state.businessId}),
      state.supabase.rpc("get_business_invitations_workspace_v2",{p_business_id:state.businessId}),
      state.supabase.rpc("get_business_team_seat_usage",{p_business_id:state.businessId})
    ]);
    results.forEach(result=>{if(result.error)throw result.error;});
    renderMembers(results[0].data||[]);
    renderInvitations(results[1].data||[]);
    renderSeatSummary(results[2].data||{});
    message("Team information is up to date.","success");
  }
  async function revokeInvitation(id){
    if(!window.confirm("Withdraw this pending team invitation?"))return;
    try{
      const {error}=await state.supabase.rpc("revoke_business_invitation",{
        p_business_id:state.businessId,p_invitation_id:id,p_reason:"Revoked by business owner or authorised team manager"
      });
      if(error)throw error;await refresh();
    }catch(error){message(error.message||"We couldn't revoke that invitation.","error");}
  }
  async function createInvitation(event){
    event.preventDefault();if(!state.canManage)return;
    if(state.seatLimit!==null&&state.usedSeats>=state.seatLimit)return message("All team seats are in use. Review your plan before inviting someone else.","error");
    const fullName=el("teamInviteFullName").value.trim();
    const displayName=el("teamInviteDisplayName").value.trim().replace(/\s+/g," ");
    const email=el("teamInviteEmail").value.trim().toLowerCase();
    const phone=el("teamInvitePhone").value.trim();
    const roleId=el("teamInviteRole").value||null;
    const role=state.roles.find(item=>item.id===roleId);
    const branchId=role&&role.scope==="branch"?(el("teamInviteBranch").value||null):null;
    const departmentId=role&&role.scope==="department"?(el("teamInviteDepartment").value||null):null;
    if(fullName.length<2)return message("Enter the person's full name.","error");
    if(displayName.length<2)return message("Enter a team name or position.","error");
    if(!phone)return message("A phone number is required.","error");
    if(!role)return message("Choose the role this person is being invited to perform.","error");
    if(role.scope==="branch"&&!branchId)return message("Choose the branch for this role.","error");
    if(role.scope==="department"&&!departmentId)return message("Choose the department for this role.","error");
    const button=el("teamInviteSubmit");button.disabled=true;button.textContent="Sending invitation…";
    try{
      const {data,error}=await state.supabase.rpc("invite_business_member_v2",{
        p_business_id:state.businessId,p_email:email,p_role_id:roleId,p_branch_id:branchId,
        p_department_id:departmentId,p_display_name:displayName,p_full_name:fullName,p_phone_number:phone
      });
      if(error)throw error;
      el("teamInviteForm").reset();updateInviteScopeFields();
      message("Invitation sent to the registered YEMZY PAY account. It will appear after sign-in and in Notifications.","success");
      await refresh();
    }catch(error){message(error.message||"We couldn't send the invitation.","error");}
    finally{button.disabled=state.seatLimit!==null&&state.usedSeats>=state.seatLimit;button.textContent="Send invitation";}
  }
  async function init(){
    try{
      const auth=window.YemzyAuth;if(!auth)throw new Error("Secure sign-in is unavailable. Please sign in again.");
      const session=await auth.requireAuth();if(!session)return;
      state.supabase=auth.getSupabaseClient();
      const {data:userData,error:userError}=await state.supabase.auth.getUser();
      if(userError||!userData.user)throw new Error("Your session has expired. Please sign in again.");
      state.userId=userData.user.id;
      const {data:businesses,error:businessesError}=await state.supabase.rpc("get_my_businesses");
      if(businessesError||!Array.isArray(businesses))throw new Error("We couldn't load your business access.");
      const selected=currentBusiness(state.userId,businesses);
      if(!selected)throw new Error("No business is selected for this account.");
      state.businessId=selected.business_id;state.isOwner=selected.member_role==="owner";
      const {data:entitlementData,error:entitlementError}=await state.supabase.rpc("get_business_entitlements",{p_business_id:state.businessId});
      if(entitlementError)throw entitlementError;
      const features=(entitlementData&&entitlementData.features)||{};
      state.canUseBranches=!!features["business.branches"]?.enabled;
      state.canUseDepartments=!!features["business.departments"]?.enabled;
      const {data:permissionRows,error:permissionError}=await state.supabase.rpc("get_my_business_permissions",{p_business_id:state.businessId});
      if(permissionError&&!state.isOwner)throw permissionError;
      const keys=new Set((permissionRows||[]).map(item=>item.permission_key));
      state.canManage=state.isOwner||keys.has("team.manage");
      state.canManagePermissions=state.isOwner||keys.has("roles.manage");
      const canView=state.isOwner||state.canManage||state.canManagePermissions||keys.has("team.view");
      if(!canView){section.hidden=true;return;}
      if(state.canManagePermissions||state.canManage){
        const {data:options,error:optionsError}=await state.supabase.rpc("get_business_team_options",{p_business_id:state.businessId});
        if(optionsError)throw optionsError;
        state.permissions=options.permissions||[];
        state.roles=options.roles||[];
        state.branches=options.branches||[];
        state.departments=options.departments||[];
        const branchScopeOption=el("teamAccessScope").querySelector('option[value="branch"]');
        const departmentScopeOption=el("teamAccessScope").querySelector('option[value="department"]');
        if(branchScopeOption)branchScopeOption.disabled=!state.canUseBranches||state.branches.length===0;
        if(departmentScopeOption)departmentScopeOption.disabled=!state.canUseDepartments||state.departments.length===0;
        populateInviteRoleChoices();
      }
      el("teamInvitePanel").hidden=!state.canManage;
      el("teamInvitationsPanel").hidden=!state.canManage;
      el("teamMembersPanel").hidden=false;
      el("teamAccessPanel").hidden=true;
      el("teamOpenInvite").hidden=!state.canManage;
      el("teamInviteForm").addEventListener("submit",createInvitation);
      el("teamOpenInvite").addEventListener("click",()=>{
        el("teamInvitePanel").hidden=false;
        el("teamInviteForm").scrollIntoView({behavior:"smooth",block:"center"});
      });
      el("teamInviteCancel").addEventListener("click",()=>{el("teamInvitePanel").hidden=true;});
      el("teamInviteRole").addEventListener("change",updateInviteScopeFields);
      el("teamRefresh").addEventListener("click",()=>refresh().catch(error=>message(error.message,"error")));
      el("teamAccessBack").addEventListener("click",closeAccessEditor);
      el("teamAccessScope").addEventListener("change",()=>{updateScopeFields();renderResponsibilityAnalysis();});
      el("teamAccessForm").addEventListener("submit",saveMemberAccess);
      el("teamAccessCustomNote").addEventListener("input",renderResponsibilityAnalysis);
      el("teamAccessDepartment").addEventListener("change",renderResponsibilityAnalysis);
      el("teamAccessBranch").addEventListener("change",renderResponsibilityAnalysis);
      el("teamResponsibilityAddPreset").addEventListener("click",addReadyMadeResponsibility);
      el("teamAccessConfirmCancel").addEventListener("click",()=>{const dialog=el("teamAccessConfirmDialog");if(typeof dialog.close==="function")dialog.close();else dialog.removeAttribute("open");});
      el("teamAccessConfirmSave").addEventListener("click",()=>{
        const validation=validateAccessValues(accessFormValues());
        if(validation){el("teamAccessConfirmDialog").close();message(validation,"error");return;}
        persistMemberAccess(accessFormValues(),true);
      });
      await refresh();
    }catch(error){
      console.error("YEMZY PAY team management failed:",error);
      message(error.message||"Team management could not be loaded.","error");
    }
  }
  init();
})();