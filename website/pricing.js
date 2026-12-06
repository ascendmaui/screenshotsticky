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

function updatePremiumButtons(enabled) {
  document.querySelectorAll('.checkout-btn[data-plan="premium"]').forEach((button) => {
    if (enabled) {
      button.disabled = false;
      button.removeAttribute("aria-disabled");
      button.textContent = "Get Premium · $4.99/mo";
    } else {
      button.disabled = true;
      button.setAttribute("aria-disabled", "true");
      button.textContent = "Premium — unavailable";
    }
  });
}

async function loadOffers() {
  try {
    const response = await fetch("/api/config");
    const data = await response.json();
    updatePremiumButtons(Boolean(data.premiumCheckoutEnabled));
  } catch {
    updatePremiumButtons(false);
  }
}

document.querySelectorAll(".checkout-btn").forEach((button) => {
  button.addEventListener("click", async () => {
    if (button.disabled) return;
    const plan = button.getAttribute("data-plan");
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
        body: JSON.stringify({ plan, interval: "month", ref }),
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
