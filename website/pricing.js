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

let premiumInterval = "month";

function updatePremiumButtons(enabled) {
  document.querySelectorAll('.checkout-btn[data-plan="premium"]').forEach((button) => {
    if (enabled) {
      button.disabled = false;
      button.removeAttribute("aria-disabled");
      button.textContent = premiumInterval === "year" ? "Get Premium · $39/yr" : "Get Premium · $4.99/mo";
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
    const interval = plan === "premium" ? premiumInterval : "month";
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

// Monthly/Yearly toggle for Premium
document.querySelectorAll(".interval-toggle .interval-btn").forEach((btn) => {
  btn.addEventListener("click", () => {
    const interval = btn.getAttribute("data-interval");
    premiumInterval = interval;
    document.querySelectorAll(".interval-toggle .interval-btn").forEach((b) => {
      b.classList.toggle("active", b === btn);
    });
    const priceEl = document.getElementById("premium-price");
    const intervalEl = document.getElementById("premium-interval");
    const btnEl = document.querySelector('.checkout-btn[data-plan="premium"]');
    if (interval === "year") {
      if (priceEl) priceEl.textContent = "$39";
      if (intervalEl) intervalEl.textContent = "/yr";
      if (btnEl) btnEl.textContent = "Get Premium · $39/yr";
    } else {
      if (priceEl) priceEl.textContent = "$4.99";
      if (intervalEl) intervalEl.textContent = "/month";
      if (btnEl) btnEl.textContent = "Get Premium · $4.99/mo";
    }
  });
});
