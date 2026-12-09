
"use strict";

// ========================================
// YEMZY PAY - BUSINESS SETUP
// ========================================

// 1. ACCESS SHARED MODULES

const auth = window.YemzyAuth;

const setupForm = document.getElementById("setupForm");
const setupButton = document.getElementById("setupButton");
const messageElement = document.getElementById("setupMessage");

const fullNameInput = document.getElementById("fullName");
const businessNameInput = document.getElementById("businessName");

let supabaseClient = null;
let currentUserId = null;
let isSaving = false;
let isSetupReady = false;


// ========================================
// 2. DISPLAY MESSAGES
// ========================================

function showSetupMessage(message, type) {

  if (auth && typeof auth.showMsg === "function") {
    auth.showMsg(messageElement, message, type);
    return;
  }

  messageElement.textContent = message;
  messageElement.className = "msg msg-" + (type || "error");
  messageElement.setAttribute("role", "alert");

}


// ========================================
// 3. INITIALIZE BUSINESS SETUP
// ========================================

async function initializeSetup() {

  setupButton.disabled = true;
  setupButton.textContent = "Loading...";

  try {

    // Confirm that the shared authentication module exists.

    if (!auth) {
      throw new Error("Authentication module unavailable.");
    }

    // Require an authenticated session.
    // Unauthenticated users are redirected to login.html.

    const session = await auth.requireAuth();

    if (!session) {
      return;
    }

    // Get the shared Supabase client.

    supabaseClient = auth.getSupabaseClient();

    if (!supabaseClient) {
      throw new Error("Supabase client unavailable.");
    }

    // Verify the current user with Supabase Auth.

    const {
      data: { user },
      error: userError
    } = await supabaseClient.auth.getUser();

    if (userError || !user) {
      window.location.replace("login.html");
      return;
    }

    currentUserId = user.id;

    // Load only the profile fields needed by this page.
    // RLS restricts access to the authenticated user's row.

    const {
      data: profile,
      error: profileError
    } = await supabaseClient
      .from("profiles")
      .select("full_name, business_name")
      .eq("id", currentUserId)
      .maybeSingle();

    if (profileError) {
      throw profileError;
    }

    // The signup trigger should already have created this row.
    // Do not attempt a client-side INSERT because the current
    // database permissions do not grant users INSERT access.

    if (!profile) {

      showSetupMessage(
        "Your account profile is not ready yet. Please sign out and sign in again. If the problem continues, contact support.",
        "error"
      );

      setupButton.textContent = "Save and continue";
      return;
    }

    // Populate the form with existing profile information.

    fullNameInput.value = profile.full_name || "";
    businessNameInput.value = profile.business_name || "";

    // Setup is now ready for submission.

    isSetupReady = true;

    setupButton.disabled = false;
    setupButton.textContent = "Save and continue";

  } catch (error) {

    console.error("Business setup initialization failed.");

    showSetupMessage(
      "We could not load your business information. Please refresh the page and try again.",
      "error"
    );

    setupButton.disabled = true;
    setupButton.textContent = "Try again after refreshing";

  }

}


// ========================================
// 4. VALIDATE BUSINESS INFORMATION
// ========================================

function validateSetupDetails(fullName, businessName) {

  if (!fullName || !businessName) {

    showSetupMessage(
      "Please complete both fields before continuing.",
      "error"
    );

    return false;
  }

  if (fullName.length > 100) {

    showSetupMessage(
      "Your full name must not exceed 100 characters.",
      "error"
    );

    return false;
  }

  if (businessName.length > 150) {

    showSetupMessage(
      "Your business name must not exceed 150 characters.",
      "error"
    );

    return false;
  }

  return true;

}


// ========================================
// 5. SAVE BUSINESS INFORMATION
// ========================================

async function saveBusinessInformation(event) {

  event.preventDefault();

  // Prevent unauthorized or duplicate submissions.

  if (!isSetupReady || isSaving || !currentUserId) {
    return;
  }

  const fullName = fullNameInput.value.trim();
  const businessName = businessNameInput.value.trim();

  // Validate submitted information.

  if (!validateSetupDetails(fullName, businessName)) {
    return;
  }

  isSaving = true;

  setupButton.disabled = true;
  setupButton.textContent = "Saving...";

  try {

    // Reconfirm the authenticated user before saving.

    const {
      data: { user },
      error: userError
    } = await supabaseClient.auth.getUser();

    if (userError || !user || user.id !== currentUserId) {

      window.location.replace("login.html");
      return;
    }

    // Update only the two permitted profile columns.
    //
    // Never accept the profile ID from a form field.
    // The ID comes from the verified authenticated user.
    //
    // RLS independently enforces ownership in the database.

    const {
      data: updatedProfile,
      error: updateError
    } = await supabaseClient
      .from("profiles")
      .update({
        full_name: fullName,
        business_name: businessName
      })
      .eq("id", user.id)
      .select("id")
      .maybeSingle();

    if (updateError) {
      throw updateError;
    }

    // An UPDATE that matches no row may return no data
    // without producing a database error.

    if (!updatedProfile) {

      showSetupMessage(
        "We could not find your business profile to update. Please refresh the page or contact support.",
        "error"
      );

      return;
    }

    // Profile information has been saved successfully.

    showSetupMessage(
      "Your business information has been saved successfully. The next setup step will be available soon.",
      "success"
    );

    setupButton.textContent = "Save changes";

  } catch (error) {

    console.error("Business profile update failed.");

    showSetupMessage(
      "We could not save your business information. Please check your connection and try again.",
      "error"
    );

  } finally {

    isSaving = false;
    setupButton.disabled = false;

  }

}


// ========================================
// 6. CONNECT THE FORM
// ========================================

setupForm.addEventListener(
  "submit",
  saveBusinessInformation
);


// ========================================
// 7. START THE SETUP PROCESS
// ========================================

initializeSetup();
