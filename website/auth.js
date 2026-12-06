let clerk;
let siteConfig = null;

const $ = (id) => document.getElementById(id);

function setStatus(message, kind) {
  const el = $("status");
  if (!el) return;
  el.textContent = message || "";
  el.style.color = kind === "ok" ? "#0f7b3a" : "";
}

function decodeFrontendApi(publishableKey) {
  try {
    const raw = publishableKey.split("_").slice(2).join("_");
    const padded = raw + "=".repeat((4 - (raw.length % 4)) % 4);
    return atob(padded).replace(/\$+$/, "");
  } catch {
    return "";
  }
}

function appearance() {
  return {
    layout: {
      socialButtonsPlacement: "bottom",
      socialButtonsVariant: "blockButton",
      showOptionalFields: true,
    },
    variables: {
      colorPrimary: "#111118",
      colorText: "#111118",
      colorTextSecondary: "#6b7280",
      colorBackground: "transparent",
      colorInputBackground: "rgba(255,255,255,0.88)",
      colorInputText: "#111118",
      borderRadius: "14px",
      fontFamily: "Inter, ui-sans-serif, system-ui, sans-serif",
    },
    elements: {
      rootBox: { width: "100%" },
      card: { boxShadow: "none", background: "transparent", border: "none", padding: "0", width: "100%" },
      cardBox: { boxShadow: "none", background: "transparent", border: "none", width: "100%" },
      headerTitle: { display: "none" },
      headerSubtitle: { display: "none" },
      footer: { background: "transparent" },
      formButtonPrimary: {
        background: "#111118",
        borderRadius: "999px",
        height: "50px",
        fontSize: "15px",
        textTransform: "none",
      },
      formFieldInput: {
        height: "50px",
        borderRadius: "14px",
        border: "1px solid rgba(17,17,24,0.1)",
      },
      socialButtonsBlockButton: {
        height: "48px",
        borderRadius: "14px",
        border: "1px solid rgba(17,17,24,0.1)",
        background: "rgba(255,255,255,0.78)",
      },
    },
  };
}

function loadScript(src, publishableKey) {
  return new Promise((resolve, reject) => {
    const existing = document.querySelector(`script[data-clerk-script="1"]`);
    if (existing && window.Clerk) {
      resolve(window.Clerk);
      return;
    }
    const script = document.createElement("script");
    script.src = src;
    script.async = true;
    script.crossOrigin = "anonymous";
    script.dataset.clerkScript = "1";
    script.setAttribute("data-clerk-publishable-key", publishableKey);
    script.onload = () => resolve(window.Clerk);
    script.onerror = () => reject(new Error("Could not load Clerk. Disable the ad blocker for this site and refresh."));
    document.head.appendChild(script);
  });
}

async function waitForClerk(timeoutMs = 8000) {
  const started = Date.now();
  while (Date.now() - started < timeoutMs) {
    if (window.Clerk) return window.Clerk;
    await new Promise((resolve) => setTimeout(resolve, 40));
  }
  throw new Error("Clerk did not start. Disable the ad blocker for this site and refresh.");
}

async function bootClerk() {
  const response = await fetch("/api/config");
  const data = await response.json();
  siteConfig = data;
  const pk = data.clerkPublishableKey;
  if (!pk) throw new Error("Clerk is not configured on the server yet.");
  const host = data.clerkFrontendApi || decodeFrontendApi(pk);
  if (!host) throw new Error("Clerk frontend host is missing.");
  await loadScript(`https://${host}/npm/@clerk/clerk-js@5/dist/clerk.browser.js`, pk);
  let instance = await waitForClerk();
  if (typeof instance === "function") {
    instance = new instance(pk);
    window.Clerk = instance;
  }
  if (typeof instance.load === "function" && !instance.loaded) {
    await instance.load({
      signInUrl: "/sign-in",
      signUpUrl: "/sign-up",
      afterSignInUrl: "/connect-mac",
      afterSignUpUrl: "/connect-mac",
    });
  }
  clerk = instance;
  return clerk;
}

function token() {
  return clerk?.session ? clerk.session.getToken() : Promise.resolve(null);
}

async function api(path, options = {}) {
  const headers = { "Content-Type": "application/json", ...(options.headers || {}) };
  const sessionToken = await token();
  if (sessionToken) headers.Authorization = `Bearer ${sessionToken}`;
  const response = await fetch(path, { ...options, headers });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || "Request failed");
  return data;
}

async function finishRedirect() {
  if (typeof clerk.handleRedirectCallback === "function") {
    await clerk.handleRedirectCallback({
      afterSignInUrl: "/connect-mac",
      afterSignUpUrl: "/connect-mac",
    });
    return;
  }
  window.location.replace("/connect-mac");
}

function macHandoffURL(token) {
  return `screenshotsticky://auth?token=${encodeURIComponent(token)}`;
}

async function handoffToMac(token) {
  const href = macHandoffURL(token);
  const open = $("open-app");
  if (open) open.setAttribute("href", href);
  if ($("app-key")) $("app-key").textContent = token;
  $("key-wrap")?.classList.remove("hidden");
  $("handoff")?.classList.remove("hidden");
  try {
    await navigator.clipboard.writeText(token);
    setStatus("Key copied. Opening ScreenshotSticky… allow the browser if it asks.", "ok");
  } catch {
    setStatus("Click Open ScreenshotSticky to finish connecting this Mac.", "ok");
  }
  try {
    const iframe = document.createElement("iframe");
    iframe.setAttribute("aria-hidden", "true");
    iframe.style.display = "none";
    iframe.src = href;
    document.body.appendChild(iframe);
    setTimeout(() => iframe.remove(), 2500);
  } catch {
    // Some browsers ignore custom-scheme iframes.
  }
  window.setTimeout(() => {
    window.location.href = href;
  }, 200);
  return href;
}

async function issueMacKey() {
  return api("/api/device", { method: "POST", body: JSON.stringify({ action: "issue" }) });
}

function bindCheckoutButtons() {
  const premiumEnabled = Boolean(siteConfig?.premiumCheckoutEnabled);
  document.querySelectorAll("[data-checkout]").forEach((button) => {
    const plan = button.getAttribute("data-checkout");
    if (plan === "premium") {
      if (premiumEnabled) {
        button.disabled = false;
        button.removeAttribute("aria-disabled");
        button.textContent = "Premium $4.99/mo";
      } else {
        button.disabled = true;
        button.setAttribute("aria-disabled", "true");
        button.textContent = "Premium — unavailable";
      }
    }
    button.addEventListener("click", async () => {
      if (button.disabled) return;
      try {
        const data = await api("/api/checkout", {
          method: "POST",
          body: JSON.stringify({
            plan,
            ref: window.ScreenshotStickyRef?.read() || "",
          }),
        });
        window.location.assign(data.url);
      } catch (error) {
        setStatus(error.message);
      }
    });
  });
}

async function completeMacHandoff() {
  const title = $("connect-title");
  if (title) title.textContent = "Connecting this Mac";
  const me = await api("/api/me");
  if ($("who")) $("who").textContent = me.name || me.email || "Signed in";
  if ($("plan-line")) {
    $("plan-line").textContent = me.paid
      ? `${me.namePlan} · current`
      : "Signed in · subscribe to start capturing";
  }
  const data = await issueMacKey();
  await handoffToMac(data.token);
  $("pay-row")?.classList.toggle("hidden", Boolean(me.paid));
  bindCheckoutButtons();
}

async function initConnectMac() {
  try {
    await bootClerk();
    if (window.location.search.includes("__clerk") || window.location.hash.includes("token")) {
      await finishRedirect();
      return;
    }
    if (!clerk.user) {
      setStatus("");
      const mount = $("clerk-mount");
      if (!mount || typeof clerk.mountSignIn !== "function") {
        throw new Error("Clerk sign-in UI is unavailable.");
      }
      clerk.mountSignIn(mount, {
        appearance: appearance(),
        afterSignInUrl: "/connect-mac",
        signUpUrl: "/sign-up",
      });
      return;
    }
    $("clerk-mount")?.classList.add("hidden");
    await completeMacHandoff();
    $("copy-key-btn")?.addEventListener("click", async () => {
      const key = $("app-key")?.textContent || "";
      if (!key) return;
      try {
        await navigator.clipboard.writeText(key);
        setStatus("Copied. Paste it in Settings → Plan if the app did not update.");
      } catch {
        setStatus("Select the key and copy it manually.");
      }
    });
  } catch (error) {
    setStatus(error.message);
  }
}

async function initSignup() {
  try {
    await bootClerk();
    if (clerk.user) {
      window.location.replace("/connect-mac");
      return;
    }
    const mount = $("clerk-mount");
    if (!mount || typeof clerk.mountSignUp !== "function") {
      throw new Error("Clerk sign-up UI is unavailable.");
    }
    clerk.mountSignUp(mount, {
      appearance: appearance(),
      afterSignUpUrl: "/connect-mac",
      signInUrl: "/sign-in",
    });
  } catch (error) {
    setStatus(error.message);
  }
}

async function initSignin() {
  try {
    await bootClerk();
    if (clerk.user) {
      window.location.replace("/connect-mac");
      return;
    }
    const mount = $("clerk-mount");
    if (!mount || typeof clerk.mountSignIn !== "function") {
      throw new Error("Clerk sign-in UI is unavailable.");
    }
    clerk.mountSignIn(mount, {
      appearance: appearance(),
      afterSignInUrl: "/connect-mac",
      signUpUrl: "/sign-up",
    });
  } catch (error) {
    setStatus(error.message);
  }
}

function meterWidth(used, limit) {
  if (limit < 0) return 8;
  if (!limit) return 100;
  return Math.min(100, Math.round((used / limit) * 100));
}

function meterText(used, limit) {
  if (limit < 0) return `${used} used · unlimited`;
  return `${used} / ${limit}`;
}

async function initAccount() {
  try {
    await bootClerk();
    if (window.location.search.includes("__clerk") || window.location.hash.includes("token")) {
      await finishRedirect();
    }
    if (!clerk.user) {
      window.location.replace("/sign-in");
      return;
    }
    const me = await api("/api/me");
    $("who").textContent = me.name || me.email || "Signed in";
    $("plan-name").textContent = me.namePlan || me.plan;
    if ($("trial-line")) {
      if (me.trialActive && me.trialEndsAt) {
        const days = Math.max(0, Math.ceil((me.trialEndsAt * 1000 - Date.now()) / 86400000));
        $("trial-line").textContent = `${days} day${days === 1 ? "" : "s"} left on your 14-day free trial.`;
      } else if (me.lifetime) {
        $("trial-line").textContent = "Unlimited access active. No renewals.";
      } else {
        $("trial-line").textContent = me.affiliateUrl ? `Share ${me.affiliateUrl} — friends get 50% off.` : "";
      }
    }
    $("shot-count").textContent = meterText(me.usage.screenshots, me.screenshotsPerMonth);
    $("video-count").textContent = meterText(me.usage.videos, me.videosPerMonth);
    $("shot-fill").style.width = `${meterWidth(me.usage.screenshots, me.screenshotsPerMonth)}%`;
    $("video-fill").style.width = `${meterWidth(me.usage.videos, me.videosPerMonth)}%`;

    bindCheckoutButtons();
    $("portal-btn")?.addEventListener("click", async () => {
      try {
        const data = await api("/api/portal", { method: "POST", body: "{}" });
        window.location.assign(data.url);
      } catch (error) {
        setStatus(error.message);
      }
    });
    if (!me.paid) {
      setStatus(
        me.trialActive
          ? "14-day free trial is active. Capture in the Mac app."
          : "Trial ended. Subscribe to Hosted ($5/mo) or self-host free on GitHub."
      );
    }
    $("connect-btn")?.addEventListener("click", async () => {
      try {
        const data = await issueMacKey();
        await handoffToMac(data.token);
      } catch (error) {
        setStatus(error.message);
      }
    });
    if (new URLSearchParams(window.location.search).has("connect")) {
      try {
        const data = await issueMacKey();
        await handoffToMac(data.token);
      } catch (error) {
        setStatus(error.message);
      }
    }
    $("copy-key-btn")?.addEventListener("click", async () => {
      const key = $("app-key")?.textContent || "";
      if (!key) {
        setStatus("Create a Mac app key first.");
        return;
      }
      try {
        await navigator.clipboard.writeText(key);
        setStatus("Copied.");
      } catch {
        setStatus("Select the key and copy it manually.");
      }
    });
    $("signout-btn")?.addEventListener("click", async () => {
      await clerk.signOut();
      window.location.assign("/");
    });
  } catch (error) {
    setStatus(error.message);
  }
}

window.ScreenshotStickyAuth = {
  initSignup,
  initSignin,
  initAccount,
  initConnectMac,
  bootClerk,
  finishRedirect,
  handoffToMac,
  issueMacKey,
};
