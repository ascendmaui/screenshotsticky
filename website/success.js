const params = new URLSearchParams(window.location.search);
const sessionId = params.get("session_id") || "";
const status = document.getElementById("entitlement-status");

async function confirm() {
  if (!sessionId) return;
  try {
    await ScreenshotStickyAuth.bootClerk();
    const clerk = window.Clerk;
    if (!clerk?.session) {
      if (status) status.textContent = "Sign in with the same account, then open Account to finish unlocking.";
      return;
    }
    const token = await clerk.session.getToken();
    const response = await fetch("/api/sync", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({ session_id: sessionId }),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || "Could not confirm payment");
    if (status) {
      status.textContent = data.paid
        ? `${data.namePlan} is active. Connecting this Mac…`
        : "Payment is still processing. Refresh Account in a moment.";
    }
    if (data.paid && typeof ScreenshotStickyAuth.issueMacKey === "function") {
      const issued = await ScreenshotStickyAuth.issueMacKey();
      await ScreenshotStickyAuth.handoffToMac(issued.token);
    }
  } catch (error) {
    if (status) status.textContent = error.message;
  }
}

confirm();
