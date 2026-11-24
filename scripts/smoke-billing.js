/* Smoke: Clerk metadata + Stripe subscription + entitlement. */
const path = require("path");
const fs = require("fs");

function loadEnv(file) {
  if (!fs.existsSync(file)) return;
  for (const line of fs.readFileSync(file, "utf8").split("\n")) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#") || !trimmed.includes("=")) continue;
    const idx = trimmed.indexOf("=");
    const key = trimmed.slice(0, idx);
    const val = trimmed.slice(idx + 1).trim().replace(/^['"]|['"]$/g, "");
    if (!process.env[key]) process.env[key] = val;
  }
}

loadEnv(path.join(__dirname, "..", ".env.local"));

async function main() {
  const { clerkFetch, patchPrivateMetadata } = require("../lib/clerk");
  const { getStripe } = require("../lib/stripe");
  const { loadAccount, ensureStripeCustomer } = require("../lib/account");
  const { PLANS } = require("../lib/plans");

  if (!process.env.CLERK_SECRET_KEY) throw new Error("missing CLERK_SECRET_KEY");
  if (!process.env.STRIPE_SECRET_KEY) throw new Error("missing STRIPE_SECRET_KEY");

  const email = `smoke.${Date.now()}@example.com`;
  const user = await clerkFetch("/users", {
    method: "POST",
    body: JSON.stringify({
      email_address: [email],
      password: "SmokeTest-92481!",
      skip_password_checks: true,
      first_name: "Smoke",
    }),
  });
  console.log("clerk_user", user.id);

  const patched = await patchPrivateMetadata(user, { smoke: true, usageMonth: "2099-01" });
  if (!patched.private_metadata || patched.private_metadata.smoke !== true) {
    throw new Error("metadata patch did not persist");
  }
  console.log("metadata_patch_ok");

  const customer = await ensureStripeCustomer(patched);
  console.log("stripe_customer", customer.id);

  const stripe = getStripe();
  const pm = await stripe.paymentMethods.create({
    type: "card",
    card: { token: "tok_visa" },
  });
  await stripe.paymentMethods.attach(pm.id, { customer: customer.id });
  await stripe.customers.update(customer.id, {
    invoice_settings: { default_payment_method: pm.id },
  });
  const sub = await stripe.subscriptions.create({
    customer: customer.id,
    items: [{ price: PLANS.starter.priceId }],
    metadata: { userId: user.id, app: "screenshotsticky", plan: "starter" },
  });
  console.log("subscription", sub.id, sub.status);

  const fresh = await clerkFetch(`/users/${user.id}`);
  const account = await loadAccount(fresh);
  console.log("entitlement", {
    paid: account.paid,
    plan: account.plan,
    status: account.status,
    canScreenshot: account.canScreenshot,
  });
  if (!account.paid || account.plan !== "starter") {
    throw new Error("entitlement did not unlock starter after payment");
  }

  await stripe.subscriptions.cancel(sub.id);
  const after = await loadAccount(await clerkFetch(`/users/${user.id}`));
  console.log("after_cancel", { paid: after.paid, plan: after.plan, status: after.status });
  if (after.paid) throw new Error("access still granted after cancel");

  await clerkFetch(`/users/${user.id}`, { method: "DELETE" });
  console.log("SMOKE_OK");
}

main().catch((error) => {
  console.error("SMOKE_FAIL", error.message);
  process.exit(1);
});
