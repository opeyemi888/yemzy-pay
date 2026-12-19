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
