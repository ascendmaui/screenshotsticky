const CATALOG = require("./stripe-catalog.live.json");

const TRIAL_DAYS = 14;

// TODO(stripe): create a $10/month recurring price on the ScreenshotSticky Premium product and add it as "premiumMonthly" in lib/stripe-catalog.live.json
const PREMIUM_MONTHLY_PRICE_ID =
  process.env.STRIPE_PREMIUM_MONTHLY_PRICE_ID ||
  process.env.PREMIUM_MONTHLY_PRICE_ID ||
  null;

const PREMIUM_ANNUAL_PRICE_ID =
  process.env.STRIPE_PREMIUM_ANNUAL_PRICE_ID ||
  null;

const FREE = {
  id: "free",
  name: "Free",
  tier: "free",
  price: 0,
  annualPrice: 0,
  interval: "month",
  screenshotsPerMonth: 75,
  videosPerMonth: 8,
  productId: null,
  priceId: null,
  annualPriceId: null,
  blurb: "Self-host free under MIT or start a 14-day hosted trial",
};

const PLANS = {
  free: FREE,
  hosted: {
    id: "hosted",
    name: "Hosted",
    tier: "hosted",
    price: 5,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 100,
    productId: CATALOG.proProduct,
    // Reuses the existing live $5/month recurring price on the Pro product (no Stripe change needed).
    priceId: CATALOG.foundingMonthly,
    annualPriceId: null,
    blurb: "Signed and notarized app, automatic updates, account, 1,000 screenshots and 100 recordings per month",
  },
  premium: {
    id: "premium",
    name: "Premium",
    tier: "premium",
    price: 4.99,
    annualPrice: 39,
    interval: "month",
    screenshotsPerMonth: -1,
    videosPerMonth: -1,
    productId: CATALOG.unlimitedProduct,
    priceId: PREMIUM_MONTHLY_PRICE_ID,
    annualPriceId: PREMIUM_ANNUAL_PRICE_ID,
    blurb: "Everything in Hosted plus unlimited screenshots and recordings and priority support",
  },
  // Hidden legacy entries kept so existing subscribers' Stripe price IDs still map to entitlements.
  pro: {
    id: "pro",
    name: "Hosted (Legacy)",
    tier: "hosted",
    price: 8,
    annualPrice: 72,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 100,
    productId: CATALOG.proProduct,
    priceId: CATALOG.proMonthly,
    annualPriceId: CATALOG.proAnnual,
    blurb: "Legacy hosted plan",
    hidden: true,
  },
  founding: {
    id: "founding",
    name: "Hosted (Legacy)",
    tier: "hosted",
    price: 5,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 100,
    productId: CATALOG.proProduct,
    priceId: CATALOG.foundingMonthly,
    annualPriceId: null,
    blurb: "Legacy hosted plan",
    hidden: true,
  },
  unlimited: {
    id: "unlimited",
    name: "Premium (Legacy)",
    tier: "premium",
    price: 16,
    annualPrice: 144,
    interval: "month",
    screenshotsPerMonth: -1,
    videosPerMonth: -1,
    productId: CATALOG.unlimitedProduct,
    priceId: CATALOG.unlimitedMonthly,
    annualPriceId: CATALOG.unlimitedAnnual,
    blurb: "Legacy premium plan",
    hidden: true,
  },
  lifetime: {
    id: "lifetime",
    name: "Premium (Legacy)",
    tier: "premium",
    price: 39,
    annualPrice: 0,
    interval: "once",
    screenshotsPerMonth: -1,
    videosPerMonth: -1,
    productId: CATALOG.lifetimeProduct,
    priceId: CATALOG.lifetime,
    annualPriceId: null,
    blurb: "Legacy premium access",
    hidden: true,
  },
  starter: {
    id: "starter",
    name: "Hosted (Legacy)",
    tier: "hosted",
    price: 1,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 200,
    videosPerMonth: 50,
    productId: CATALOG.legacy.starter.product,
    priceId: CATALOG.legacy.starter.price,
    annualPriceId: null,
    blurb: "Legacy hosted plan",
    hidden: true,
  },
  plus: {
    id: "plus",
    name: "Hosted (Legacy)",
    tier: "hosted",
    price: 9,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 500,
    productId: CATALOG.legacy.plus.product,
    priceId: CATALOG.legacy.plus.price,
    annualPriceId: null,
    blurb: "Legacy hosted plan",
    hidden: true,
  },
};

const NONE = { ...FREE };

const PRICE_TO_PLAN = {};
function mapPrice(priceId, plan, interval) {
  if (!priceId) return;
  PRICE_TO_PLAN[priceId] = { ...plan, interval: interval || plan.interval, priceId };
}
// Legacy subscriptions map to their legacy entries (hosted-equivalent or premium-equivalent).
mapPrice(PLANS.pro.priceId, PLANS.pro, "month");
mapPrice(PLANS.pro.annualPriceId, PLANS.pro, "year");
mapPrice(PLANS.unlimited.priceId, PLANS.unlimited, "month");
mapPrice(PLANS.unlimited.annualPriceId, PLANS.unlimited, "year");
mapPrice(CATALOG.unlimitedLegacyMonthly, PLANS.unlimited, "month");
mapPrice(PLANS.lifetime.priceId, PLANS.lifetime, "once");
mapPrice(PLANS.starter.priceId, PLANS.starter, "month");
mapPrice(PLANS.plus.priceId, PLANS.plus, "month");
// Active plans (hosted reuses the existing $5/mo price ID; premium activates once the premium price IDs are configured).
mapPrice(PLANS.hosted.priceId, PLANS.hosted, "month");
mapPrice(PLANS.premium.priceId, PLANS.premium, "month");
if (PLANS.premium.annualPriceId) {
  mapPrice(PLANS.premium.annualPriceId, PLANS.premium, "year");
}

const RANK = {
  premium: 7,
  lifetime: 6,
  unlimited: 5,
  hosted: 4,
  founding: 4,
  pro: 3,
  plus: 2,
  starter: 1,
  free: 0,
  none: 0,
};
const PAID_STATUSES = new Set(["active", "trialing"]);

const PUBLIC_COUPONS = [
  { code: "FRIEND50", label: "50% off your first payment", detail: "Share or use a friend link." },
  { code: "SS50", label: "50% off your first payment", detail: "Launch coupon." },
  { code: "WELCOME20", label: "20% off your first payment", detail: "Welcome discount." },
];

function siteUrl() {
  if (process.env.SITE_URL) return process.env.SITE_URL.replace(/\/$/, "");
  if (process.env.VERCEL_PROJECT_PRODUCTION_URL) {
    return `https://${process.env.VERCEL_PROJECT_PRODUCTION_URL}`;
  }
  return "https://screenshotsticky.vercel.app";
}

function planFromPriceId(priceId) {
  return PRICE_TO_PLAN[priceId] || null;
}

function planFromId(id) {
  if (!id || id === "none") return FREE;
  if (id === "trial") return { ...PLANS.premium, id: "trial", name: "14-day free trial" };
  return PLANS[id] || null;
}

function resolveCheckoutPlan(body = {}) {
  const raw = String(body.plan || "").trim().toLowerCase();
  if (raw === "hosted" || raw === "hosted-month" || raw === "hosted-monthly") {
    if (!PLANS.hosted.priceId) {
      return { error: "Hosted checkout not configured", status: 503 };
    }
    return { plan: PLANS.hosted, priceId: PLANS.hosted.priceId, mode: "subscription", interval: "month" };
  }
  const isAnnual =
    raw === "premium-annual" ||
    raw === "premium-yearly" ||
    raw === "premium-year" ||
    String(body.interval || "").toLowerCase() === "year" ||
    String(body.interval || "").toLowerCase() === "annual";
  if (raw === "premium" || raw === "premium-month" || raw === "premium-monthly" || isAnnual) {
    const priceId = isAnnual ? PLANS.premium.annualPriceId : PLANS.premium.priceId;
    if (!priceId) {
      return { error: "Premium pricing not configured", status: 400 };
    }
    return {
      plan: PLANS.premium,
      priceId,
      mode: "subscription",
      interval: isAnnual ? "year" : "month",
    };
  }
  // Old plans (pro, unlimited, lifetime, founding, starter, plus) are no longer purchasable.
  return null;
}

function publicPlan(plan) {
  const src = plan || FREE;
  return {
    id: src.id,
    name: src.name,
    tier: src.tier || src.id,
    price: src.price,
    annualPrice: src.annualPrice || 0,
    interval: src.interval || "month",
    screenshotsPerMonth: src.screenshotsPerMonth,
    videosPerMonth: src.videosPerMonth,
    blurb: src.blurb,
    hidden: Boolean(src.hidden),
    checkoutAvailable: Boolean(src.priceId && !src.hidden && src.id !== "free"),
  };
}

function catalogForSite() {
  return {
    trialDays: TRIAL_DAYS,
    coupons: PUBLIC_COUPONS,
    hostedCheckoutEnabled: Boolean(PLANS.hosted.priceId),
    premiumCheckoutEnabled: Boolean(PLANS.premium.priceId),
    plans: ["hosted", "premium"].map((id) => publicPlan(PLANS[id])),
  };
}

function isPaidStatus(status) {
  return PAID_STATUSES.has(status);
}

function subscriptionPriceId(sub) {
  const item = (sub.items && sub.items.data && sub.items.data[0]) || null;
  return (item && item.price && item.price.id) || null;
}

function subscriptionPeriodEnd(sub) {
  const item = (sub.items && sub.items.data && sub.items.data[0]) || null;
  return item?.current_period_end || sub.current_period_end || null;
}

function bestPaidPlan(subscriptions) {
  let best = null;
  for (const sub of subscriptions || []) {
    if (!isPaidStatus(sub.status)) continue;
    const plan = planFromPriceId(subscriptionPriceId(sub));
    if (!plan) continue;
    if (!best || RANK[plan.id] > RANK[best.id]) {
      best = {
        ...plan,
        status: sub.status,
        subscriptionId: sub.id,
        customerId: typeof sub.customer === "string" ? sub.customer : sub.customer?.id || null,
        currentPeriodEnd: subscriptionPeriodEnd(sub),
        cancelAtPeriodEnd: Boolean(sub.cancel_at_period_end),
      };
    }
  }
  return best;
}

function integrationIdentifier(label) {
  const alphabet = "abcdefghijklmnopqrstuvwxyz";
  let suffix = "";
  for (let i = 0; i < 8; i += 1) {
    suffix += alphabet[Math.floor(Math.random() * alphabet.length)];
  }
  return `${label}-${suffix}`;
}

function json(res, status, body) {
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json");
  res.setHeader("Cache-Control", "no-store");
  res.setHeader("Access-Control-Allow-Origin", siteUrl());
  res.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type, X-SS-Ref");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.end(JSON.stringify(body));
}

function readJsonBody(req) {
  if (req.body && typeof req.body === "object") return Promise.resolve(req.body);
  if (typeof req.body === "string" && req.body) {
    return Promise.resolve(JSON.parse(req.body));
  }
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on("data", (chunk) => chunks.push(chunk));
    req.on("end", () => {
      if (!chunks.length) {
        resolve({});
        return;
      }
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString("utf8")));
      } catch (error) {
        reject(error);
      }
    });
    req.on("error", reject);
  });
}

function normalizeEmail(value) {
  if (typeof value !== "string") return "";
  return value.trim().toLowerCase();
}

function isEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function monthKey(date = new Date()) {
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, "0")}`;
}

function canUse(used, limit) {
  if (limit === -1 || limit == null) return true;
  return used < limit;
}

module.exports = {
  CATALOG,
  TRIAL_DAYS,
  FREE,
  PLANS,
  NONE,
  PRICE_TO_PLAN,
  RANK,
  PAID_STATUSES,
  PUBLIC_COUPONS,
  siteUrl,
  planFromPriceId,
  planFromId,
  resolveCheckoutPlan,
  publicPlan,
  catalogForSite,
  isPaidStatus,
  subscriptionPriceId,
  subscriptionPeriodEnd,
  bestPaidPlan,
  bestActivePlan: bestPaidPlan,
  integrationIdentifier,
  json,
  readJsonBody,
  normalizeEmail,
  isEmail,
  monthKey,
  canUse,
};
