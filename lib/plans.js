const CATALOG = require("./stripe-catalog.live.json");

const TRIAL_DAYS = 14;
const FOUNDING_SLOTS = CATALOG.foundingSlots || 200;

const FREE = {
  id: "free",
  name: "Free",
  price: 0,
  annualPrice: 0,
  interval: "month",
  screenshotsPerMonth: 75,
  videosPerMonth: 8,
  productId: null,
  priceId: null,
  annualPriceId: null,
  blurb: "75 screenshots and 8 recordings each month",
};

const PLANS = {
  free: FREE,
  pro: {
    id: "pro",
    name: "Pro",
    price: 8,
    annualPrice: 72,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 100,
    productId: CATALOG.proProduct,
    priceId: CATALOG.proMonthly,
    annualPriceId: CATALOG.proAnnual,
    foundingPriceId: CATALOG.foundingMonthly,
    blurb: "1,000 screenshots and 100 recordings each month",
  },
  founding: {
    id: "founding",
    name: "Founding Pro",
    price: 5,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 100,
    productId: CATALOG.proProduct,
    priceId: CATALOG.foundingMonthly,
    annualPriceId: null,
    blurb: "Locked $5/mo Pro for the first 200 paid members",
  },
  unlimited: {
    id: "unlimited",
    name: "Unlimited",
    price: 16,
    annualPrice: 144,
    interval: "month",
    screenshotsPerMonth: -1,
    videosPerMonth: -1,
    productId: CATALOG.unlimitedProduct,
    priceId: CATALOG.unlimitedMonthly,
    annualPriceId: CATALOG.unlimitedAnnual,
    blurb: "Unlimited screenshots and recordings",
  },
  lifetime: {
    id: "lifetime",
    name: "Lifetime",
    price: 39,
    annualPrice: 0,
    interval: "once",
    screenshotsPerMonth: -1,
    videosPerMonth: -1,
    productId: CATALOG.lifetimeProduct,
    priceId: CATALOG.lifetime,
    annualPriceId: null,
    blurb: "Pay once. Unlimited captures forever.",
  },
  starter: {
    id: "starter",
    name: "Starter",
    price: 1,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 200,
    videosPerMonth: 50,
    productId: CATALOG.legacy.starter.product,
    priceId: CATALOG.legacy.starter.price,
    annualPriceId: null,
    blurb: "Legacy Starter",
    hidden: true,
  },
  plus: {
    id: "plus",
    name: "Plus",
    price: 9,
    annualPrice: 0,
    interval: "month",
    screenshotsPerMonth: 1000,
    videosPerMonth: 500,
    productId: CATALOG.legacy.plus.product,
    priceId: CATALOG.legacy.plus.price,
    annualPriceId: null,
    blurb: "Legacy Plus",
    hidden: true,
  },
};

const NONE = { ...FREE };

const PRICE_TO_PLAN = {};
function mapPrice(priceId, plan, interval) {
  if (!priceId) return;
  PRICE_TO_PLAN[priceId] = { ...plan, interval: interval || plan.interval, priceId };
}
mapPrice(PLANS.pro.priceId, PLANS.pro, "month");
mapPrice(PLANS.pro.annualPriceId, PLANS.pro, "year");
mapPrice(PLANS.founding.priceId, PLANS.founding, "month");
mapPrice(PLANS.unlimited.priceId, PLANS.unlimited, "month");
mapPrice(PLANS.unlimited.annualPriceId, PLANS.unlimited, "year");
mapPrice(CATALOG.unlimitedLegacyMonthly, PLANS.unlimited, "month");
mapPrice(PLANS.lifetime.priceId, PLANS.lifetime, "once");
mapPrice(PLANS.starter.priceId, PLANS.starter, "month");
mapPrice(PLANS.plus.priceId, PLANS.plus, "month");

const RANK = {
  lifetime: 6,
  unlimited: 5,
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
  if (id === "trial") return { ...PLANS.unlimited, id: "trial", name: "Unlimited trial" };
  return PLANS[id] || null;
}

function resolveCheckoutPlan(body = {}) {
  const raw = String(body.plan || "").toLowerCase();
  const interval = body.interval === "year" || raw.endsWith("-annual") || raw.endsWith("-year") ? "year" : "month";
  const id = raw.replace(/-annual$|-year$|-month$|-monthly$/, "") || "pro";
  if (id === "lifetime") return { plan: PLANS.lifetime, priceId: PLANS.lifetime.priceId, mode: "payment" };
  if (id === "founding") {
    return { plan: PLANS.founding, priceId: PLANS.founding.priceId, mode: "subscription" };
  }
  const plan = planFromId(id);
  if (!plan || plan.hidden || plan.id === "free") return null;
  if (interval === "year" && plan.annualPriceId) {
    return { plan, priceId: plan.annualPriceId, mode: "subscription", interval: "year" };
  }
  if (!plan.priceId) return null;
  return { plan, priceId: plan.priceId, mode: "subscription", interval: "month" };
}

function publicPlan(plan) {
  const src = plan || FREE;
  return {
    id: src.id,
    name: src.name,
    price: src.price,
    annualPrice: src.annualPrice || 0,
    interval: src.interval || "month",
    screenshotsPerMonth: src.screenshotsPerMonth,
    videosPerMonth: src.videosPerMonth,
    blurb: src.blurb,
    hidden: Boolean(src.hidden),
  };
}

function catalogForSite(foundingRemaining) {
  return {
    trialDays: TRIAL_DAYS,
    foundingSlots: FOUNDING_SLOTS,
    foundingRemaining: foundingRemaining,
    coupons: PUBLIC_COUPONS,
    plans: ["free", "pro", "unlimited", "lifetime", "founding"].map((id) => publicPlan(PLANS[id])),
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
  FOUNDING_SLOTS,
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
