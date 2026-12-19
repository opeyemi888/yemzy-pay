"use strict";
(() => {
  const selectedIds = new Set();
  let active = null;
  let renderSequence = 0;
  let cachedBusinessId = null;
  let cachedStructure = null;
  let cachedPermissionKeys = new Set();

  const el = (tag, className, text) => {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  };
  const normal = value => String(value || "").trim().toLocaleLowerCase();
  const initials = name => String(name || "Employee").trim().split(/\s+/).filter(Boolean).slice(0,2).map(x=>x[0].toUpperCase()).join("");
  const escapeId = value => String(value || "");

  function employeeRow(employee, archived) {
    const row = el("div","directory-employee-row");
    row.dataset.employeeId = employee.id;
    const check = el("input","directory-employee-check");
    check.type = "checkbox";
    check.checked = selectedIds.has(employee.id);
    check.setAttribute("aria-label","Select "+(employee.full_name || "employee"));
    check.addEventListener("change",()=>toggleSelected(employee.id,check.checked));
    const avatar = el("span","directory-employee-avatar",initials(employee.full_name));
    const main = el("span","directory-employee-main");
    const name = el("strong","directory-employee-name",employee.full_name || "Unnamed employee");
    const meta = el("span","directory-employee-meta",[employee.job_title || "No job title",archived ? "Archived" : (employee.status === "active" ? "Active" : "Inactive")].join(" · "));
    main.append(name,meta);
    if (employee.salary_kobo !== null && employee.salary_kobo !== undefined) {
      const salary = el("span","directory-employee-salary",new Intl.NumberFormat("en-NG",{style:"currency",currency:"NGN",maximumFractionDigits:0}).format(Number(employee.salary_kobo)/100));
      main.append(salary);
    }
    const open = el("a","directory-employee-open","View");
    open.href = "employee-profile.html?id="+encodeURIComponent(employee.id)+(archived ? "&archived=1" : "");
    open.setAttribute("aria-label","Open "+(employee.full_name || "employee")+" profile");
    row.append(check,avatar,main,open);
    return row;
  }

  function toggleSelected(id, checked) {
    if (checked) selectedIds.add(id); else selectedIds.delete(id);
    if (active) {
      active.container.classList.toggle("directory-selection-mode",selectedIds.size>0);
      if(selectedIds.size) active.container.querySelectorAll("details").forEach(folder=>{folder.open=true;});
      updateBulkBar();
    }
  }

  function updateBulkBar() {
    if (!active) return;
    const count = active.container.querySelector("[data-selected-count]");
    const bar = active.container.querySelector(".directory-bulk-bar");
    if (count) count.textContent = selectedIds.size+" selected";
    if (bar) {
      bar.hidden = selectedIds.size===0;
      const moveButton=bar.querySelector(".directory-action-primary");
      if(moveButton)moveButton.textContent=selectedIds.size===1?"Move employee":"Move employees";
    }
    active.container.classList.toggle("directory-selection-mode",selectedIds.size>0);
  }

  function departmentGroups(employees, branchId, structure, archived) {
    const allDepartments = (structure.departments || []).filter(d => (d.branch_id || null) === (branchId || null) && d.status !== "inactive");
    const groups = new Map();
    allDepartments.forEach(d => groups.set(d.id,{id:d.id,name:d.name,employees:[]}));
    const unassigned = {id:"__unassigned__",name:"Unassigned department",employees:[]};
    employees.forEach(employee => {
      let group = employee.department_id ? groups.get(employee.department_id) : null;
      if (!group && employee.department) {
        group = [...groups.values()].find(g=>normal(g.name)===normal(employee.department));
        if (!group) {
          const key = "name:"+normal(employee.department);
          if (!groups.has(key)) groups.set(key,{id:key,name:employee.department,employees:[]});
          group = groups.get(key);
        }
      }
      if (group) group.employees.push(employee); else unassigned.employees.push(employee);
    });
    const ordered = [...groups.values()].sort((a,b)=>a.name.localeCompare(b.name));
    if (unassigned.employees.length || ordered.length===0) ordered.push(unassigned);
    return ordered;
  }

  function renderDepartmentFolder(group, archived) {
    const link = el("a","directory-folder");
    const query = new URLSearchParams({departmentId:String(group.id),departmentName:group.name});
    link.href = "employees.html?" + query.toString() + (archived ? "&archived=1" : "");
    link.setAttribute("aria-label","Open " + group.name + " department, " + group.employees.length + " employees");
    const summary = el("span","directory-folder-summary");
    const icon = el("span","directory-folder-icon","▰");
    const info = el("span","directory-folder-info");
    info.append(el("strong","directory-folder-name",group.name),el("span","directory-folder-count",group.employees.length+" employees"));
    summary.append(icon,info,el("span","directory-folder-chevron","›"));
    link.append(summary);
    return link;
  }

  function renderBranchFolder(branch, employees, structure, archived) {
    const section = el("section","directory-branch-folder");
    const heading = el("div","directory-branch-summary");
    const icon = el("span","directory-branch-icon","▦");
    const info = el("span","directory-folder-info");
    info.append(el("strong","directory-folder-name",branch ? branch.name : "Unassigned branch"),
      el("span","directory-folder-count",employees.length+" employees"));
    heading.append(icon,info);
    section.append(heading);
    const body = el("div","directory-branch-body");
    const groups = departmentGroups(employees,branch ? branch.id : null,structure,archived);
    groups.forEach(group=>body.append(renderDepartmentFolder(group,archived)));
    section.append(body);
    return section;
  }

  function makeBulkBar() {
    const bar = el("div","directory-bulk-bar");
    bar.hidden = true;
    const count = el("strong","directory-bulk-count","0 selected");
    const move = el("button","directory-action-primary","Move selected");
    move.type="button";
    move.addEventListener("click",openMoveDialog);
    const clear = el("button","directory-action-secondary","Clear");
    clear.type="button";
    clear.addEventListener("click",()=>{selectedIds.clear();render(active.options);});
    bar.append(count,move,clear);
    bar.querySelector("strong").dataset.selectedCount="";
    return bar;
  }

  function makeManageButton() {
    const button=el("button","directory-manage-button","Manage departments"+(active.options.canManageBranches?" & branches":""));
    button.type="button";
    button.addEventListener("click",openManageDialog);
    return button;
  }

  async function openMoveDialog() {
    if (!active || !selectedIds.size || !active.options.canManageEmployees) return;
    const {options,structure}=active;
    const dialog=el("dialog","directory-dialog");
    const form=el("form","directory-dialog-form");
    form.method="dialog";
    form.append(el("h2","",selectedIds.size===1?"Move employee":"Move employees"));
    form.append(el("p","directory-dialog-hint",selectedIds.size+" selected "+(selectedIds.size===1?"employee":"employees")+". Their employee records and payroll history will remain intact."));
    const fields=el("div","directory-move-fields");
    let branchSelect=null;
    if(options.branchEnabled){
      const branchLabel=el("label","","Destination branch");
      branchSelect=el("select","directory-dialog-control");
      branchSelect.append(new Option("Keep each employee’s current branch","__keep__"));
      branchSelect.append(new Option("Unassigned branch",""));
      branchSelect.value="__keep__";
      (structure.branches||[]).filter(b=>b.status==="active"&&!b.archived_at).forEach(b=>branchSelect.add(new Option(b.name,b.id)));
      branchLabel.append(branchSelect);fields.append(branchLabel);
    }
    const keepDepartmentLabel=el("label","directory-keep-current");
    const keepDepartment=el("input","");
    keepDepartment.type="checkbox";keepDepartment.checked=true;
    keepDepartmentLabel.append(keepDepartment,document.createTextNode(" Preserve each employee’s current department"));
    fields.append(keepDepartmentLabel);
    const deptLabel=el("label","","Destination department");
    const deptInput=el("input","directory-dialog-control");
    deptInput.type="text";deptInput.maxLength=120;
    deptInput.placeholder="Choose an existing department or type a new name";
    deptInput.disabled=true;
    const datalist=el("datalist","");
    datalist.id="directory-departments-"+Math.random().toString(36).slice(2);
    deptInput.setAttribute("list",datalist.id);
    deptLabel.append(deptInput);
    fields.append(deptLabel,datalist);
    const deptHelp=el("p","directory-dialog-hint","Leave the department name blank to move employees into Unassigned. Creating a new department, including a missing department folder at a destination branch, requires Manage departments permission.");
    fields.append(deptHelp);
    keepDepartment.addEventListener("change",()=>{deptInput.disabled=keepDepartment.checked;});
    function refreshDepartmentSuggestions(){
      datalist.replaceChildren();
      const destination=branchSelect?.value;
      const suggestions=(structure.departments||[]).filter(dept=>{
        if(destination==="__keep__"||!branchSelect)return true;
        return (dept.branch_id||null)===(destination||null);
      });
      suggestions.forEach(dept=>datalist.append(new Option(dept.name,dept.name)));
    }
    branchSelect?.addEventListener("change",refreshDepartmentSuggestions);
    refreshDepartmentSuggestions();
    const review=el("div","directory-move-review");
    review.hidden=true;
    const reviewSummary=el("p","directory-dialog-hint","");
    const reviewDetails=el("p","directory-dialog-hint","");
    review.append(reviewSummary,reviewDetails);
    const error=el("p","directory-dialog-error","");
    const actions=el("div","directory-dialog-actions");
    const cancel=el("button","directory-action-secondary","Cancel");
    cancel.type="button";cancel.addEventListener("click",()=>dialog.close());
    const back=el("button","directory-action-secondary","Edit move");
    back.type="button";back.hidden=true;
    const submit=el("button","directory-action-primary","Review move");
    submit.type="submit";
    let reviewed=false;
    back.addEventListener("click",()=>{
      reviewed=false;fields.hidden=false;review.hidden=true;back.hidden=true;
      submit.textContent="Review move";error.textContent="";
    });
    actions.append(cancel,back,submit);
    form.append(fields,review,error,actions);
    dialog.append(form);document.body.append(dialog);
    dialog.addEventListener("close",()=>dialog.remove());
    form.addEventListener("submit",async event=>{
      event.preventDefault();
      if(!reviewed){
        const departmentName=deptInput.value.trim();
        if(!keepDepartment.checked&&departmentName.length>120){
          error.textContent="Department names must be 120 characters or fewer.";return;
        }
        const destinationBranch=branchSelect
          ? (branchSelect.value==="__keep__"?"each employee’s current branch":(branchSelect.selectedOptions[0]?.textContent||"Unassigned branch"))
          : "the current branch";
        reviewSummary.textContent=selectedIds.size+" "+(selectedIds.size===1?"employee":"employees")+" will move to "+destinationBranch+".";
        reviewDetails.textContent=keepDepartment.checked
          ? "Each employee will keep their current department. If a department folder is missing at the destination branch, YEMZY PAY will create it automatically when your role has the required permission."
          : "All selected employees will be assigned to "+(departmentName||"Unassigned department")+". A new department folder will be created if needed and your role permits it.";
        fields.hidden=true;review.hidden=false;back.hidden=false;
        submit.textContent="Confirm move";reviewed=true;return;
      }
      submit.disabled=true;back.disabled=true;cancel.disabled=true;
      error.textContent="Moving employees…";
      try{
        const {data,error:rpcError}=await options.supabase.rpc("move_employees_to_group",{
          p_business_id:options.business.business_id,
          p_employee_ids:[...selectedIds],
          p_department_name:keepDepartment.checked?null:(deptInput.value.trim()||null),
          p_branch_id:branchSelect?.value==="__keep__"?null:(branchSelect?.value||null),
          p_keep_current_branch:!branchSelect||branchSelect.value==="__keep__",
          p_keep_current_department:keepDepartment.checked
        });
        if(rpcError)throw rpcError;
        selectedIds.clear();cachedBusinessId=null;cachedStructure=null;dialog.close();
        const movedCount=Number(data?.moved_count)||0;
        options.onToast?.(movedCount+" "+(movedCount===1?"employee":"employees")+" moved successfully.");
        await options.onRefresh?.();
      }catch(e){
        error.textContent=e.message||"Could not move the selected employees.";
        submit.disabled=false;back.disabled=false;cancel.disabled=false;
      }
    });
    dialog.showModal();
  }

  function openDepartmentDeleteDialog(dept, parentDialog) {
    if(!active?.options.canManageDepartments || !dept?.id) return;
    const {options}=active;
    const assignedCount=(options.employees||[]).filter(employee=>employee.department_id===dept.id).length;
    const dialog=el("dialog","directory-dialog");
    const form=el("div","directory-dialog-form");
    form.append(el("h2","","Delete department"));
    form.append(el("p","directory-dialog-hint","What would you like to do with “"+dept.name+"”?"));
    const archiveInfo=el("p","directory-dialog-hint","Archive: hides this folder from the active directory. Employees currently in it will be moved to Unassigned; their employee profiles and payroll history remain safe. You can restore the folder later from Employees → Manage departments → Archived departments.");
    const permanentInfo=el("p","directory-dialog-hint",assignedCount
      ? "Permanent deletion is unavailable while "+assignedCount+" employee(s) are assigned. Move them to another department or Unassigned first, or archive this folder."
      : "Permanently delete: removes this empty department folder. This cannot be undone.");
    const actions=el("div","directory-dialog-actions");
    const cancel=el("button","directory-action-secondary","Cancel");
    cancel.type="button";cancel.addEventListener("click",()=>dialog.close());
    const archive=el("button","directory-action-secondary","Archive department");
    archive.type="button";
    archive.addEventListener("click",async()=>{
      if(!window.confirm("Archive “"+dept.name+"”? Employees assigned to it will be moved to Unassigned. You can restore the folder later from Employees → Manage departments → Archived departments."))return;
      archive.disabled=true;permanent.disabled=true;error.textContent="Archiving department…";
      try{
        const {error:rpcError}=await options.supabase.rpc("archive_business_department",{p_business_id:options.business.business_id,p_department_id:dept.id});
        if(rpcError)throw rpcError;
        dialog.close();parentDialog?.close();cachedBusinessId=null;cachedStructure=null;
        options.onToast?.("Department archived. Find it under Employees → Manage departments → Archived departments.");
        await options.onRefresh?.();
      }catch(e){error.textContent=e.message||"Could not archive department.";archive.disabled=false;permanent.disabled=assignedCount>0;}
    });
    const permanent=el("button","directory-action-danger","Permanently delete");
    permanent.type="button";permanent.disabled=assignedCount>0;
    permanent.addEventListener("click",async()=>{
      if(assignedCount>0)return;
      if(!window.confirm("Permanently delete “"+dept.name+"”? This cannot be undone."))return;
      archive.disabled=true;permanent.disabled=true;error.textContent="Deleting department…";
      try{
        const {error:rpcError}=await options.supabase.rpc("permanently_delete_business_department",{p_business_id:options.business.business_id,p_department_id:dept.id});
        if(rpcError)throw rpcError;
        dialog.close();parentDialog?.close();cachedBusinessId=null;cachedStructure=null;
        options.onToast?.("Department permanently deleted.");
        await options.onRefresh?.();
      }catch(e){error.textContent=e.message||"Could not permanently delete department.";archive.disabled=false;permanent.disabled=false;}
    });
    const error=el("p","directory-dialog-error","");
    actions.append(cancel,archive,permanent);
    form.append(archiveInfo,permanentInfo,error,actions);
    dialog.append(form);document.body.append(dialog);
    dialog.addEventListener("close",()=>dialog.remove());
    dialog.showModal();
  }

  async function openManageDialog() {
    if (!active) return;
    const {options}=active;
    const dialog=el("dialog","directory-dialog directory-manage-dialog");
    const form=el("div","directory-dialog-form");
    form.append(el("h2","","Manage business structure"));
    form.append(el("p","directory-dialog-hint","Create, rename or archive the departments and branches used by employee registration."));
    const branchEnabled=options.branchEnabled;
    if(branchEnabled && options.canManageBranches){
      const branchSection=el("section","directory-manage-section");
      branchSection.append(el("h3","","Branches"));
      const branchInput=el("input","directory-dialog-control");branchInput.placeholder="New branch name";branchInput.maxLength=120;
      const addBranch=el("button","directory-action-primary","Create branch");addBranch.type="button";
      addBranch.addEventListener("click",async()=>{
        if(!branchInput.value.trim())return;
        addBranch.disabled=true;
        try{const {error}=await options.supabase.rpc("create_business_branch",{p_business_id:options.business.business_id,p_name:branchInput.value.trim(),p_branch_code:null,p_email:null,p_phone:null,p_address:null,p_city:null,p_state:null});if(error)throw error;options.onToast?.("Branch created.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();}
        catch(e){options.onToast?.(e.message||"Could not create branch.");addBranch.disabled=false;}
      });
      branchSection.append(branchInput,addBranch);
      (active.structure.branches||[]).filter(b=>!b.archived_at).forEach(branch=>{
        const row=el("div","directory-manage-row");
        row.append(el("span","",branch.name));
        const rename=el("button","directory-action-secondary","Rename");rename.type="button";
        rename.addEventListener("click",async()=>{
          const name=window.prompt("New branch name",branch.name);if(!name||!name.trim())return;
          try{const {error}=await options.supabase.rpc("rename_business_branch",{p_business_id:options.business.business_id,p_branch_id:branch.id,p_name:name.trim(),p_branch_code:branch.branch_code||null,p_email:branch.email||null,p_phone:branch.phone||null,p_address:branch.address||null,p_city:branch.city||null,p_state:branch.state||null});if(error)throw error;options.onToast?.("Branch renamed.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();}
          catch(e){options.onToast?.(e.message||"Could not rename branch.");}
        });
        const archive=el("button","directory-action-danger","Archive");archive.type="button";
        archive.addEventListener("click",async()=>{
          if(!window.confirm("Archive "+branch.name+"? Employees will move to Unassigned branch; their records will remain."))return;
          try{const {error}=await options.supabase.rpc("archive_business_branch",{p_business_id:options.business.business_id,p_branch_id:branch.id});if(error)throw error;options.onToast?.("Branch archived.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();}
          catch(e){options.onToast?.(e.message||"Could not archive branch.");}
        });
        row.append(rename,archive);branchSection.append(row);
      });
      form.append(branchSection);
    }
    if(options.canManageDepartments){
      const departmentSection=el("section","directory-manage-section");
      departmentSection.append(el("h3","","Departments"));
      const deptInput=el("input","directory-dialog-control");deptInput.placeholder="New department name";deptInput.maxLength=120;
      let branchSelect=null;
      if(branchEnabled){
        branchSelect=el("select","directory-dialog-control");
        branchSelect.append(new Option("Choose branch (or leave unassigned)",""));
        (active.structure.branches||[]).filter(b=>b.status==="active"&&!b.archived_at).forEach(b=>branchSelect.add(new Option(b.name,b.id)));
      }
      const addDept=el("button","directory-action-primary","Create department");addDept.type="button";
      addDept.addEventListener("click",async()=>{
        if(!deptInput.value.trim())return;addDept.disabled=true;
        try{const {error}=await options.supabase.rpc("create_business_department",{p_business_id:options.business.business_id,p_name:deptInput.value.trim(),p_branch_id:branchSelect?.value||null,p_description:null});if(error)throw error;options.onToast?.("Department created.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();}
        catch(e){options.onToast?.(e.message||"Could not create department.");addDept.disabled=false;}
      });
      departmentSection.append(deptInput);if(branchSelect)departmentSection.append(branchSelect);departmentSection.append(addDept);
      const activeDepartments=(active.structure.departments||[]).filter(d=>d.status==="active");
      activeDepartments.forEach(dept=>{
        const row=el("div","directory-manage-row");
        row.append(el("span","",dept.name+(dept.branch_id?" · branch-specific":"")));
        const rename=el("button","directory-action-secondary","Rename");rename.type="button";
        rename.addEventListener("click",async()=>{
          const name=window.prompt("New department name",dept.name);if(!name||!name.trim())return;
          try{const {error}=await options.supabase.rpc("rename_business_department",{p_business_id:options.business.business_id,p_department_id:dept.id,p_name:name.trim(),p_description:dept.description||null});if(error)throw error;options.onToast?.("Department renamed.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();}
          catch(e){options.onToast?.(e.message||"Could not rename department.");}
        });
        const remove=el("button","directory-action-danger","Delete");remove.type="button";
        remove.addEventListener("click",()=>openDepartmentDeleteDialog(dept,dialog));
        row.append(rename,remove);departmentSection.append(row);
      });
      const archivedDepartments=(active.structure.departments||[]).filter(d=>d.status==="inactive");
      const archivedSection=el("section","directory-manage-section");
      archivedSection.append(el("h3","","Archived departments"));
      archivedSection.append(el("p","directory-dialog-hint","Archived folders are kept here. Restore one to make it available again in the employee directory."));
      if(!archivedDepartments.length){
        archivedSection.append(el("p","directory-dialog-hint","No archived departments."));
      }else{
        archivedDepartments.forEach(dept=>{
          const row=el("div","directory-manage-row");
          row.append(el("span","",dept.name+(dept.branch_id?" · branch-specific":"")));
          const restore=el("button","directory-action-secondary","Restore");restore.type="button";
          restore.addEventListener("click",async()=>{
            restore.disabled=true;
            try{
              const {error}=await options.supabase.rpc("restore_business_department",{p_business_id:options.business.business_id,p_department_id:dept.id});
              if(error)throw error;
              options.onToast?.("Department restored.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();
            }catch(e){options.onToast?.(e.message||"Could not restore department.");restore.disabled=false;}
          });
          const remove=el("button","directory-action-danger","Delete permanently");remove.type="button";
          remove.addEventListener("click",async()=>{
            if(!window.confirm("Permanently delete archived department “"+dept.name+"”? This cannot be undone."))return;
            remove.disabled=true;
            try{
              const {error}=await options.supabase.rpc("permanently_delete_business_department",{p_business_id:options.business.business_id,p_department_id:dept.id});
              if(error)throw error;
              options.onToast?.("Archived department permanently deleted.");cachedBusinessId=null;cachedStructure=null;dialog.close();await options.onRefresh?.();
            }catch(e){options.onToast?.(e.message||"Could not permanently delete department.");remove.disabled=false;}
          });
          row.append(restore,remove);archivedSection.append(row);
        });
      }
      departmentSection.append(archivedSection);
      form.append(departmentSection);
    }
    const close=el("button","directory-action-secondary","Close");close.type="button";close.addEventListener("click",()=>dialog.close());
    form.append(close);dialog.append(form);document.body.append(dialog);dialog.addEventListener("close",()=>dialog.remove());dialog.showModal();
  }

  async function render(options) {
    if(active && active.options.business?.business_id!==options.business?.business_id) {
      selectedIds.clear();cachedBusinessId=null;cachedStructure=null;cachedPermissionKeys=new Set();
    }
    active={options,container:options.container,structure:{branches:[],departments:[]}};
    const sequence=++renderSequence;
    const container=options.container;
    container.classList.add("directory-mode");
    container.replaceChildren(el("div","directory-loading","Loading department folders…"));
    if(cachedBusinessId!==options.business.business_id||!cachedStructure){
      const {data,error}=await options.supabase.rpc("get_business_structure",{p_business_id:options.business.business_id});
      if(sequence!==renderSequence)return;
      if(error){container.replaceChildren(el("div","directory-error",error.message||"Could not load the business structure."));return;}
      const perms=await options.supabase.rpc("get_my_business_permissions",{p_business_id:options.business.business_id});
      if(sequence!==renderSequence)return;
      cachedBusinessId=options.business.business_id;
      cachedStructure=data||{branches:[],departments:[]};
      cachedPermissionKeys=new Set((perms.data||[]).map(x=>x.permission_key));
    }
    active.structure=cachedStructure;
    const keys=cachedPermissionKeys;
    options.canManageDepartments=options.business.member_role==="owner"||keys.has("departments.manage");
    options.canManageBranches=options.business.member_role==="owner"||keys.has("branches.manage");
    options.canManageEmployees=options.business.member_role==="owner"||keys.has("employees.manage");
    container.replaceChildren();
    const params = new URLSearchParams(window.location.search);
    const departmentId = params.get("departmentId");
    if (departmentId) {
      document.body.classList.add("department-page-mode");
      const departmentName = params.get("departmentName") || "Department";
      const header = el("div","directory-page-header");
      const back = el("a","directory-action-secondary","← All departments");
      back.href = "employees.html";
      const title = el("h2","directory-page-title",departmentName);
      const matching = options.employees.filter(employee =>
        departmentId === "__unassigned__"
          ? (!employee.department_id && !employee.department)
          : (String(employee.department_id || "") === departmentId ||
             (departmentId.startsWith("name:") && normal(employee.department) === normal(departmentName)) ||
             (!employee.department_id && normal(employee.department) === normal(departmentName)))
      );
      header.append(back,title,el("p","directory-page-count",matching.length+" employees"));
      container.append(header);
      if(options.canManageEmployees && !options.archived) container.append(makeBulkBar());
      if(!matching.length) container.append(el("div","directory-empty","No employees in this department yet."));
      matching.sort((a,b)=>String(a.full_name||"").localeCompare(String(b.full_name||"")));
      matching.forEach(employee=>container.append(employeeRow(employee,options.archived)));
      updateBulkBar();
      bindLongPress(container);
      return;
    }
    document.body.classList.remove("department-page-mode");
    const toolbar=el("div","directory-toolbar");
    const intro=el("div","directory-toolbar-intro");
    intro.append(el("strong","",options.branchEnabled?"Branches and departments":"Departments"),
      el("span","",options.archived?"Archived employee records":"Employees are automatically organised into folders."));
    toolbar.append(intro);
    if(options.canManageDepartments || (options.branchEnabled&&options.canManageBranches)) toolbar.append(makeManageButton());
    container.append(toolbar);
    if(options.canManageEmployees && !options.archived) container.append(makeBulkBar());
    if(options.branchEnabled){
      const branches=(active.structure.branches||[]).filter(b=>b.status==="active"&&!b.archived_at);
      const byBranch=new Map(branches.map(b=>[b.id,[]]));
      const unassigned=[];
      options.employees.forEach(employee=>{
        if(employee.primary_branch_id && byBranch.has(employee.primary_branch_id))byBranch.get(employee.primary_branch_id).push(employee);
        else unassigned.push(employee);
      });
      branches.forEach(branch=>container.append(renderBranchFolder(branch,byBranch.get(branch.id)||[],active.structure,options.archived)));
      if(unassigned.length || branches.length===0) container.append(renderBranchFolder(null,unassigned,active.structure,options.archived));
    }else{
      departmentGroups(options.employees,null,active.structure,options.archived).forEach(group=>container.append(renderDepartmentFolder(group,options.archived)));
    }
    if(!options.employees.length) container.append(el("div","directory-empty","No employees match this view yet."));
    if(selectedIds.size && !options.canManageEmployees)selectedIds.clear();
    updateBulkBar();
    bindLongPress(container);
  }

  function bindLongPress(container) {
    let holdTimer=null,held=false;
    container.querySelectorAll(".directory-employee-row").forEach(row=>{
      row.addEventListener("pointerdown",event=>{
        if(event.target.closest("input,a,button"))return;
        held=false;
        holdTimer=setTimeout(()=>{
          held=true;
          const id=row.dataset.employeeId;
          if(id)toggleSelected(id,!selectedIds.has(id));
        },480);
      });
      ["pointerup","pointerleave","pointercancel"].forEach(name=>row.addEventListener(name,()=>{if(holdTimer)clearTimeout(holdTimer);holdTimer=null;}));
      row.addEventListener("contextmenu",event=>{event.preventDefault();if(!held){held=true;toggleSelected(row.dataset.employeeId,!selectedIds.has(row.dataset.employeeId));}});
      row.addEventListener("click",event=>{
        if(event.target.closest("input,a,button"))return;
        if(held){event.preventDefault();held=false;return;}
        if(selectedIds.size){event.preventDefault();toggleSelected(row.dataset.employeeId,!selectedIds.has(row.dataset.employeeId));}
        else window.location.href="employee-profile.html?id="+encodeURIComponent(row.dataset.employeeId);
      });
    });
  }

  window.YemzyEmployeeDirectory={render,clearSelection:()=>{selectedIds.clear();},invalidate:()=>{cachedBusinessId=null;cachedStructure=null;cachedPermissionKeys=new Set();}};
})();