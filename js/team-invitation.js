(function () {
  "use strict";

  const status = document.getElementById("invitationStatus");
  const details = document.getElementById("invitationDetails");
  const button = document.getElementById("acceptInvitation");
  const switchAccount = document.getElementById("switchInvitationAccount");
  const token = new URLSearchParams(window.location.search).get("token");
  const KEY = "yemzy_pay_selected_business_id";
  let invitation = null;

  function show(text, type) {
    status.textContent = text;
    status.className = "invitation-status" + (type ? " " + type : "");
  }

  function showDetails(data) {
    details.replaceChildren();
    const rows = [
      ["Business", data.business_name],
      ["Invited by", data.inviter_name],
      ["Invited email", data.invited_email],
      ["Full name", data.full_name || "Not provided"],
      ["Team position", data.display_name || "Team member"],
      ["Phone", data.phone_number || "Not provided"],
      ["Expires", new Date(data.expires_at).toLocaleString()]
    ];
    rows.forEach(([label, value]) => {
      const row = document.createElement("p");
      const strong = document.createElement("strong");
      strong.textContent = label + ": ";
      const span = document.createElement("span");
      span.textContent = value || "Not provided";
      row.append(strong, span);
      details.appendChild(row);
    });
    details.hidden = false;
  }

  function invitationReturnUrl() {
    return window.location.pathname + window.location.search;
  }

  async function offerAccountSwitch() {
    switchAccount.hidden = false;
    switchAccount.addEventListener("click", async function () {
      switchAccount.disabled = true;
      switchAccount.textContent = "Signing out…";
      try {
        const auth = window.YemzyAuth;
        await auth.getSupabaseClient().auth.signOut({ scope: "local" });
        const login = new URL("./login.html", window.location.href);
        login.searchParams.set("returnTo", invitationReturnUrl());
        window.location.replace(login.toString());
      } catch (error) {
        show(error.message || "We couldn't switch accounts. Please try again.", "error");
        switchAccount.disabled = false;
        switchAccount.textContent = "Switch account";
      }
    }, { once: true });
  }

  async function init() {
    if (!token || !/^[a-f0-9]{64}$/i.test(token)) {
      show("This invitation link is missing a valid token. Ask the business owner for a new invitation.", "error");
      button.disabled = true;
      return;
    }

    try {
      const auth = window.YemzyAuth;
      if (!auth) throw new Error("Secure sign-in is unavailable. Please refresh this page.");

      const client = auth.getSupabaseClient();
      const session = await auth.requireAuth();
      if (!session) return;

      const { data: preview, error: previewError } = await client.rpc(
        "get_business_invitation_preview",
        { p_invitation_token: token }
      );
      if (previewError) throw previewError;
      if (preview && preview.status === "wrong_account") {
        show("This invitation was sent to " + preview.invited_email + ". Switch to that verified account before viewing or accepting it.", "error");
        await offerAccountSwitch();
        return;
      }
      if (!preview || preview.status !== "pending") {
        throw new Error(
          preview && preview.status === "expired"
            ? "This invitation has expired. Ask the business owner for a new one."
            : "This invitation is no longer available. Ask the business owner to send a new one."
        );
      }

      invitation = preview;
      showDetails(preview);

      const { data: userData, error: userError } = await client.auth.getUser();
      if (userError || !userData.user) throw new Error("Your session has expired. Please sign in again.");

      const signedInEmail = String(userData.user.email || "").trim().toLowerCase();
      const invitedEmail = String(preview.invited_email || "").trim().toLowerCase();
      if (!signedInEmail || signedInEmail !== invitedEmail) {
        show(
          "This invitation was sent to " + preview.invited_email +
          ", but you're signed in as " + (userData.user.email || "a different account") +
          ". Switch to the invited account before accepting.",
          "error"
        );
        await offerAccountSwitch();
        return;
      }

      show("This invitation is for your signed-in email. Review the business and team details above, then accept to join.", "success");
      button.disabled = false;
    } catch (error) {
      show(error.message || "We couldn't verify this invitation.", "error");
      button.disabled = true;
    }
  }

  button.addEventListener("click", async function () {
    if (!invitation) return;
    button.disabled = true;
    button.textContent = "Accepting invitation…";
    try {
      const auth = window.YemzyAuth;
      const client = auth.getSupabaseClient();
      const { data, error } = await client.rpc("accept_business_invitation_v2", { p_invitation_token: token });
      if (error) throw error;
      if (!data || data.status !== "accepted" || !data.business_id) {
        throw new Error(data && data.status === "expired"
          ? "This invitation has expired. Ask the owner to send a new one."
          : "The invitation could not be accepted.");
      }

      const { data: userData, error: userError } = await client.auth.getUser();
      if (userError || !userData.user) throw new Error("Your session ended. Sign in again.");

      localStorage.setItem(KEY + ":" + userData.user.id, data.business_id);
      localStorage.setItem(KEY, data.business_id);
      show(data.awaiting_role_assignment
        ? "Invitation accepted. You're now a member of " + invitation.business_name + ". The business owner must assign your role before you can access business features. Opening your workspace…"
        : "Invitation accepted. You're now a member of " + invitation.business_name + ". Opening your workspace…", "success");
      window.setTimeout(() => window.location.replace("./dashboard.html"), 900);
    } catch (error) {
      show(error.message || "We couldn't accept this invitation.", "error");
      button.disabled = false;
      button.textContent = "Accept invitation";
    }
  });

  init();
})();
