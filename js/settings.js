(function () {
  "use strict";
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";
  const search = document.getElementById("settingsSearch");
  const sections = Array.from(document.querySelectorAll(".settings-section"));
  const features = Array.from(document.querySelectorAll(".settings-feature"));
  const infoForm = document.getElementById("businessInfoForm");
  const infoMessage = document.getElementById("businessInfoMessage");
  const infoState = document.getElementById("businessInfoState");
  const saveButton = document.getElementById("saveBusinessInfo");
  const verifyMessage = document.getElementById("businessVerificationMessage");
  const verifyState = document.getElementById("businessVerificationState");
  const verifyButton = document.getElementById("submitBusinessVerification");
  const fields = {
    name: document.getElementById("settingBusinessName"),
    email: document.getElementById("settingBusinessEmail"),
    phone: document.getElementById("settingBusinessPhone"),
    address: document.getElementById("settingBusinessAddress"),
    city: document.getElementById("settingBusinessCity"),
    state: document.getElementById("settingBusinessState"),
    industry: document.getElementById("settingBusinessIndustry"),
    company_size: document.getElementById("settingBusinessSize")
  };
  let supabase = null;
  let activeBusiness = null;
  let activeBusinessId = null;
  let isOwner = false;
  let saving = false;
  let activePlanCode = "free";
  let currentLogoPath = null;
  let uploadingLogo = false;

  function showMessage(target, heading, message, type) {
    if (!target) return;
    target.classList.toggle("message-error", type === "error");
    target.classList.toggle("message-success", type === "success");
    target.innerHTML = "";
    const strong = document.createElement("strong");
    const paragraph = document.createElement("p");
    strong.textContent = heading;
    paragraph.textContent = message;
    target.append(strong, paragraph);
  }

  function setState(target, value, danger) {
    if (!target) return;
    target.textContent = value;
    target.classList.toggle("danger-state", Boolean(danger));
  }

  function currentSelectedId(userId, businesses) {
    const userKey = `${SELECTED_BUSINESS_KEY}:${userId}`;
    const stored = localStorage.getItem(userKey) || localStorage.getItem(SELECTED_BUSINESS_KEY);
    const selected = businesses.find(item => item.business_id === stored) || businesses[0];
    return selected || null;
  }

  function fillBusinessForm(data) {
    Object.entries(fields).forEach(([key, input]) => {
      if (input) input.value = data[key] == null ? "" : String(data[key]);
    });
  }

  function setFormEnabled(enabled) {
    Object.values(fields).forEach(input => { if (input) input.disabled = !enabled; });
    if (saveButton) saveButton.disabled = !enabled;
  }

  function verificationLabel(status) {
    const labels = { unverified: "Not verified", pending: "Under review", verified: "Verified", rejected: "Rejected" };
    return labels[status] || "Status unavailable";
  }

  function renderVerification(status) {
    const label = verificationLabel(status);
    setState(verifyState, label, status === "rejected");
    if (status === "verified") {
      showMessage(verifyMessage, "Business verified", "Your business is verified. No further submission is needed right now.", "success");
      verifyButton.disabled = true;
      verifyButton.textContent = "Business verified";
    } else if (status === "pending") {
      showMessage(verifyMessage, "Verification submitted", "Your business is awaiting review. You do not need to submit it again.", "info");
      verifyButton.disabled = true;
      verifyButton.textContent = "Awaiting review";
    } else if (status === "rejected") {
      showMessage(verifyMessage, "Verification requires attention", "Your previous submission was not approved. Review your business details before submitting again.", "error");
      verifyButton.disabled = false;
      verifyButton.textContent = "Resubmit for verification";
    } else if (status === "unverified") {
      showMessage(verifyMessage, "Not yet verified", "Your business has not been submitted for verification.", "info");
      verifyButton.disabled = false;
      verifyButton.textContent = "Submit for verification";
    } else {
      showMessage(verifyMessage, "Status unavailable", "We could not determine the verification status. Refresh the page and try again.", "error");
      verifyButton.disabled = true;
    }
  }


  async function loadSubscriptionSettings() {
    const targets = {
      name: document.getElementById("subscriptionPlanName"),
      status: document.getElementById("subscriptionPlanStatus"),
      employees: document.getElementById("subscriptionEmployeeLimit"),
      seats: document.getElementById("subscriptionSeatLimit"),
      history: document.getElementById("subscriptionHistoryLimit"),
      drafts: document.getElementById("subscriptionDraftMode"),
      message: document.getElementById("subscriptionPlanMessage"),
      state: document.getElementById("subscriptionPlanState")
    };
    if (!targets.name || !activeBusinessId || !supabase) return;
    try {
      const { data, error } = await supabase.rpc("get_business_entitlements", { p_business_id: activeBusinessId });
      if (error) throw error;
      if (!data || !data.plan_code || !data.features) throw new Error("The current subscription details are incomplete.");
      activePlanCode = String(data.plan_code || "free").toLowerCase();
      const features = data.features;
      const employeeLimit = features["workforce.employee_limit"]?.limit;
      const additionalSeatLimit = features["team.user_seats"]?.limit;
      const seatLimit = additionalSeatLimit === null || additionalSeatLimit === undefined
        ? null
        : Number(additionalSeatLimit) + 1;
      const payrollConfig = features["payroll.bulk_workspace"]?.config || {};
      const formatLimit = value => value === null || value === undefined ? "Unlimited" : String(value);
      targets.name.value = data.plan_name || data.plan_code;
      targets.status.value = data.subscription_status || "Unavailable";
      targets.employees.value = formatLimit(employeeLimit);
      targets.seats.value = formatLimit(seatLimit);
      targets.history.value = payrollConfig.payroll_history_months == null ? "Not configured" : payrollConfig.payroll_history_months + " month(s)";
      targets.drafts.value = payrollConfig.draft_mode === "per_employee" ? "Separate draft per employee" : payrollConfig.draft_mode === "combined" ? "One combined draft" : "Not configured";
      setState(targets.state, data.plan_name || data.plan_code);
      showMessage(targets.message, "Subscription loaded", "This is the plan currently assigned to your selected business.", "success");
    } catch (error) {
      console.error("YEMZY PAY subscription settings load failed:", error);
      setState(targets.state, "Unavailable", true);
      showMessage(targets.message, "Subscription unavailable", error && error.message ? error.message : "We couldn't load this business's subscription. Refresh and try again.", "error");
      [targets.name,targets.status,targets.employees,targets.seats,targets.history,targets.drafts].forEach(input => { if(input) input.value = "Unavailable"; });
    }
  }

  function companyInitials(value) {
    return String(value || "Business").trim().split(/\\s+/).slice(0,2).map(part => part.charAt(0).toUpperCase()).join("") || "B";
  }

  function renderCompanyLogo(path) {
    currentLogoPath = path || null;
    const preview = document.getElementById("companyLogoPreview");
    const fallback = document.getElementById("companyLogoFallback");
    const remove = document.getElementById("removeCompanyLogo");
    const name = activeBusiness?.name || fields.name?.value || "Your business";
    const nameNode = document.getElementById("companyLogoBusinessName");
    if (nameNode) nameNode.textContent = name;
    if (fallback) fallback.textContent = companyInitials(name);
    if (preview) {
      if (path) {
        const { data } = supabase.storage.from("yemzy-business-logos").getPublicUrl(path);
        preview.src = data.publicUrl;
        preview.hidden = false;
        if (fallback) fallback.hidden = true;
      } else {
        preview.removeAttribute("src");
        preview.hidden = true;
        if (fallback) fallback.hidden = false;
      }
    }
    if (remove) remove.hidden = !path || activePlanCode === "free";
  }

  async function loadCompanyBranding() {
    const state = document.getElementById("companyBrandingState");
    const controls = document.getElementById("companyBrandingControls");
    const locked = document.getElementById("companyBrandingLocked");
    const note = document.getElementById("companyLogoPlanNote");
    const statusNote = document.getElementById("companyBrandingPlanNote");
    const choose = document.getElementById("chooseCompanyLogo");
    if (!state || !activeBusinessId || !supabase) return;
    try {
      const { data, error } = await supabase.from("business_branding")
        .select("logo_path").eq("business_id", activeBusinessId).maybeSingle();
      if (error) throw error;
      renderCompanyLogo(data?.logo_path || null);
      const canUpload = isOwner && ["starter","professional","business"].includes(activePlanCode);
      if (controls) controls.hidden = !canUpload;
      if (locked) locked.hidden = canUpload;
      if (choose) choose.disabled = !canUpload;
      if (note) note.textContent = activePlanCode === "starter"
        ? "Starter includes basic logo storage in Settings. Dashboard company identity is available on Professional and Business/Enterprise."
        : activePlanCode === "professional" || activePlanCode === "business"
          ? "Your company name and uploaded logo appear together in the dashboard. YEMZY PAY branding remains separate and unchanged."
          : "Company logo upload is available from Starter.";
      if (statusNote) statusNote.textContent = activePlanCode === "starter"
        ? "Basic company logo. This does not replace the YEMZY PAY logo or appear as the dashboard brand."
        : "Your company name remains the official name saved in Business Information. Your uploaded logo never replaces YEMZY PAY's own logo.";
      setState(state, canUpload ? (data?.logo_path ? "Logo saved" : "No logo yet") : "Plan upgrade");
    } catch (error) {
      console.error("YEMZY PAY company branding load failed:", error);
      setState(state, "Unavailable", true);
      showMessage(document.getElementById("companyBrandingMessage"), "Branding unavailable",
        error?.message || "We couldn't load the company logo settings. Please refresh and try again.", "error");
      if (controls) controls.hidden = true;
      if (locked) locked.hidden = false;
    }
  }

  async function uploadCompanyLogo(file) {
    if (!file || uploadingLogo || !isOwner || !activeBusinessId) return;
    if (!["image/jpeg","image/png","image/webp"].includes(file.type)) {
      showMessage(document.getElementById("companyBrandingMessage"), "Unsupported image",
        "Choose a JPG, PNG or WebP image from your gallery.", "error");
      return;
    }
    if (file.size > 2 * 1024 * 1024) {
      showMessage(document.getElementById("companyBrandingMessage"), "Image is too large",
        "Choose an image no larger than 2 MB.", "error");
      return;
    }
    if (!["starter","professional","business"].includes(activePlanCode)) {
      showMessage(document.getElementById("companyBrandingMessage"), "Upgrade required",
        "Company logo upload is available from Starter.", "error");
      return;
    }
    const button = document.getElementById("chooseCompanyLogo");
    const fileInput = document.getElementById("companyLogoFile");
    const state = document.getElementById("companyBrandingState");
    const ext = file.type === "image/jpeg" ? "jpg" : file.type === "image/png" ? "png" : "webp";
    const path = activeBusinessId + "/" + Date.now() + "-" + Math.random().toString(36).slice(2,10) + "." + ext;
    uploadingLogo = true;
    if (button) { button.disabled = true; button.textContent = "Uploading logo…"; }
    setState(state, "Uploading…");
    try {
      const { error: uploadError } = await supabase.storage.from("yemzy-business-logos").upload(path, file, {
        cacheControl: "31536000", upsert: false, contentType: file.type
      });
      if (uploadError) throw uploadError;
      const { error: saveError } = await supabase.from("business_branding").upsert({
        business_id: activeBusinessId, logo_path: path, updated_at: new Date().toISOString()
      }, { onConflict: "business_id" });
      if (saveError) {
        await supabase.storage.from("yemzy-business-logos").remove([path]);
        throw saveError;
      }
      const previousPath = currentLogoPath;
      renderCompanyLogo(path);
      if (previousPath && previousPath !== path) {
        const { error: removeError } = await supabase.storage.from("yemzy-business-logos").remove([previousPath]);
        if (removeError) console.warn("YEMZY PAY: Previous company logo cleanup was unsuccessful.", removeError);
      }
      setState(state, "Logo saved");
      showMessage(document.getElementById("companyBrandingMessage"), "Company logo saved",
        activePlanCode === "starter"
          ? "Your basic company logo is saved. Dashboard company identity is available on Professional and Business/Enterprise."
          : "Your company name and logo are ready to appear together on the dashboard. YEMZY PAY branding remains unchanged.", "success");
    } catch (error) {
      console.error("YEMZY PAY company logo upload failed:", error);
      setState(state, "Upload failed", true);
      showMessage(document.getElementById("companyBrandingMessage"), "Couldn't save company logo",
        error?.message || "Please try another image or check your connection.", "error");
    } finally {
      uploadingLogo = false;
      if (button) { button.disabled = false; button.textContent = "Choose logo from gallery"; }
      if (fileInput) fileInput.value = "";
    }
  }

  async function removeCompanyLogo() {
    if (!currentLogoPath || uploadingLogo || !isOwner || !activeBusinessId) return;
    const button = document.getElementById("removeCompanyLogo");
    if (button) { button.disabled = true; button.textContent = "Removing…"; }
    try {
      const oldPath = currentLogoPath;
      const { error: saveError } = await supabase.from("business_branding")
        .update({ logo_path: null, updated_at: new Date().toISOString() })
        .eq("business_id", activeBusinessId);
      if (saveError) throw saveError;
      renderCompanyLogo(null);
      const { error: removeError } = await supabase.storage.from("yemzy-business-logos").remove([oldPath]);
      if (removeError) console.warn("YEMZY PAY: Logo record cleared but old image cleanup failed.", removeError);
      setState(document.getElementById("companyBrandingState"), "No logo yet");
      showMessage(document.getElementById("companyBrandingMessage"), "Company logo removed",
        "The company logo has been removed. YEMZY PAY's own logo was not changed.", "success");
    } catch (error) {
      console.error("YEMZY PAY company logo removal failed:", error);
      showMessage(document.getElementById("companyBrandingMessage"), "Couldn't remove logo",
        error?.message || "Please try again.", "error");
    } finally {
      if (button) { button.disabled = false; button.textContent = "Remove company logo"; }
    }
  }

  async function loadBusinessSettings() {
    const auth = window.YemzyAuth;
    if (!auth || typeof auth.requireAuth !== "function" || typeof auth.getSupabaseClient !== "function") {
      throw new Error("Your secure session could not be checked. Please sign in again.");
    }
    await auth.requireAuth();
    supabase = auth.getSupabaseClient();
    const { data: userData, error: userError } = await supabase.auth.getUser();
    if (userError || !userData.user) throw new Error("Your session has expired. Please sign in again.");

    const { data: businesses, error: businessError } = await supabase.rpc("get_my_businesses");
    if (businessError || !Array.isArray(businesses)) throw new Error("We couldn't load your businesses. Please refresh and try again.");
    const selected = currentSelectedId(userData.user.id, businesses);
    if (!selected) throw new Error("No business is linked to this account yet.");

    activeBusinessId = selected.business_id;
    isOwner = selected.member_role === "owner";
    await loadSubscriptionSettings();
    const businessSection = document.getElementById("business-section");
    if (businessSection) businessSection.hidden = !isOwner;
    const subscriptionSection = document.getElementById("subscription-section");
    if (!isOwner && subscriptionSection) {
      const manageLink = subscriptionSection.querySelector('a[href^="subscription.html"]');
      if (manageLink) { manageLink.hidden = true; manageLink.style.display = "none"; }
      const summary = subscriptionSection.querySelector(".section-summary-copy small");
      if (summary) summary.textContent = "View the plan available in this business workspace. Billing is managed by the owner.";
      const note = subscriptionSection.querySelector(".detail-note");
      if (note) note.textContent = "This subscription belongs to the selected business workspace. It does not change your personal YEMZY PAY account or subscription. Only the business owner can manage plans and billing.";
    }
    if (!isOwner) return;

    const { data, error } = await supabase.from("businesses")
      .select("id,name,email,phone,address,city,state,industry,company_size,verification_status")
      .eq("id", activeBusinessId)
      .maybeSingle();
    if (error || !data) throw new Error("We couldn't load the selected business profile. Please check your access and try again.");
    activeBusiness = data;
    fillBusinessForm(data);
    setFormEnabled(true);
    setState(infoState, "Connected");
    showMessage(infoMessage, "Business profile loaded", "You are viewing the details for your currently selected business.", "success");
    renderVerification(data.verification_status);
    await loadCompanyBranding();
  }

  if (sections.length) {
    sections.forEach(section => section.addEventListener("toggle", () => {
      if (!section.open) return;
      sections.forEach(other => { if (other !== section) other.open = false; });
    }));
  }
  features.forEach(feature => feature.addEventListener("toggle", () => {
    if (!feature.open) return;
    const parent = feature.closest(".settings-section");
    if (!parent) return;
    parent.open = true;
    parent.querySelectorAll(".settings-feature").forEach(other => { if (other !== feature) other.open = false; });
  }));

  if (search) search.addEventListener("input", () => {
    const query = search.value.trim().toLowerCase();
    sections.forEach(section => {
      const items = Array.from(section.querySelectorAll(".settings-feature"));
      let visible = 0;
      items.forEach(feature => {
        const match = !query || (feature.textContent + " " + (feature.dataset.search || "")).toLowerCase().includes(query);
        feature.hidden = !match;
        if (match) visible++;
      });
      section.hidden = Boolean(query) && visible === 0;
      if (query && visible) section.open = true;
      if (!query) items.forEach(feature => { feature.open = false; });
    });
    if (!query) sections.forEach(section => { section.open = false; });
  });

  if (infoForm) infoForm.addEventListener("submit", async event => {
    event.preventDefault();
    if (!supabase || !activeBusinessId || !isOwner || saving) return;
    const values = Object.fromEntries(Object.entries(fields).map(([key, input]) => [key, input.value.trim()]));
    if (!values.name || !values.phone || !values.address || !values.city || !values.state || !values.industry || !values.company_size) {
      showMessage(infoMessage, "Required details missing", "Complete the business name, phone, address, city, state, industry and company size.", "error");
      return;
    }
    if (values.email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(values.email)) {
      showMessage(infoMessage, "Check the email address", "Enter a valid business email or leave the field empty.", "error");
      return;
    }
    saving = true;
    saveButton.disabled = true;
    saveButton.textContent = "Saving securely…";
    showMessage(infoMessage, "Saving business details", "Your changes are being checked by the secure owner-only database function.", "info");
    try {
      const { data, error } = await supabase.rpc("update_business_registration", {
        p_business_id: activeBusinessId,
        p_name: values.name,
        p_email: values.email || null,
        p_phone: values.phone,
        p_address: values.address,
        p_city: values.city,
        p_state: values.state,
        p_industry: values.industry,
        p_company_size: values.company_size
      });
      if (error) throw error;
      const { data: refreshedBusiness, error: refreshError } = await supabase.from("businesses")
        .select("id,name,email,phone,address,city,state,industry,company_size,verification_status")
        .eq("id", activeBusinessId)
        .maybeSingle();
      if (!refreshError && refreshedBusiness) {
        activeBusiness = refreshedBusiness;
        fillBusinessForm(refreshedBusiness);
        renderVerification(refreshedBusiness.verification_status);
      }
      showMessage(infoMessage, "Changes saved", refreshError
        ? "Your business details were saved. Refresh the page to confirm the latest verification status."
        : "Your business registration details have been updated successfully.", refreshError ? "info" : "success");
      setState(infoState, "Saved");
    } catch (error) {
      console.error("YEMZY PAY business settings save failed:", error);
      showMessage(infoMessage, "Couldn't save changes", error && error.message ? error.message : "Please check your details and try again.", "error");
    } finally {
      saving = false;
      saveButton.disabled = false;
      saveButton.textContent = "Save business details";
    }
  });

  const chooseCompanyLogo = document.getElementById("chooseCompanyLogo");
  const companyLogoFile = document.getElementById("companyLogoFile");
  const removeCompanyLogoButton = document.getElementById("removeCompanyLogo");
  if (chooseCompanyLogo && companyLogoFile) {
    chooseCompanyLogo.addEventListener("click", () => companyLogoFile.click());
    companyLogoFile.addEventListener("change", () => {
      const file = companyLogoFile.files && companyLogoFile.files[0];
      if (file) uploadCompanyLogo(file);
    });
  }
  if (removeCompanyLogoButton) removeCompanyLogoButton.addEventListener("click", removeCompanyLogo);

  if (verifyButton) verifyButton.addEventListener("click", async () => {
    if (!supabase || !activeBusinessId || !isOwner || verifyButton.disabled) return;
    verifyButton.disabled = true;
    verifyButton.textContent = "Submitting…";
    try {
      const { data, error } = await supabase.rpc("submit_business_verification", { p_business_id: activeBusinessId });
      if (error) throw error;
      renderVerification(data || "pending");
    } catch (error) {
      console.error("YEMZY PAY verification submission failed:", error);
      showMessage(verifyMessage, "Submission unsuccessful", error && error.message ? error.message : "Please try again later.", "error");
      verifyButton.disabled = false;
      verifyButton.textContent = "Try again";
    }
  });

  async function init() {
    setFormEnabled(false);
    if (verifyButton) verifyButton.disabled = true;
    try {
      await loadBusinessSettings();
    } catch (error) {
      console.error("YEMZY PAY settings initialisation failed:", error);
      showMessage(infoMessage, "Business details unavailable", error.message || "Please refresh and try again.", "error");
      setState(infoState, "Unavailable", true);
      showMessage(verifyMessage, "Verification unavailable", "We couldn't load the selected business verification status.", "error");
      setState(verifyState, "Unavailable", true);
    }
  }
  init();
})();