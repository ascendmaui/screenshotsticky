#!/usr/bin/env node
// Test: Premium annual pricing resolution in lib/plans.js.
//
// Spawns isolated node processes with controlled env so PLANS (built at require
// time from STRIPE_PREMIUM_MONTHLY_PRICE_ID / STRIPE_PREMIUM_ANNUAL_PRICE_ID)
// can be exercised in both the configured and unset cases without cross-test
// contamination.
//
// Passes:
//   unset env vars -> 400 'Premium pricing not configured' for monthly and annual
//   fake price IDs set -> correct priceId per interval (month/year)
//   both price IDs map to tier premium
//   Hosted resolution unchanged
//
// Usage: node scripts/test-premium-pricing.js

const { execFileSync } = require("child_process");

const ROOT = "/Users/john/ScreenshotSticky-1.6.0";

function runPlan(envOverrides, planBody) {
  const env = { ...process.env };
  // Strip premium price env vars unless overridden.
  delete env.STRIPE_PREMIUM_MONTHLY_PRICE_ID;
  delete env.STRIPE_PREMIUM_ANNUAL_PRICE_ID;
  Object.assign(env, envOverrides);

  const code = `
    const { resolveCheckoutPlan, planFromPriceId, PLANS } = require("${ROOT}/lib/plans");
    const resolved = resolveCheckoutPlan(${JSON.stringify(planBody)});
    console.log(JSON.stringify({ resolved, premium: PLANS.premium }));
  `;

  let stdout;
  try {
    stdout = execFileSync("node", ["-e", code], {
      env,
      cwd: ROOT,
      encoding: "utf8",
      maxBuffer: 1024 * 1024,
    });
  } catch (error) {
    // Non-zero exit means the child threw or process failed; surface stderr.
    throw new Error(
      `child process failed (env=${JSON.stringify(envOverrides)}):\n${
        error.stderr || error.message
      }`
    );
  }
  return JSON.parse(stdout.trim().split("\n").pop());
}

let failures = 0;
function check(name, condition, detail) {
  if (condition) {
    console.log(`ok - ${name}`);
  } else {
    failures += 1;
    console.error(`FAIL - ${name}: ${detail || ""}`);
  }
}

// --- 1. Unset env vars -> 400 'Premium pricing not configured' for monthly & annual ---
for (const [label, body] of [
  ["monthly", { plan: "premium" }],
  ["annual", { plan: "premium-annual" }],
  ["annual-interval-year", { plan: "premium", interval: "year" }],
  ["annual-interval-annual", { plan: "premium", interval: "annual" }],
]) {
  const { resolved } = runPlan({}, body);
  check(
    `unset env: ${label} returns 400 'Premium pricing not configured'`,
    resolved.error === "Premium pricing not configured" && resolved.status === 400,
    JSON.stringify(resolved)
  );
}

// --- 2. Fake price IDs set -> correct priceId per interval ---
const FAKE_MONTHLY = "price_fake_monthly_123";
const FAKE_ANNUAL = "price_fake_annual_456";

const monthlyRes = runPlan(
  { STRIPE_PREMIUM_MONTHLY_PRICE_ID: FAKE_MONTHLY, STRIPE_PREMIUM_ANNUAL_PRICE_ID: FAKE_ANNUAL },
  { plan: "premium" }
);
check(
  "configured monthly -> monthly priceId",
  monthlyRes.resolved.priceId === FAKE_MONTHLY && monthlyRes.resolved.interval === "month",
  JSON.stringify(monthlyRes.resolved)
);

const annualRes = runPlan(
  { STRIPE_PREMIUM_MONTHLY_PRICE_ID: FAKE_MONTHLY, STRIPE_PREMIUM_ANNUAL_PRICE_ID: FAKE_ANNUAL },
  { plan: "premium", interval: "year" }
);
check(
  "configured annual -> annual priceId",
  annualRes.resolved.priceId === FAKE_ANNUAL && annualRes.resolved.interval === "year",
  JSON.stringify(annualRes.resolved)
);

// Monthly priceId alone must not satisfy annual (and vice versa).
const monthlyOnly = runPlan({ STRIPE_PREMIUM_MONTHLY_PRICE_ID: FAKE_MONTHLY }, { plan: "premium", interval: "year" });
check(
  "annual with only monthly configured -> 400",
  monthlyOnly.resolved.error === "Premium pricing not configured" && monthlyOnly.resolved.status === 400,
  JSON.stringify(monthlyOnly.resolved)
);

const annualOnly = runPlan({ STRIPE_PREMIUM_ANNUAL_PRICE_ID: FAKE_ANNUAL }, { plan: "premium" });
check(
  "monthly with only annual configured -> 400",
  annualOnly.resolved.error === "Premium pricing not configured" && annualOnly.resolved.status === 400,
  JSON.stringify(annualOnly.resolved)
);

// --- 3. Both price IDs map to tier premium ---
for (const [label, body] of [
  ["monthly", { plan: "premium" }],
  ["annual", { plan: "premium", interval: "year" }],
]) {
  const { premium } = runPlan(
    { STRIPE_PREMIUM_MONTHLY_PRICE_ID: FAKE_MONTHLY, STRIPE_PREMIUM_ANNUAL_PRICE_ID: FAKE_ANNUAL },
    body
  );
  check(
    `tier: ${label} maps to premium`,
    premium.tier === "premium" && premium.annualPrice === 39 && premium.price === 4.99,
    JSON.stringify(premium)
  );
}

// planFromPriceId maps both fake IDs to premium tier.
const monthlyPlan = runPlan(
  { STRIPE_PREMIUM_MONTHLY_PRICE_ID: FAKE_MONTHLY, STRIPE_PREMIUM_ANNUAL_PRICE_ID: FAKE_ANNUAL },
  {}
);
// planFromPriceId needs a priceId arg; resolveCheckoutPlan already covered mapping. Verify PRICE_TO_PLAN via planFromPriceId in a dedicated child.
const mapCode = `
  const { planFromPriceId } = require("${ROOT}/lib/plans");
  console.log(JSON.stringify({
    monthly: planFromPriceId("${FAKE_MONTHLY}")?.tier,
    annual: planFromPriceId("${FAKE_ANNUAL}")?.tier,
  }));
`;
let mapOut;
try {
  mapOut = execFileSync("node", ["-e", mapCode], {
    env: Object.assign({}, process.env, {
      STRIPE_PREMIUM_MONTHLY_PRICE_ID: FAKE_MONTHLY,
      STRIPE_PREMIUM_ANNUAL_PRICE_ID: FAKE_ANNUAL,
    }),
    cwd: ROOT,
    encoding: "utf8",
    maxBuffer: 1024 * 1024,
  });
} catch (error) {
  throw new Error(`tier mapping child failed:\n${error.stderr || error.message}`);
}
const tiers = JSON.parse(mapOut.trim().split("\n").pop());
check("planFromPriceId monthly -> premium", tiers.monthly === "premium", JSON.stringify(tiers));
check("planFromPriceId annual -> premium", tiers.annual === "premium", JSON.stringify(tiers));

// --- 4. Hosted resolution unchanged ---
const hosted = runPlan({}, { plan: "hosted" });
check(
  "hosted checkout still resolves (monthly founding price)",
  hosted.resolved && hosted.resolved.plan && hosted.resolved.plan.id === "hosted" && hosted.resolved.interval === "month",
  JSON.stringify(hosted.resolved)
);

if (failures) {
  console.error(`\n${failures} test(s) failed`);
  process.exit(1);
}
console.log("\nAll premium pricing tests passed");
