/*
 * YEMZY PAY — BUSINESS SETUP
 * File: js/setup.js
 *
 * Creates the user's first business through the secure
 * create_business_with_owner() RPC.
 *
 * Does not directly insert into businesses or business_members.
 * Does not use profiles.business_name.
 */

(() => {
  "use strict";

  const auth = window.YemzyAuth;

  const form = document.getElementById("setupForm");
  const fullNameInput = document.getElementById("fullName");
  const businessNameInput = document.getElementById("businessName");
  const businessEmailInput = document.getElementById("businessEmail");
  const businessPhoneInput = document.getElementById("businessPhone");
  const businessAddressInput = document.getElementById("businessAddress");
  const businessCityInput = document.getElementById("businessCity");
  const businessStateInput = document.getElementById("businessState");
  const businessIndustryInput = document.getElementById("businessIndustry");
  const companySizeInput = document.getElementById("companySize");
  const skipSetupButton = document.getElementById("skipSetupButton");
  const setupIntro = document.getElementById("setupIntro");
  const submitButton = document.getElementById("setupButton");
  const messageBox = document.getElementById("setupMessage");
  const setupHeading = document.getElementById("setupHeading");
  const backToDashboard = document.getElementById("backToDashboard");
  const ownerNameGroup = document.getElementById("ownerNameGroup");
  const setupMode = new URLSearchParams(window.location.search).get("mode");
  const isAddMode = setupMode === "add";
  const isRegistrationMode = setupMode === "registration";
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";

  if (
    !auth ||
    !form ||
    !fullNameInput ||
    !businessNameInput ||
    !businessEmailInput ||
    !businessPhoneInput ||
    !businessAddressInput ||
    !businessCityInput ||
    !businessStateInput ||
    !businessIndustryInput ||
    !companySizeInput ||
    !skipSetupButton ||
    !submitButton ||
    !messageBox ||
    !setupHeading ||
    !backToDashboard ||
    !ownerNameGroup
  ) {
    console.error("YEMZY PAY: Setup page elements are missing.");
    return;
  }

  const supabase = auth.getSupabaseClient();

  let currentUser = null;
  let isSetupReady = false;
  let isSaving = false;
  let creationAttempted = false;
  let isEditMode = false;
  let editingBusinessId = null;

  let originalButtonText = isAddMode ? "Add Business" : submitButton.textContent;

  function showMessage(message, type = "info") {
    messageBox.textContent = message;
    messageBox.className = `message ${type}`;
    messageBox.style.display = "block";
  }

  function setSaving(saving) {
    isSaving = saving;
    submitButton.disabled = saving || !isSetupReady;
    submitButton.textContent = saving
      ? (isEditMode ? "Saving business details..." : "Creating business...")
      : originalButtonText;
  }

  function persistSelectedBusiness(businessId) {
    if (!businessId || !currentUser) return;
    localStorage.setItem(`${SELECTED_BUSINESS_KEY}:${currentUser.id}`, businessId);
    localStorage.setItem(SELECTED_BUSINESS_KEY, businessId);
    localStorage.setItem("yemzy_pay_last_business_user_id", currentUser.id);
  }

  function goToDashboard() {
    if (typeof auth.markInternalNavigation === "function") auth.markInternalNavigation("dashboard.html");
    if (typeof auth.markInternalNavigation === "function") auth.markInternalNavigation("dashboard.html");
    window.location.replace("dashboard.html");
  }

  async function getMyBusinesses() {
    const { data, error } = await supabase.rpc("get_my_businesses");

    if (error) {
      console.error("YEMZY PAY: Business lookup failed.", error);
      throw new Error("BUSINESS_LOOKUP_FAILED");
    }

    if (!Array.isArray(data)) {
      throw new Error("INVALID_BUSINESS_RESPONSE");
    }

    return data;
  }

  function isDefiniteCreationFailure(error) {
    const status = Number(error?.status);
    const code = String(error?.code || "").toLowerCase();
    const message = String(error?.message || "").toLowerCase();

    // These responses indicate the request was rejected before a
    // successful business-creation transaction could be committed.
    return (
      [400, 401, 403].includes(status) ||
      ["p0001", "23502", "23505", "23514", "42501", "22p02"].includes(code) ||
      message.includes("not authenticated") ||
      message.includes("business name is required")
    );
  }

  function showRecoveryActions({ allowRetry }) {
    const oldActions = document.getElementById("creationRecoveryActions");
    if (oldActions) oldActions.remove();

    const actions = document.createElement("div");
    actions.id = "creationRecoveryActions";
    actions.style.display = "flex";
    actions.style.flexWrap = "wrap";
    actions.style.gap = "10px";
    actions.style.marginTop = "12px";

    const dashboardButton = document.createElement("button");
    dashboardButton.type = "button";
    dashboardButton.textContent = "Go to Dashboard";
    dashboardButton.addEventListener("click", goToDashboard);
    actions.appendChild(dashboardButton);

    if (allowRetry) {
      const retryButton = document.createElement("button");
      retryButton.type = "button";
      retryButton.textContent = "Try Again";
      retryButton.addEventListener("click", () => {
        creationAttempted = false;
        setSaving(false);
        showMessage("You can try creating your business again.", "info");
      });
      actions.appendChild(retryButton);
    }

    messageBox.appendChild(actions);
  }

  async function updateProfileName(fullName) {
    if (isAddMode || isEditMode) return;

    const { error } = await supabase
      .from("profiles")
      .update({ full_name: fullName })
      .eq("id", currentUser.id);

    if (error) {
      console.error(
        "YEMZY PAY: Business created, but profile name update failed.",
        error
      );
    }
  }

  async function recoverAmbiguousCreation({
    businessName,
    existingBusinessIds,
    requestStartedAt,
    fullName
  }) {
    creationAttempted = true;
    showMessage(
      "Connection interrupted. Checking if your business was created — please wait...",
      "info"
    );

    try {
      const businesses = await getMyBusinesses();
      const expectedName = businessName.trim().toLocaleLowerCase();
      const candidates = businesses.filter((business) => {
        if (
          existingBusinessIds.has(business.business_id) ||
          business.member_role !== "owner" ||
          typeof business.business_name !== "string" ||
          business.business_name.trim().toLocaleLowerCase() !== expectedName
        ) {
          return false;
        }

        const createdAt = new Date(business.business_created_at).getTime();
        const ageMs = Date.now() - createdAt;
        const isRecent =
          !Number.isNaN(createdAt) &&
          ageMs >= 0 &&
          ageMs <= 2 * 60 * 1000;

        return isRecent && createdAt >= requestStartedAt - 120000;
      });

      if (candidates.length === 1) {
        const createdBusiness = candidates[0];
        if (!isEditMode) await updateProfileName(fullName);
        persistSelectedBusiness(createdBusiness.business_id);
        showMessage(
          "Your business was created successfully. Redirecting...",
          "success"
        );
        goToDashboard();
        return;
      }

      if (candidates.length > 1) {
        showMessage(
          "We found more than one possible matching business. To avoid selecting the wrong workspace, please check your Dashboard before trying again.",
          "error"
        );
        showRecoveryActions({ allowRetry: false });
        return;
      }

      creationAttempted = false;
      setSaving(false);
      showMessage(
        "We couldn't confirm creation. Check your Dashboard — your business may already exist — before trying again.",
        "error"
      );
      showRecoveryActions({ allowRetry: true });
    } catch (recoveryError) {
      console.error(
        "YEMZY PAY: Business creation recovery check failed.",
        recoveryError
      );
      showMessage(
        "We couldn't confirm whether your business was created. Please check your Dashboard or refresh this page before attempting another creation.",
        "error"
      );
      showRecoveryActions({ allowRetry: false });
    }
  }

  async function initializeSetup() {
    try {
      submitButton.disabled = true;

      const session = await auth.requireAuth();
      if (!session || !session.user) return;
      currentUser = session.user;

      showMessage("Checking your account...", "info");
      const businesses = await getMyBusinesses();

      if (isAddMode) {
        if (businesses.length === 0) {
          goToDashboard();
          return;
        }
        setupHeading.textContent = "Add another business";
        if (setupIntro) setupIntro.textContent = "Create a separate business workspace. Add the details below so each business is properly registered.";
        skipSetupButton.hidden = true;
        submitButton.textContent = "Add Business";
        originalButtonText = "Add Business";
        backToDashboard.hidden = false;
        backToDashboard.style.display = "inline-block";
        ownerNameGroup.hidden = true;
        fullNameInput.required = false;
        showMessage("This will create a new, separate business workspace.", "info");
      } else if (isRegistrationMode && businesses.length > 0) {
        const storedId =
          localStorage.getItem(`${SELECTED_BUSINESS_KEY}:${currentUser.id}`) ||
          localStorage.getItem(SELECTED_BUSINESS_KEY);
        const selected = businesses.find((business) => business.business_id === storedId) || businesses[0];

        if (!selected || selected.member_role !== "owner") {
          goToDashboard();
          return;
        }

        const { data: details, error } = await supabase
          .from("businesses")
          .select("name,email,phone,address,city,state,industry,company_size")
          .eq("id", selected.business_id)
          .maybeSingle();

        if (error || !details) {
          throw new Error("We couldn't load this business registration. Please try again.");
        }

        isEditMode = true;
        editingBusinessId = selected.business_id;
        setupHeading.textContent = "Business Registration";
        if (setupIntro) setupIntro.textContent = "Review and complete the registration details for your selected business. Saving changed details will require the business to be verified again.";
        skipSetupButton.hidden = true;
        submitButton.textContent = "Save Business Registration";
        originalButtonText = "Save Business Registration";
        backToDashboard.hidden = false;
        backToDashboard.style.display = "inline-block";
        ownerNameGroup.hidden = true;
        fullNameInput.required = false;

        businessNameInput.value = details.name || selected.business_name || "";
        businessEmailInput.value = details.email || "";
        businessPhoneInput.value = details.phone || "";
        businessAddressInput.value = details.address || "";
        businessCityInput.value = details.city || "";
        businessStateInput.value = details.state || "";
        businessIndustryInput.value = details.industry || "";
        companySizeInput.value = details.company_size || "";
        showMessage("Business registration details loaded. Complete any missing information and save.", "info");
      } else if (!isAddMode && businesses.length > 0) {
        goToDashboard();
        return;
      }

      if (!isAddMode && !isEditMode) {
        skipSetupButton.hidden = false;
      }

      isSetupReady = true;
      submitButton.disabled = false;
      if (!isEditMode && !isAddMode) messageBox.style.display = "none";

      if (!isAddMode && !isEditMode) {
        const metadataName =
          currentUser.user_metadata?.full_name ||
          currentUser.user_metadata?.name ||
          "";
        if (!fullNameInput.value.trim() && metadataName) {
          fullNameInput.value = metadataName;
        }
      }
    } catch (error) {
      console.error("YEMZY PAY: Setup initialization failed.", error);
      isSetupReady = false;
      submitButton.disabled = true;
      showMessage(
        error.message || "We couldn't verify your account setup. Please refresh the page and try again.",
        "error"
      );
    }
  }

  form.addEventListener("submit", async (event) => {
    event.preventDefault();

    if (!isSetupReady || isSaving || creationAttempted || !currentUser) {
      return;
    }

    const fullName = fullNameInput.value.trim();
    const businessName = businessNameInput.value.trim();
    const businessEmail = businessEmailInput.value.trim();
    const businessPhone = businessPhoneInput.value.trim();
    const businessAddress = businessAddressInput.value.trim();
    const businessCity = businessCityInput.value.trim();
    const businessState = businessStateInput.value.trim();
    const businessIndustry = businessIndustryInput.value;
    const companySize = companySizeInput.value;

    const invalidEmail = businessEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(businessEmail);
    if ((!isAddMode && !isEditMode && !fullName) || !businessName || !businessPhone || !businessAddress || !businessCity || !businessState || !businessIndustry || !companySize || invalidEmail) {
      showMessage(
        isAddMode
          ? "Please complete all required business details. Business email is optional."
          : (isEditMode ? "Please complete all required business details. Business email is optional." : "Please complete your name and all required business details. Business email is optional."),
        "error"
      );
      return;
    }

    setSaving(true);
    showMessage(isEditMode ? "Checking your business registration..." : "Checking your account before creating your business...", "info");

    try {
      // Recheck to prevent duplicate business creation.
      const existingBusinesses = await getMyBusinesses();

      if (!isAddMode && !isEditMode && existingBusinesses.length > 0) {
        goToDashboard();
        return;
      }
      if (isAddMode && existingBusinesses.length === 0) {
        goToDashboard();
        return;
      }
      if (isEditMode && !existingBusinesses.some((business) => business.business_id === editingBusinessId && business.member_role === "owner")) {
        throw new Error("You must be the business owner to update registration details.");
      }

      showMessage(isEditMode ? "Saving your business registration securely..." : "Creating your business securely...", "info");
      const existingBusinessIds = new Set(
        existingBusinesses.map((business) => business.business_id)
      );
      const requestStartedAt = Date.now();

      const rpcArgs = {
        p_name: businessName,
        p_email: businessEmail || null,
        p_phone: businessPhone,
        p_address: businessAddress,
        p_city: businessCity,
        p_state: businessState,
        p_industry: businessIndustry,
        p_company_size: companySize
      };

      const { data: businessId, error: createError } = isEditMode
        ? await supabase.rpc("update_business_registration", {
            p_business_id: editingBusinessId,
            ...rpcArgs
          })
        : await supabase.rpc("create_business_with_owner", rpcArgs);

      if (createError) {
        console.error("YEMZY PAY: Business creation failed.", createError);

        if (isEditMode || isDefiniteCreationFailure(createError)) {
          showMessage(
            isEditMode
              ? "We couldn't update your business registration. Please check the details and try again."
              : "We couldn't create your business. Please check the details and try again.",
            "error"
          );
          setSaving(false);
          return;
        }

        await recoverAmbiguousCreation({
          businessName,
          existingBusinessIds,
          requestStartedAt,
          fullName
        });
        return;
      }

      // The RPC succeeded. Never call it again automatically.
      creationAttempted = true;

      const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
      if (typeof businessId !== "string" || !uuidPattern.test(businessId)) {
        showMessage(
          "Your business may have been created, but we couldn't confirm it. Please refresh the page before trying again.",
          "error"
        );
        return;
      }

      showMessage(isEditMode ? "Confirming your updated registration..." : "Verifying your new business...", "info");

      // Confirm that the returned UUID belongs to this user.
      const businesses = await getMyBusinesses();

      const createdBusiness = businesses.find(
        (business) => business.business_id === businessId
      );

      if (!createdBusiness || createdBusiness.member_role !== "owner") {
        showMessage(
          "Your business was created, but we couldn't verify it yet. Please refresh the page. Do not submit the form again.",
          "error"
        );
        return;
      }

      // Preserve the existing profile name when adding another business.
      await updateProfileName(fullName);

      // Persist selection only after UUID and owner-membership verification.
      persistSelectedBusiness(businessId);
      try {
        await supabase.auth.updateUser({ data: { business_setup_status: "completed" } });
        localStorage.removeItem("yemzy_pay_business_setup_skipped:" + currentUser.id);
      } catch (metadataError) {
        console.warn("YEMZY PAY: Business setup status could not be synced.", metadataError);
      }

      showMessage(
        isEditMode
          ? "Your business registration has been updated. If details changed, verification will be required again. Redirecting..."
          : "Your business setup is complete. Redirecting...",
        "success"
      );

      goToDashboard();

    } catch (error) {
      console.error("YEMZY PAY: Setup submission failed.", error);

      if (creationAttempted) {
        showMessage(
          isEditMode
            ? "Your registration may have been updated, but we couldn't confirm it. Please refresh before trying again."
            : "Your business may already have been created, but verification could not finish. Please refresh the page before trying again.",
          "error"
        );
      } else {
        showMessage(
          "Something went wrong. Please try again.",
          "error"
        );

        setSaving(false);
      }
    }
  });

  skipSetupButton.addEventListener("click", async () => {
    if (isAddMode || isEditMode || !isSetupReady || isSaving) return;
    skipSetupButton.disabled = true;
    skipSetupButton.textContent = "Skipping...";
    try {
      localStorage.setItem("yemzy_pay_business_setup_skipped:" + currentUser.id, "1");
      const { error } = await supabase.auth.updateUser({
        data: { business_setup_status: "skipped" }
      });
      if (error) console.warn("YEMZY PAY: Could not sync skipped setup preference.", error);
    } catch (error) {
      console.warn("YEMZY PAY: Skipped setup preference could not be saved.", error);
    }
    window.location.replace("dashboard.html");
  });

  initializeSetup();
})();
