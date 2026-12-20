(function () {
  "use strict";
  const KEY = "yemzy_pay_selected_business_id";
  const section = document.getElementById("team-section");
  if (!section) return;
  const el = id => document.getElementById(id);
  const state = {
    supabase:null,businessId:null,userId:null,isOwner:false,canManage:false,
    canManagePermissions:false,canUseBranches:false,canUseDepartments:false,
    branches:[],departments:[],permissions:[],seatLimit:null,usedSeats:0,activeMember:null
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
      "employees.create":"Register employees","employees.view":"View employee directory",
      "employees.edit":"Edit employee records","employees.archive":"Archive employees",
      "employees.restore":"Restore archived employees","employees.move":"Move employees between departments or branches",
      "employees.manage":"Manage employee records","salary.view":"View salary and compensation",
      "salary.manage":"Manage salary and compensation","payroll.view":"View payroll",
      "payroll.prepare":"Prepare payroll","payroll.submit":"Submit payroll for review",
      "payroll.approve":"Approve payroll","payroll.release":"Release payroll",
      "payroll.record_payment":"Record payroll payments","reports.view":"View business reports",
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
    host.onchange=event=>{if(event.target&&event.target.name==="teamAccessPermission")updateCount();};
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
      const count=document.createElement("small");count.className="team-member-permission-summary";
      const permissions=Array.isArray(member.permission_keys)?member.permission_keys:[];
      count.textContent=permissions.length?permissions.length+" individual permissions":"Access not assigned yet";
      const joined=document.createElement("small");joined.className="team-member-meta";
      joined.textContent=member.joined_at?"Joined "+new Date(member.joined_at).toLocaleDateString():"Approved team member";
      card.append(display,count,joined);
      if(member.custom_access_note){
        const custom=document.createElement("small");custom.className="team-member-custom-note";
        custom.textContent=member.custom_access_note;card.appendChild(custom);
      }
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
  async function saveMemberAccess(event){
    event.preventDefault();
    if(!state.activeMember||!state.canManagePermissions)return;
    const scope=el("teamAccessScope").value;
    const branchId=scope==="business"?null:(el("teamAccessBranch").value||null);
    const departmentId=scope==="department"?(el("teamAccessDepartment").value||null):null;
    if(scope==="branch"&&!branchId)return message("Choose the branch this member can access.","error");
    if(scope==="department"&&!departmentId)return message("Choose the department this member can access.","error");
    const keys=Array.from(document.querySelectorAll('input[name="teamAccessPermission"]:checked')).map(input=>input.value);
    const button=el("teamAccessSave");button.disabled=true;button.textContent="Saving permissions…";
    try{
      const {error}=await state.supabase.rpc("set_business_member_access_v2",{
        p_business_id:state.businessId,p_user_id:state.activeMember.user_id,
        p_permission_keys:keys,p_scope:scope,p_branch_id:branchId,p_department_id:departmentId
      });
      if(error)throw error;
      const {error:noteError}=await state.supabase.rpc("set_business_member_access_note_v1",{
        p_business_id:state.businessId,p_user_id:state.activeMember.user_id,
        p_note:el("teamAccessCustomNote").value.trim()
      });
      if(noteError)throw noteError;
      await refresh();closeAccessEditor();message("Permissions and owner-written responsibility saved securely.","success");
    }catch(error){message(error.message||"We couldn't save these permissions.","error");}
    finally{button.disabled=false;button.textContent="Save permissions";}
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
    const invite=el("teamOpenInvite");if(invite)invite.disabled=state.seatLimit!==null&&used>=state.seatLimit;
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
    if(!window.confirm("Revoke this invitation? Its private link will stop working."))return;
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
    if(fullName.length<2)return message("Enter the person's full name.","error");
    if(displayName.length<2)return message("Enter a team name or position.","error");
    if(!phone)return message("A phone number is required.","error");
    const button=el("teamInviteSubmit");button.disabled=true;button.textContent="Creating invitation…";
    try{
      const {data,error}=await state.supabase.rpc("invite_business_member_v2",{
        p_business_id:state.businessId,p_email:email,p_role_id:null,p_branch_id:null,
        p_department_id:null,p_display_name:displayName,p_full_name:fullName,p_phone_number:phone
      });
      if(error)throw error;
      const url=new URL("./team-invitation.html",window.location.href);
      url.searchParams.set("token",data.invitation_token);
      el("teamInviteUrl").value=url.href;
      el("teamInviteExpiry").textContent="Expires: "+new Date(data.expires_at).toLocaleString();
      el("teamInviteLink").hidden=false;
      el("teamInviteForm").reset();
      message("Invitation created. Copy the private link and share it only with the invited email address.","success");
      await refresh();
    }catch(error){message(error.message||"We couldn't create the invitation.","error");}
    finally{button.disabled=state.seatLimit!==null&&state.usedSeats>=state.seatLimit;button.textContent="Create invitation";}
  }
  async function copyInvitation(){
    const input=el("teamInviteUrl");
    try{await navigator.clipboard.writeText(input.value);message("Invitation link copied. Share it only with the invited person.","success");}
    catch(_){input.focus();input.select();const copied=document.execCommand("copy");message(copied?"Invitation link copied.":"Select and copy the invitation link manually.",copied?"success":"error");}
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
      if(state.canManagePermissions){
        const {data:options,error:optionsError}=await state.supabase.rpc("get_business_team_options",{p_business_id:state.businessId});
        if(optionsError)throw optionsError;
        state.permissions=options.permissions||[];
        state.branches=options.branches||[];
        state.departments=options.departments||[];
        const branchScopeOption=el("teamAccessScope").querySelector('option[value="branch"]');
        const departmentScopeOption=el("teamAccessScope").querySelector('option[value="department"]');
        if(branchScopeOption)branchScopeOption.disabled=!state.canUseBranches||state.branches.length===0;
        if(departmentScopeOption)departmentScopeOption.disabled=!state.canUseDepartments||state.departments.length===0;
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
      el("teamCopyInvite").addEventListener("click",copyInvitation);
      el("teamRefresh").addEventListener("click",()=>refresh().catch(error=>message(error.message,"error")));
      el("teamAccessBack").addEventListener("click",closeAccessEditor);
      el("teamAccessScope").addEventListener("change",updateScopeFields);
      el("teamAccessForm").addEventListener("submit",saveMemberAccess);
      await refresh();
    }catch(error){
      console.error("YEMZY PAY team management failed:",error);
      message(error.message||"Team management could not be loaded.","error");
    }
  }
  init();
})();