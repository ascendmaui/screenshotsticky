const statusEl = document.getElementById("status");

function showStatus(message, isError) {
  if (!statusEl) return;
  statusEl.hidden = !message;
  statusEl.textContent = message || "";
  statusEl.classList.toggle("is-error", Boolean(isError));
}

async function ready() {
  return ScreenshotStickyAuth.bootClerk();
}

async function loadOffers() {
  try {
    const response = await fetch("/api/config");
    const data = await response.json();
    const banner = document.getElementById("founding-banner");
    if (banner && typeof data.foundingRemaining === "number") {
      banner.textContent =
        data.foundingRemaining > 0
          ? `${data.foundingRemaining} founding Pro slots left at $5/mo.`
          : "Founding Pro is full. Pro is $8/mo.";
    }
  } catch {
    // ignore
  }
}

document.querySelectorAll(".checkout-btn").forEach((button) => {
  button.addEventListener("click", async () => {
    const plan = button.getAttribute("data-plan");
    const interval = button.getAttribute("data-interval") || "month";
    try {
      const instance = await ready();
      if (!instance.user) {
        window.location.assign(`/sign-up?next=/pricing&plan=${encodeURIComponent(plan)}`);
        return;
      }
      button.disabled = true;
      showStatus("Opening Stripe Checkout…");
      const token = await instance.session.getToken();
      const ref = window.ScreenshotStickyRef?.read() || "";
      const response = await fetch("/api/checkout", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ plan, interval, ref }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Checkout failed");
      if (data.url) window.location.assign(data.url);
    } catch (error) {
      showStatus(error.message, true);
      button.disabled = false;
    }
  });
});

loadOffers();
