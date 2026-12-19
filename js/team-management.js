(function () {
  "use strict";
  const KEY = "yemzy_pay_selected_business_id";
  const section = document.getElementById("team-section");
  if (!section) return;

  const el = id => document.getElementById(id);
  const state = {
    supabase: null, businessId: null, userId: null, isOwner: false,
    canManage: false, canManageRoles: false, roles: [], branches: [],
    departments: [], permissions: [], selectedInvite: null,
    seatLimit: null, usedSeats: 0, canCreateCustomRoles: false, editingRoleId: null
  };

  function message(text, type) {
    const box = el("teamMessage");
    box.textContent = text;
    box.className = "team-message" + (type ? " " + type : "");
  }

  function setText(id, text) {
    const node = el(id);
    if (node) node.textContent = text;
  }

  function option(select, value, label) {
    const node = document.createElement("option");
    node.value = value;
    node.textContent = label;
    select.appendChild(node);
  }

  function currentBusiness(userId, businesses) {
    const stored = localStorage.getItem(KEY + ":" + userId) || localStorage.getItem(KEY);
    return businesses.find(item => item.business_id === stored) || businesses[0] || null;
  }

  function renderRoles() {
    const library = el("teamRoleLibrary");
    if (library) {
      library.replaceChildren();
      if (!state.roles.length) {
        const empty = document.createElement("p");
        empty.className = "team-list-empty";
        empty.textContent = "No saved roles yet. Create your first custom role below.";
        library.appendChild(empty);
      } else {
        state.roles.forEach(role => {
          const card = document.createElement("article");
          card.className = "team-role-card";
          const title = document.createElement("strong");
          title.textContent = role.name;
          const scope = document.createElement("span");
          scope.className = "team-role-scope";
          scope.textContent = String(role.scope || "business").replace(/^./,x=>x.toUpperCase()) + " access";
          const description = document.createElement("p");
          description.textContent = role.description || "Custom access profile for approved team responsibilities.";
          const count = document.createElement("small");
          count.textContent = (Array.isArray(role.permission_keys) ? role.permission_keys.length : 0) + " permissions";
          card.append(title, scope, description, count);
          if (!role.is_protected && state.canManageRoles) {
            const actions = document.createElement("div");
            actions.className = "team-role-actions";
            const edit = document.createElement("button");
            edit.type = "button";
            edit.className = "team-secondary";
            edit.textContent = "Edit role";
            edit.addEventListener("click", () => startEditRole(role));
            const remove = document.createElement("button");
            remove.type = "button";
            remove.className = "team-danger";
            remove.textContent = "Delete role";
            remove.addEventListener("click", () => deleteRole(role));
            actions.append(edit, remove);
            card.appendChild(actions);
          }
          library.appendChild(card);
        });
      }
    }
  }

  function startEditRole(role) {
    state.editingRoleId = role.id;
    el("teamRoleName").value = role.name || "";
    el("teamRoleScope").value = role.scope || "business";
    el("teamRoleDescription").value = role.description || "";
    const selected = new Set(Array.isArray(role.permission_keys) ? role.permission_keys : []);
    document.querySelectorAll('input[name="teamPermission"]').forEach(input => {
      input.checked = selected.has(input.value);
    });
    el("teamRoleSubmit").textContent = "Save role changes";
    el("teamRoleCancel").hidden = false;
    el("teamRoleForm").scrollIntoView({behavior:"smooth",block:"center"});
  }

  function cancelRoleEdit() {
    state.editingRoleId = null;
    el("teamRoleForm").reset();
    document.querySelectorAll('input[name="teamPermission"]').forEach(input => { input.checked = false; });
    el("teamRoleSubmit").textContent = "Create custom role";
    el("teamRoleCancel").hidden = true;
  }

  async function deleteRole(role) {
    if (!window.confirm('Delete the custom role "' + role.name + '"? Roles currently assigned to members or pending invitations must be reassigned or revoked first.')) return;
    try {
      const { error } = await state.supabase.rpc("delete_business_role", {
        p_business_id: state.businessId,
        p_role_id: role.id
      });
      if (error) throw error;
      if (state.editingRoleId === role.id) cancelRoleEdit();
      await loadRoleOptions();
      message("Custom role deleted.", "success");
    } catch (error) {
      message(error.message || "This role could not be deleted. Reassign members and invitations first.", "error");
    }
  }

  async function loadRoleOptions() {
    const { data, error } = await state.supabase.rpc("get_business_team_options", { p_business_id: state.businessId });
    if (error) throw error;
    state.roles = data.roles || [];
    state.permissions = state.canManageRoles ? (data.permissions || []) : [];
    renderRoles();
    renderPermissions();
  }

  function renderScopes() {
    const branch = el("teamInviteBranch");
    const department = el("teamInviteDepartment");
    branch.replaceChildren();
    department.replaceChildren();
    option(branch, "", "Choose branch");
    option(department, "", "Choose department");
    state.branches.forEach(item => option(branch, item.id, item.name));
    state.departments.forEach(item => option(department, item.id, item.name));
  }

  function renderPermissions() {
    const host = el("teamPermissionChoices");
    host.replaceChildren();
    const dashboardGroup = document.createElement("div");
    dashboardGroup.className = "team-permission-group team-permission-info";
    const dashboardHeading = document.createElement("h4");
    dashboardHeading.textContent = "Dashboard";
    const dashboardNote = document.createElement("p");
    dashboardNote.textContent = "Dashboard cards follow the permissions for their underlying modules. YEMZY PAY does not currently expose a separate dashboard permission.";
    dashboardGroup.append(dashboardHeading, dashboardNote);
    host.appendChild(dashboardGroup);
    const groups = new Map();
    const categoryLabels = {
      business: "Business overview & finances",
      organisation: "Business structure",
      documents: "Documents & records",
      employees: "Employee management",
      integrations: "Integrations & API access",
      payroll: "Payroll management",
      salary: "Salary & bank details",
      reports: "Reports & analytics",
      settings: "Settings & administration",
      team: "Team & permissions",
      workforce: "Employee management"
    };
    state.permissions.forEach(item => {
      const key = String(item.category || "").toLowerCase();
      const category = categoryLabels[key] || "Other permissions";
      if (!groups.has(category)) groups.set(category, []);
      groups.get(category).push(item);
    });
    [...groups.entries()].sort((a,b)=>a[0].localeCompare(b[0])).forEach(([category, items]) => {
      items.sort((a,b)=>String(a.description || a.permission_key).localeCompare(String(b.description || b.permission_key)));
      const group = document.createElement("div");
      group.className = "team-permission-group";
      const heading = document.createElement("h4");
      heading.textContent = category;
      group.appendChild(heading);
      items.forEach(item => {
        const label = document.createElement("label");
        label.className = "team-permission-choice";
        const checkbox = document.createElement("input");
        checkbox.type = "checkbox";
        checkbox.name = "teamPermission";
        checkbox.value = item.permission_key;
        const copy = document.createElement("span");
        copy.textContent = item.description || item.permission_key;
        label.append(checkbox, copy);
        group.appendChild(label);
      });
      host.appendChild(group);
    });
    if (!state.permissions.length) host.textContent = "Custom role creation is not available for your current permissions.";
  }

  function renderRoleAssignmentControls(host, member) {
    if (!state.canManageRoles || member.legacy_role === "owner") return;

    const controls = document.createElement("div");
    controls.className = "team-row-actions team-role-assignment";
    const open = document.createElement("button");
    open.type = "button";
    open.className = "team-secondary";
    open.textContent = Array.isArray(member.role_names) && member.role_names.length ? "Manage role" : "Assign role";

    const editor = document.createElement("div");
    editor.className = "team-role-assignment-editor";
    editor.hidden = true;
    const roleSelect = document.createElement("select");
    roleSelect.setAttribute("aria-label", "Role for " + (member.display_name || "team member"));
    option(roleSelect, "", "Choose an available role");
    state.roles.forEach(role => option(roleSelect, role.id, role.name));
    const branchSelect = document.createElement("select");
    branchSelect.setAttribute("aria-label", "Branch access scope");
    option(branchSelect, "", "Choose branch");
    state.branches.forEach(item => option(branchSelect, item.id, item.name));
    branchSelect.hidden = true;
    const departmentSelect = document.createElement("select");
    departmentSelect.setAttribute("aria-label", "Department access scope");
    option(departmentSelect, "", "Choose department");
    state.departments.forEach(item => option(departmentSelect, item.id, item.name));
    departmentSelect.hidden = true;
    const save = document.createElement("button");
    save.type = "button";
    save.className = "team-primary";
    save.textContent = "Save role";
    save.disabled = true;
    const cancel = document.createElement("button");
    cancel.type = "button";
    cancel.className = "team-secondary";
    cancel.textContent = "Cancel";

    roleSelect.addEventListener("change", () => {
      const selected = state.roles.find(role => role.id === roleSelect.value);
      branchSelect.hidden = !selected || selected.scope !== "branch";
      departmentSelect.hidden = !selected || selected.scope !== "department";
      save.disabled = !selected;
    });
    open.addEventListener("click", () => {
      editor.hidden = !editor.hidden;
      open.textContent = editor.hidden
        ? (Array.isArray(member.role_names) && member.role_names.length ? "Manage role" : "Assign role")
        : "Close role assignment";
    });
    cancel.addEventListener("click", () => {
      editor.hidden = true;
      open.textContent = Array.isArray(member.role_names) && member.role_names.length ? "Manage role" : "Assign role";
      roleSelect.value = "";
      branchSelect.hidden = true;
      departmentSelect.hidden = true;
      save.disabled = true;
    });
    save.addEventListener("click", async () => {
      const selected = state.roles.find(role => role.id === roleSelect.value);
      if (!selected) return;
      const branchId = selected.scope === "branch" ? branchSelect.value || null : null;
      const departmentId = selected.scope === "department" ? departmentSelect.value || null : null;
      if (selected.scope === "branch" && !branchId) return message("Choose the branch this role should cover.", "error");
      if (selected.scope === "department" && !departmentId) return message("Choose the department this role should cover.", "error");
      save.disabled = true;
      save.textContent = "Saving…";
      try {
        const { error } = await state.supabase.rpc("replace_business_member_role", {
          p_business_id: state.businessId, p_user_id: member.user_id,
          p_role_id: selected.id, p_branch_id: branchId, p_department_id: departmentId
        });
        if (error) throw error;
        message("Role assigned successfully. The member's access has been updated.", "success");
        await refresh();
      } catch (error) {
        message(error.message || "We couldn't assign this role.", "error");
        save.disabled = false;
        save.textContent = "Save role";
      }
    });
    editor.append(roleSelect, branchSelect, departmentSelect, save, cancel);
    controls.append(open, editor);
    host.appendChild(controls);
  }

  function renderMembers(rows) {
    const host = el("teamMembersList");
    const owner = rows.find(member => member.legacy_role === "owner");
    const ownerCard = el("teamOwnerCard");
    if (ownerCard) {
      ownerCard.replaceChildren();
      const mark = document.createElement("span");
      mark.className = "team-owner-mark";
      mark.textContent = "OWNER";
      const name = document.createElement("strong");
      name.textContent = owner && owner.profile_name ? owner.profile_name : "Business owner";
      const detail = document.createElement("small");
      detail.textContent = "Business owner · Full administrative authority";
      ownerCard.append(mark, name, detail);
    }
    host.replaceChildren();
    const members = rows.filter(member => member.legacy_role !== "owner");
    if (!members.length) {
      const empty = document.createElement("div");
      empty.className = "team-list-empty";
      empty.textContent = "No approved team members yet. Create your first invitation above to build your team.";
      host.appendChild(empty);
      return;
    }
    members.forEach(member => {
      const row = document.createElement("article");
      row.className = "team-row team-member-card";
      const main = document.createElement("div");
      main.className = "team-row-main";
      const title = document.createElement("strong");
      title.className = "team-member-display-name";
      title.textContent = member.display_name || "Team member";
      const joined = document.createElement("small");
      joined.className = "team-member-meta";
      joined.textContent = "Approved member · Joined " + new Date(member.joined_at).toLocaleDateString();
      main.append(title, joined);
      row.appendChild(main);

      if (state.isOwner) {
        const rename = document.createElement("button");
        rename.type = "button";
        rename.className = "team-secondary";
        rename.textContent = "Edit display name";
        rename.addEventListener("click", () => renameMember(member));
        row.appendChild(rename);
      }
      renderRoleAssignmentControls(row, member);
      if (state.canManage && member.legacy_role !== "owner") {
        const actions = document.createElement("div");
        actions.className = "team-row-actions";
        const remove = document.createElement("button");
        remove.type = "button";
        remove.className = "team-danger";
        remove.textContent = "Remove access";
        remove.addEventListener("click", () => removeMember(member));
        actions.appendChild(remove);
        row.appendChild(actions);
      }
      host.appendChild(row);
    });
  }

  async function renameMember(member) {
    const nextName = window.prompt("Set the name or position shown in your team workspace:", member.display_name || "");
    if (nextName === null) return;
    if (nextName.trim().length < 2 || nextName.trim().length > 80) {
      return message("Display names must contain 2 to 80 characters.", "error");
    }
    try {
      const { error } = await state.supabase.rpc("update_business_member_display_name", {
        p_business_id: state.businessId,
        p_user_id: member.user_id,
        p_display_name: nextName.trim()
      });
      if (error) throw error;
      message("Team display name updated.", "success");
      await refresh();
    } catch (error) {
      message(error.message || "We couldn't update this display name.", "error");
    }
  }

  async function removeMember(member) {
    const reason = window.prompt("Why are you removing " + (member.display_name || "this member") + "? Enter at least 8 characters for the audit record.");
    if (reason === null) return;
    if (reason.trim().length < 8) return message("Please enter a reason of at least 8 characters.", "error");
    if (!window.confirm("Remove this person from this business? Their access to this business will end.")) return;
    try {
      const { error } = await state.supabase.rpc("remove_business_member", {
        p_business_id: state.businessId,
        p_user_id: member.user_id,
        p_reason: reason.trim()
      });
      if (error) throw error;
      await refresh();
    } catch (error) {
      message(error.message || "We couldn't remove this team member.", "error");
    }
  }

  function renderInvitations(rows) {
    const host = el("teamInvitationsList");
    host.replaceChildren();
    if (!rows.length) {
      const empty = document.createElement("div");
      empty.className = "team-list-empty";
      empty.textContent = "There are no invitations for this business yet.";
      host.appendChild(empty);
      return;
    }
    rows.forEach(invite => {
      const row = document.createElement("div");
      row.className = "team-row";
      const main = document.createElement("div");
      main.className = "team-row-main";
      const email = document.createElement("strong");
      email.textContent = invite.display_name || "Team invitation";
      const detail = document.createElement("small");
      detail.textContent = "Invitation sent to " + invite.email + " · Role assigned after acceptance · Expires " + new Date(invite.expires_at).toLocaleString();
      const status = document.createElement("span");
      status.className = "team-status " + String(invite.status || "").toLowerCase();
      status.textContent = invite.status || "unknown";
      main.append(email, detail, status);
      row.appendChild(main);
      if (invite.status === "pending" && state.canManage) {
        const actions = document.createElement("div");
        actions.className = "team-row-actions";
        const revoke = document.createElement("button");
        revoke.type = "button";
        revoke.className = "team-secondary";
        revoke.textContent = "Revoke";
        revoke.addEventListener("click", () => revokeInvitation(invite.id));
        actions.appendChild(revoke);
        row.appendChild(actions);
      }
      host.appendChild(row);
    });
  }

  function renderSeatSummary(summary) {
    const card = el("teamSeatCard");
    if (!card || !summary) return;
    const used = Number(summary.used_seats || 0);
    const limit = summary.seat_limit == null ? null : Number(summary.seat_limit);
    const available = summary.available_seats == null ? null : Number(summary.available_seats);
    state.usedSeats = used;
    state.seatLimit = limit;
    setText("teamSeatCount", limit === null ? used + " seats in use" : used + " of " + limit + " seats used");
    setText("teamSeatAvailability", limit === null ? "No fixed seat cap" : available + " available");
    const progress = el("teamSeatProgress");
    if (progress) {
      progress.style.width = limit === null ? "0%" : Math.min(100, limit > 0 ? used / limit * 100 : 100) + "%";
      progress.setAttribute("aria-valuenow", String(limit === null ? 0 : Math.min(100, limit > 0 ? used / limit * 100 : 100)));
    }
    const full = limit !== null && used >= limit;
    setText("teamSeatNote", full
      ? "All team seats are currently in use. Remove a member or review your plan before inviting someone else."
      : "The business owner counts as one seat. Pending invitations reserve seats; employee records do not use team seats.");
    const inviteButton = el("teamInviteSubmit");
    if (inviteButton) inviteButton.disabled = full;
    card.hidden = false;
  }

  async function refresh() {
    message("Refreshing team information…");
    const [teamResult, inviteResult, seatResult] = await Promise.all([
      state.supabase.rpc("get_business_team_workspace", { p_business_id: state.businessId }),
      state.supabase.rpc("get_business_invitations_workspace", { p_business_id: state.businessId }),
      state.supabase.rpc("get_business_team_seat_usage", { p_business_id: state.businessId })
    ]);
    if (teamResult.error) throw teamResult.error;
    if (inviteResult.error) throw inviteResult.error;
    if (seatResult.error) throw seatResult.error;
    renderMembers(teamResult.data || []);
    renderInvitations(inviteResult.data || []);
    renderSeatSummary(seatResult.data || {});
    message("Team information is up to date.", "success");
  }

  async function revokeInvitation(id) {
    if (!window.confirm("Revoke this pending invitation? The invitation link will stop working.")) return;
    try {
      const { error } = await state.supabase.rpc("revoke_business_invitation", {
        p_business_id: state.businessId, p_invitation_id: id, p_reason: "Revoked by business owner or authorised team manager"
      });
      if (error) throw error;
      await refresh();
    } catch (error) {
      message(error.message || "We couldn't revoke that invitation.", "error");
    }
  }

  function updateInviteScope() {
    return;
  }

  async function createInvitation(event) {
    event.preventDefault();
    if (!state.canManage) return;
    if (state.seatLimit !== null && state.usedSeats >= state.seatLimit) {
      return message("All team seats are in use. Remove a member or review your plan before inviting someone else.", "error");
    }
    const email = el("teamInviteEmail").value.trim().toLowerCase();
    const displayName = el("teamInviteDisplayName").value.trim();
    if (displayName.length < 2 || displayName.length > 80) return message("Enter a team display name between 2 and 80 characters.", "error");
    const branchId = null;
    const departmentId = null;

    const button = el("teamInviteSubmit");
    button.disabled = true;
    button.textContent = "Creating invitation…";
    try {
      const { data, error } = await state.supabase.rpc("invite_business_member", {
        p_business_id: state.businessId,
        p_email: email,
        p_role_id: null,
        p_branch_id: branchId,
        p_department_id: departmentId,
        p_display_name: displayName
      });
      if (error) throw error;
      const url = new URL("./team-invitation.html", window.location.href);
      url.searchParams.set("token", data.invitation_token);
      el("teamInviteUrl").value = url.href;
      el("teamInviteExpiry").textContent = "Expires: " + new Date(data.expires_at).toLocaleString();
      el("teamInviteLink").hidden = false;
      el("teamInviteEmail").value = "";
      el("teamInviteDisplayName").value = "";
      message("Invitation created. Copy the private link and share it with the invited email address.", "success");
      await refresh();
    } catch (error) {
      message(error.message || "We couldn't create the invitation.", "error");
    } finally {
      button.disabled = state.seatLimit !== null && state.usedSeats >= state.seatLimit;
      button.textContent = "Create invitation";
    }
  }

  async function copyInvitation() {
    const input = el("teamInviteUrl");
    try {
      await navigator.clipboard.writeText(input.value);
      message("Invitation link copied. Share it only with the invited person.", "success");
    } catch (_) {
      input.focus();
      input.select();
      const copied = document.execCommand("copy");
      message(copied ? "Invitation link copied." : "Select and copy the invitation link manually.", copied ? "success" : "error");
    }
  }


  function suggestRolePermissions() {
    const description = String(el("teamRoleDescription").value || "").toLowerCase();
    if (!description.trim()) return message("Describe the responsibilities first, then request permission suggestions.", "error");
    const rules = [
      { terms: ["view employee","see employee","employee records","staff records","staff information"], keys: ["employees.view"] },
      { terms: ["register employee","add employee","create employee","new staff","register staff"], keys: ["employees.manage"] },
      { terms: ["edit employee","update employee","change employee","edit staff"], keys: ["employees.manage"] },
      { terms: ["archive employee","archive staff"], keys: ["employees.manage"] },
      { terms: ["restore employee","restore staff"], keys: ["employees.manage"] },
      { terms: ["salary","compensation","pay rate"], keys: ["salary.view"] },
      { terms: ["change salary","edit salary","manage salary"], keys: ["salary.manage"] },
      { terms: ["view payroll","see payroll","payroll history"], keys: ["payroll.view"] },
      { terms: ["prepare payroll","create payroll","edit payroll"], keys: ["payroll.prepare"] },
      { terms: ["submit payroll"], keys: ["payroll.submit"] },
      { terms: ["approve payroll","review payroll"], keys: ["payroll.approve"] },
      { terms: ["record payment","record payroll payment"], keys: ["payroll.record_payment"] },
      { terms: ["release payroll"], keys: ["payroll.release"] },
      { terms: ["view reports","business reports","analytics"], keys: ["reports.view"] },
      { terms: ["manage settings","business settings"], keys: ["settings.manage"] },
      { terms: ["invite team","invite members","manage team"], keys: ["team.manage"] },
      { terms: ["manage roles","create roles","assign roles"], keys: ["roles.manage"] },
      { terms: ["manage departments"], keys: ["departments.manage"] },
      { terms: ["view departments"], keys: ["departments.view"] },
      { terms: ["manage branches"], keys: ["branches.manage"] },
      { terms: ["view branches"], keys: ["branches.view"] },
      { terms: ["view business","business overview"], keys: ["business.view"] },
      { terms: ["edit business","manage business"], keys: ["business.manage"] },
      { terms: ["view documents"], keys: ["documents.view"] },
      { terms: ["manage documents"], keys: ["documents.manage"] }
    ];
    const available = new Map(state.permissions.map(item => [item.permission_key, item]));
    const found = new Set();
    rules.forEach(rule => {
      if (rule.terms.some(term => description.includes(term))) {
        rule.keys.forEach(key => { if (available.has(key)) found.add(key); });
      }
    });
    const host = el("teamRoleSuggestions");
    host.replaceChildren();
    if (!found.size) {
      host.textContent = "No matching supported permissions were found. Select permissions manually from the catalogue below.";
      return;
    }
    const intro = document.createElement("p");
    intro.textContent = "Suggested matches only. Nothing is selected until you add it:";
    host.appendChild(intro);
    found.forEach(key => {
      const permission = available.get(key);
      const row = document.createElement("div");
      row.className = "team-role-suggestion";
      const label = document.createElement("span");
      label.textContent = permission.description || key;
      const add = document.createElement("button");
      add.type = "button";
      add.className = "team-secondary";
      add.textContent = "Add permission";
      add.addEventListener("click", () => {
        const input = Array.from(document.querySelectorAll('input[name="teamPermission"]')).find(item => item.value === key);
        if (input) input.checked = true;
        add.textContent = "Added";
        add.disabled = true;
      });
      row.append(label, add);
      host.appendChild(row);
    });
  }

  async function createRole(event) {
    event.preventDefault();
    if (!state.canManageRoles) return;
    const keys = Array.from(document.querySelectorAll('input[name="teamPermission"]:checked')).map(input => input.value);
    if (!keys.length) return message("Select at least one permission for this role.", "error");
    const button = el("teamRoleSubmit");
    const editing = Boolean(state.editingRoleId);
    button.disabled = true;
    button.textContent = editing ? "Saving role…" : "Creating role…";
    try {
      const args = {
        p_business_id: state.businessId,
        p_name: el("teamRoleName").value.trim(),
        p_scope: el("teamRoleScope").value,
        p_description: el("teamRoleDescription").value.trim() || null,
        p_permission_keys: keys
      };
      const { error } = editing
        ? await state.supabase.rpc("update_business_role", {...args,p_role_id:state.editingRoleId})
        : await state.supabase.rpc("create_business_role", args);
      if (error) throw error;
      cancelRoleEdit();
      await loadRoleOptions();
      message(editing ? "Custom role updated successfully." : "Custom role created successfully.", "success");
    } catch (error) {
      message(error.message || "We couldn't save that role.", "error");
    } finally {
      button.disabled = false;
      button.textContent = state.editingRoleId ? "Save role changes" : "Create custom role";
    }
  }

  async function init() {
    try {
      const auth = window.YemzyAuth;
      if (!auth) throw new Error("Secure sign-in is unavailable. Please sign in again.");
      const session = await auth.requireAuth();
      if (!session) return;
      state.supabase = auth.getSupabaseClient();
      const { data: userData, error: userError } = await state.supabase.auth.getUser();
      if (userError || !userData.user) throw new Error("Your session has expired. Please sign in again.");
      state.userId = userData.user.id;
      const { data: businesses, error: businessesError } = await state.supabase.rpc("get_my_businesses");
      if (businessesError || !Array.isArray(businesses)) throw new Error("We couldn't load your business access.");
      const selected = currentBusiness(state.userId, businesses);
      if (!selected) throw new Error("No business is selected for this account.");
      state.businessId = selected.business_id;
      state.isOwner = selected.member_role === "owner";

      const { data: entitlementData, error: entitlementError } = await state.supabase.rpc("get_business_entitlements", { p_business_id: state.businessId });
      if (entitlementError) throw entitlementError;
      if (!entitlementData || !entitlementData.features) throw new Error("We couldn't confirm this business's team plan allowances.");
      state.canCreateCustomRoles = !!entitlementData.features["team.custom_roles"]?.enabled;

      const { data: permissions, error: permissionsError } = await state.supabase.rpc("get_my_business_permissions", { p_business_id: state.businessId });
      if (permissionsError && !state.isOwner) throw permissionsError;
      const keys = new Set((permissions || []).map(item => item.permission_key));
      state.canManage = state.isOwner || keys.has("team.manage");
      state.canManageRoles = state.isOwner || keys.has("roles.manage");
      const canView = state.canManage || keys.has("team.view");
      if (!canView) {
        section.hidden = true;
        return;
      }

      const { data: options, error: optionsError } = await state.supabase.rpc("get_business_team_options", { p_business_id: state.businessId });
      if (optionsError) throw optionsError;
      state.roles = (options.roles || []).filter(role => state.canCreateCustomRoles || role.is_protected);
      state.branches = options.branches || [];
      state.departments = options.departments || [];
      state.permissions = state.canManageRoles ? (options.permissions || []) : [];
      renderRoles();
            renderPermissions();
      el("teamMembersPanel").hidden = false;
      el("teamInvitationsPanel").hidden = !state.canManage;
      el("teamInvitePanel").hidden = !state.canManage;
      el("teamRolesPanel").hidden = !state.canManageRoles;
      el("teamCustomRolesNotice").hidden = false;

      el("teamInviteForm").addEventListener("submit", createInvitation);
      el("teamCopyInvite").addEventListener("click", copyInvitation);
      el("teamRefresh").addEventListener("click", () => refresh().catch(error => message(error.message, "error")));
      if (state.canManageRoles) {
        el("teamRoleForm").addEventListener("submit", createRole);
        el("teamRoleCancel").addEventListener("click", cancelRoleEdit);
        el("teamRoleSuggest").addEventListener("click", suggestRolePermissions);
      }
      setText("teamAccessState", state.canManage ? "Manage access" : "View access");
      await refresh();
    } catch (error) {
      console.error("YEMZY PAY team management failed:", error);
      setText("teamAccessState", "Unavailable");
      message(error.message || "Team management could not be loaded.", "error");
    }
  }

  init();
})();
