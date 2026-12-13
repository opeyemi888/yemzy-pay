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
  const submitButton = document.getElementById("setupButton");
  const messageBox = document.getElementById("setupMessage");
  const setupHeading = document.getElementById("setupHeading");
  const backToDashboard = document.getElementById("backToDashboard");
  const ownerNameGroup = document.getElementById("ownerNameGroup");
  const isAddMode = new URLSearchParams(window.location.search).get("mode") === "add";
  const SELECTED_BUSINESS_KEY = "yemzy_pay_selected_business_id";

  if (
    !auth ||
    !form ||
    !fullNameInput ||
    !businessNameInput ||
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

  const originalButtonText = submitButton.textContent;

  function showMessage(message, type = "info") {
    messageBox.textContent = message;
    messageBox.className = `message ${type}`;
    messageBox.style.display = "block";
  }

  function setSaving(saving) {
    isSaving = saving;
    submitButton.disabled = saving || !isSetupReady;
    submitButton.textContent = saving
      ? "Creating business..."
      : originalButtonText;
  }

  function goToDashboard() {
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

  async function initializeSetup() {
    try {
      submitButton.disabled = true;

      const session = await auth.requireAuth();

      if (!session || !session.user) {
        return;
      }

      currentUser = session.user;

      showMessage("Checking your account...", "info");

      const businesses = await getMyBusinesses();

      if (!isAddMode && businesses.length > 0) {
        goToDashboard();
        return;
      }

      if (isAddMode) {
        if (businesses.length === 0) {
          goToDashboard();
          return;
        }
        setupHeading.textContent = "Add another business";
        backToDashboard.hidden = false;
        backToDashboard.style.display = "inline-block";
        ownerNameGroup.hidden = true;
        fullNameInput.required = false;
        showMessage(
          `You already have ${businesses.length} business(es). This will create a new, separate workspace.`,
          "info"
        );
      }

      isSetupReady = true;
      submitButton.disabled = false;

      messageBox.style.display = "none";

      // Only collect and pre-fill the profile name during first setup.
      if (!isAddMode) {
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
        "We couldn't verify your account setup. Please refresh the page and try again.",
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

    if ((!isAddMode && !fullName) || !businessName) {
      showMessage(
        isAddMode
          ? "Please enter your business name."
          : "Please enter your full name and business name.",
        "error"
      );
      return;
    }

    setSaving(true);
    showMessage("Checking your account before creating your business...", "info");

    try {
      // Recheck to prevent duplicate business creation.
      const existingBusinesses = await getMyBusinesses();

      if (!isAddMode && existingBusinesses.length > 0) {
        goToDashboard();
        return;
      }
      if (isAddMode && existingBusinesses.length === 0) {
        goToDashboard();
        return;
      }

      showMessage("Creating your business securely...", "info");

      const { data: businessId, error: createError } =
        await supabase.rpc("create_business_with_owner", {
          p_name: businessName,
          p_email: null,
          p_phone: null,
          p_address: null,
          p_city: null,
          p_state: null,
          p_industry: null,
          p_company_size: null
        });

      if (createError) {
        console.error("YEMZY PAY: Business creation failed.", createError);

        showMessage(
          "We couldn't create your business. Please try again.",
          "error"
        );

        setSaving(false);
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

      showMessage("Verifying your new business...", "info");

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
      if (!isAddMode) {
        const { error: profileError } = await supabase
          .from("profiles")
          .update({ full_name: fullName })
          .eq("id", currentUser.id);

        if (profileError) {
          console.error(
            "YEMZY PAY: Business created, but profile name update failed.",
            profileError
          );
        }
      }

      // Persist selection only after UUID and owner-membership verification.
      localStorage.setItem(SELECTED_BUSINESS_KEY, businessId);

      showMessage(
        "Your business setup is complete. Redirecting...",
        "success"
      );

      goToDashboard();

    } catch (error) {
      console.error("YEMZY PAY: Setup submission failed.", error);

      if (creationAttempted) {
        showMessage(
          "Your business may already have been created, but verification could not finish. Please refresh the page before trying again.",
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

  initializeSetup();
})();
