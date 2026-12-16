(function () {
  "use strict";
  const status = document.getElementById("invitationStatus");
  const button = document.getElementById("acceptInvitation");
  const token = new URLSearchParams(window.location.search).get("token");
  const KEY = "yemzy_pay_selected_business_id";

  function show(text, type) {
    status.textContent = text;
    status.className = "invitation-status" + (type ? " " + type : "");
  }

  async function init() {
    if (!token || !/^[a-f0-9]{64}$/i.test(token)) {
      show("This invitation link is missing a valid token. Ask the business owner for a new invitation.", "error");
      button.disabled = true;
      return;
    }
    try {
      const auth = window.YemzyAuth;
      const session = await auth.requireAuth();
      if (!session) return;
      show("Invitation is ready. Accept it using the signed-in account whose verified email received this invitation.");
      button.disabled = false;
    } catch (error) {
      show(error.message || "We couldn't verify your sign-in.", "error");
      button.disabled = true;
    }
  }

  button.addEventListener("click", async function () {
    button.disabled = true;
    button.textContent = "Accepting invitation…";
    try {
      const auth = window.YemzyAuth;
      const client = auth.getSupabaseClient();
      const { data, error } = await client.rpc("accept_business_invitation", { p_invitation_token: token });
      if (error) throw error;
      if (!data || data.status !== "accepted" || !data.business_id) {
        throw new Error(data && data.status === "expired" ? "This invitation has expired. Ask the owner to send a new one." : "The invitation could not be accepted.");
      }
      const { data: userData, error: userError } = await client.auth.getUser();
      if (userError || !userData.user) throw new Error("Your session ended. Sign in again.");
      localStorage.setItem(KEY + ":" + userData.user.id, data.business_id);
      localStorage.setItem(KEY, data.business_id);
      show("Invitation accepted. You're now a member of the business. Opening your workspace…", "success");
      window.setTimeout(() => window.location.replace("dashboard.html"), 900);
    } catch (error) {
      show(error.message || "We couldn't accept this invitation.", "error");
      button.disabled = false;
      button.textContent = "Accept invitation";
    }
  });

  init();
})();
