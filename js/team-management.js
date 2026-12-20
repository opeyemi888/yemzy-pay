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


  function renderPermissions() {
    const host = el("teamPermissionChoices");
    if (!host) return;
    host.replaceChildren();
    if (!state.permissions.length) {
      host.textContent = state.canManageRoles ? "No permissions are currently available." : "You do not have permission to design roles.";
      return;
    }
    const groups = new Map();
    state.permissions.forEach(item => {
      const key = String(item.category || "other").toLowerCase();
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(item);
    });
    const labels = {
      business: "Business overview & finances", employees: "Employee management",
      workforce: "Employee management", salary: "Salary & compensation",
      payroll: "Payroll operations", reports: "Reports & analytics",
      settings: "Business settings", team: "Team administration",
      roles: "Roles & permissions", organisation: "Business structure",
      departments: "Departments", branches: "Branches", documents: "Documents"
    };
    groups.forEach((items, category) => {
      const group = document.createElement("section");
      group.className = "team-permission-group";
      const heading = document.createElement("h4");
      heading.textContent = labels[category] || category.replace(/[_-]/g, " ").replace(/^./, c => c.toUpperCase());
      group.appendChild(heading);
      items.forEach(permission => {
        const label = document.createElement("label");
        label.className = "team-permission-choice";
        const input = document.createElement("input");
        input.type = "checkbox";
        input.name = "teamPermission";
        input.value = permission.permission_key;
        const copy = document.createElement("span");
        const keyLabels = {
          "employees.create": "Register employees",
          "employees.view": "View employee directory",
          "employees.edit": "Edit employee records",
          "employees.archive": "Archive employees",
          "employees.restore": "Restore archived employees",
          "employees.move": "Move employees between departments or branches",
          "employees.manage": "Manage employee records",
          "salary.view": "View salary and compensation",
          "salary.manage": "Manage salary and compensation",
          "payroll.view": "View payroll",
          "payroll.prepare": "Prepare payroll",
          "payroll.submit": "Submit payroll for review",
          "payroll.approve": "Approve payroll",
          "payroll.release": "Release payroll",
          "payroll.record_payment": "Record payroll payments",
          "reports.view": "View business reports",
          "business.view": "View business overview",
          "business.manage": "Manage business information",
          "team.view": "View team members",
          "team.manage": "Manage team invitations",
          "roles.manage": "Create and manage roles",
          "settings.manage": "Manage business settings",
          "departments.view": "View departments",
          "departments.manage": "Manage departments",
          "branches.view": "View branches",
          "branches.manage": "Manage branches",
          "documents.view": "View business documents",
          "documents.manage": "Manage business documents"
        };
        const rawDescription = String(permission.description || "").trim();
        const looksLikeKey = /^[a-z][a-z0-9_]*(\\.[a-z0-9_]+)+$/.test(rawDescription);
        copy.textContent = (!rawDescription || rawDescription === permission.permission_key || looksLikeKey)
          ? (keyLabels[permission.permission_key] || permission.permission_key.split(".").map(part => part.replace(/_/g, " ").replace(/\\b\\w/g, letter => letter.toUpperCase())).join(" · "))
          : rawDescription;
        label.append(input, copy);
        group.appendChild(label);
      });
      host.appendChild(group);
    });
    const note = document.createElement("p");
    note.className = "team-permission-note";
    note.textContent = "Dashboard cards follow the underlying module permissions. No separate dashboard.view permission is currently available.";
    host.appendChild(note);
  }

  function renderMembers(rows) {
    const list = el("teamMembersList");
    const ownerCard = el("teamOwnerCard");
    list.replaceChildren();
    const owner = rows.find(row => row.legacy_role === "owner");
    if (owner) {
      ownerCard.replaceChildren();
      const mark = document.createElement("span"); mark.className = "team-owner-mark"; mark.textContent = "OWNER";
      const name = document.createElement("strong"); name.textContent = owner.display_name || owner.profile_name || "Business owner";
      const detail = document.createElement("small"); detail.textContent = "Business owner · Full administrative authority";
      ownerCard.append(mark, name, detail);
    }
    const members = rows.filter(row => row.legacy_role !== "owner");
    if (!members.length) {
      const empty = document.createElement("p"); empty.className = "team-list-empty";
      empty.textContent = "No approved team members yet. Create an invitation to begin building your team.";
      list.appendChild(empty);
      return;
    }
    members.forEach(member => {
      const card = document.createElement("article"); card.className = "team-member-card";
      const name = document.createElement("strong"); name.textContent = member.display_name || "Team member";
      const roles = document.createElement("p"); roles.textContent = (member.role_names || []).length ? member.role_names.join(", ") : "Role not assigned";
      const joined = document.createElement("small"); joined.textContent = member.joined_at ? "Joined " + new Date(member.joined_at).toLocaleDateString() : "Approved team member";
      card.append(name, roles, joined);
      if (state.canManageRoles) {
        const assign = document.createElement("button");
        assign.type = "button"; assign.className = "team-secondary";
        assign.textContent = (member.role_names || []).length ? "Manage role" : "Assign role";
        assign.addEventListener("click", () => openMemberRoleEditor(card, member));
        card.appendChild(assign);
      }
      list.appendChild(card);
    });
  }

  function openMemberRoleEditor(card, member) {
    const existing = card.querySelector(".team-member-role-editor");
    if (existing) { existing.remove(); return; }
    const form = document.createElement("form"); form.className = "team-member-role-editor";
    const roleLabel = document.createElement("label"); roleLabel.textContent = "Available role";
    const roleSelect = document.createElement("select"); roleSelect.required = true;
    option(roleSelect, "", "Choose a role");
    state.roles.forEach(role => option(roleSelect, role.id, role.name + " · " + role.scope));
    const branchLabel = document.createElement("label"); branchLabel.textContent = "Branch scope";
    const branchSelect = document.createElement("select"); option(branchSelect, "", "Choose a branch");
    state.branches.forEach(branch => option(branchSelect, branch.id, branch.name));
    const departmentLabel = document.createElement("label"); departmentLabel.textContent = "Department scope";
    const departmentSelect = document.createElement("select"); option(departmentSelect, "", "Choose a department");
    state.departments.forEach(department => option(departmentSelect, department.id, department.name));
    const role = () => state.roles.find(item => item.id === roleSelect.value);
    const updateScope = () => {
      const selected = role();
      branchLabel.hidden = !selected || selected.scope !== "branch";
      departmentLabel.hidden = !selected || selected.scope !== "department";
    };
    roleSelect.addEventListener("change", updateScope);
    const save = document.createElement("button"); save.type = "submit"; save.className = "team-primary"; save.textContent = "Save role";
    const cancel = document.createElement("button"); cancel.type = "button"; cancel.className = "team-secondary"; cancel.textContent = "Cancel";
    cancel.addEventListener("click", () => form.remove());
    roleLabel.appendChild(roleSelect); branchLabel.appendChild(branchSelect); departmentLabel.appendChild(departmentSelect);
    form.append(roleLabel, branchLabel, departmentLabel, save, cancel);
    form.addEventListener("submit", async event => {
      event.preventDefault();
      const selected = role();
      if (!selected) return;
      const branchId = selected.scope === "branch" ? branchSelect.value || null : null;
      const departmentId = selected.scope === "department" ? departmentSelect.value || null : null;
      if (selected.scope === "branch" && !branchId) return message("Choose the branch for this role.", "error");
      if (selected.scope === "department" && !departmentId) return message("Choose the department for this role.", "error");
      save.disabled = true; save.textContent = "Saving…";
      try {
        const { error } = await state.supabase.rpc("replace_business_member_role", {
          p_business_id: state.businessId, p_user_id: member.user_id, p_role_id: selected.id,
          p_branch_id: branchId, p_department_id: departmentId
        });
        if (error) throw error;
        await refresh(); message("Team member role updated.", "success");
      } catch (error) {
        message(error.message || "We couldn't assign this role.", "error");
        save.disabled = false; save.textContent = "Save role";
      }
    });
    card.appendChild(form);
  }

  function renderInvitations(rows) {
    const host = el("teamInvitationsList");
    host.replaceChildren();
    if (!rows.length) {
      const empty = document.createElement("p"); empty.className = "team-list-empty";
      empty.textContent = "There are no invitations for this business yet.";
      host.appendChild(empty); return;
    }
    rows.forEach(invite => {
      const card = document.createElement("article"); card.className = "team-invitation-card";
      const title = document.createElement("strong"); title.textContent = invite.display_name || "Team invitation";
      const email = document.createElement("p"); email.textContent = invite.email || "";
      const role = document.createElement("small"); role.textContent = invite.role_name ? invite.role_name : "Role assigned after acceptance";
      const status = document.createElement("small"); status.textContent = "Status: " + (invite.status || "unknown");
      card.append(title, email, role, status);
      if (invite.expires_at) { const expiry = document.createElement("small"); expiry.textContent = "Expires " + new Date(invite.expires_at).toLocaleString(); card.appendChild(expiry); }
      if (invite.status === "pending" && state.canManage) {
        const revoke = document.createElement("button"); revoke.type = "button"; revoke.className = "team-danger";
        revoke.textContent = "Revoke invitation"; revoke.addEventListener("click", () => revokeInvitation(invite.id));
        card.appendChild(revoke);
      }
      host.appendChild(card);
    });
  }

  function renderSeatSummary(data) {
    const card = el("teamSeatCard");
    if (!card) return;
    const limit = data.seat_limit == null ? null : Number(data.seat_limit);
    const used = Number(data.used_seats || 0);
    state.seatLimit = Number.isFinite(limit) ? limit : null;
    state.usedSeats = used;
    card.hidden = false;
    setText("teamSeatCount", state.seatLimit === null ? used + " seats used" : used + " / " + state.seatLimit + " seats");
    setText("teamSeatAvailability", data.available_seats == null ? "No fixed limit" : Number(data.available_seats) + " available");
    setText("teamSeatNote", Number(data.pending_invitation_count || 0) + " pending invitations reserve seats. Employees do not use team seats.");
    const progress = el("teamSeatProgress");
    if (progress) {
      const percent = state.seatLimit ? Math.min(100, Math.round(used / state.seatLimit * 100)) : 0;
      progress.style.width = percent + "%"; progress.setAttribute("aria-valuenow", String(percent));
    }
    const inviteButton = el("teamInviteSubmit");
    if (inviteButton) inviteButton.disabled = state.seatLimit !== null && used >= state.seatLimit;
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
          if (state.canManageRoles) {
            const actions = document.createElement("div");
            actions.className = "team-role-actions";
            const edit = document.createElement("button");
            edit.type = "button";
            edit.className = "team-secondary";
            edit.textContent = "Edit title & permissions";
            edit.addEventListener("click", () => startEditRole(role));
            actions.appendChild(edit);
            if (!role.is_protected) {
              const remove = document.createElement("button");
              remove.type = "button";
              remove.className = "team-danger";
              remove.textContent = "Delete role";
              remove.addEventListener("click", () => deleteRole(role));
              actions.appendChild(remove);
            }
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
      { terms: ["register employee","add employee","create employee","new staff","register staff"], keys: ["employees.create"] },
      { terms: ["edit employee","update employee","change employee","edit staff"], keys: ["employees.edit"] },
      { terms: ["archive employee","archive staff"], keys: ["employees.archive"] },
      { terms: ["restore employee","restore staff"], keys: ["employees.restore"] },
      { terms: ["move employee","transfer employee","move staff","transfer staff","change department","change branch"], keys: ["employees.move"] },
      { terms: ["approve bulk import","approve employee import","approve staff import"], keys: ["employees.bulk_import.approve"] },
      { terms: ["manage all employee actions","full employee management"], keys: ["employees.manage"] },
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
      const branchScopeOption = el("teamRoleScope").querySelector('option[value="branch"]');
      const departmentScopeOption = el("teamRoleScope").querySelector('option[value="department"]');
      if (branchScopeOption) branchScopeOption.disabled = state.branches.length === 0;
      if (departmentScopeOption) departmentScopeOption.disabled = state.departments.length === 0;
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
