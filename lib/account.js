const crypto = require("crypto");
const { getStripe, findOrCreateCustomer, findCustomer } = require("./stripe");
const {
  FREE,
  PLANS,
  CATALOG,
  TRIAL_DAYS,
  FOUNDING_SLOTS,
  publicPlan,
  bestPaidPlan,
  monthKey,
  canUse,
  planFromId,
  planFromPriceId,
  isPaidStatus,
  subscriptionPriceId,
  subscriptionPeriodEnd,
  siteUrl,
} = require("./plans");
const { primaryEmail, displayName, primaryPhone, patchPrivateMetadata, clerkFetch } = require("./clerk");

function rolledUsage(meta = {}) {
  const current = monthKey();
  if (meta.usageMonth !== current) {
    return { month: current, screenshots: 0, videos: 0 };
  }
  return {
    month: current,
    screenshots: Number(meta.screenshots) || 0,
    videos: Number(meta.videos) || 0,
  };
}

async function listCustomerSubscriptions(stripe, customerId) {
  if (!customerId) return [];
  const subs = await stripe.subscriptions.list({
    customer: customerId,
    status: "all",
    limit: 20,
    expand: ["data.items.data.price"],
  });
  return subs.data;
}

function nowSeconds() {
  return Math.floor(Date.now() / 1000);
}

function makeAffiliateCode() {
  return crypto.randomBytes(4).toString("hex").slice(0, 8);
}

function trialActive(user) {
  const end = Number((user.private_metadata || {}).trialEndsAt) || 0;
  return end > nowSeconds();
}

async function ensureTrial(user) {
  const meta = user.private_metadata || {};
  if (meta.trialStartedAt) return user;
  const start = nowSeconds();
  return patchPrivateMetadata(user, {
    trialStartedAt: start,
    trialEndsAt: start + TRIAL_DAYS * 86400,
  });
}

async function ensureAffiliateCode(user) {
  const meta = user.private_metadata || {};
  if (meta.affiliateCode) return patchPrivateMetadata(user, {});
  const code = makeAffiliateCode();
  if (!user.external_id) {
    try {
      user = await clerkFetch(`/users/${user.id}`, {
        method: "PATCH",
        body: JSON.stringify({ external_id: code }),
      });
    } catch {
      // keep going with metadata only
    }
  }
  return patchPrivateMetadata(user, { affiliateCode: code, referralConverts: Number(meta.referralConverts) || 0 });
}

async function findUserByAffiliateCode(code) {
  const cleaned = String(code || "").trim();
  if (!cleaned) return null;
  if (cleaned.startsWith("user_")) {
    try {
      return await clerkFetch(`/users/${cleaned}`);
    } catch {
      return null;
    }
  }
  try {
    const list = await clerkFetch(`/users?external_id=${encodeURIComponent(cleaned)}&limit=1`);
    const rows = list.data || list;
    if (Array.isArray(rows) && rows[0]) return rows[0];
  } catch {
    // ignore
  }
  return null;
}

async function attachReferral(user, code) {
  const meta = user.private_metadata || {};
  if (meta.referredBy || meta.lifetime) return user;
  const cleaned = String(code || "").trim();
  if (!cleaned || cleaned === meta.affiliateCode) return user;
  const referrer = await findUserByAffiliateCode(cleaned);
  if (!referrer || referrer.id === user.id) return user;
  return patchPrivateMetadata(user, {
    referredBy: cleaned,
    referredByUserId: referrer.id,
  });
}

let foundingCache = { at: 0, used: 0 };

async function foundingUsed(stripe) {
  if (Date.now() - foundingCache.at < 30000) return foundingCache.used;
  let used = 0;
  const list = await stripe.subscriptions.list({
    price: CATALOG.foundingMonthly,
    status: "all",
    limit: 100,
  });
  used = list.data.filter((sub) => ["active", "trialing", "past_due", "unpaid"].includes(sub.status)).length;
  foundingCache = { at: Date.now(), used };
  return used;
}

async function foundingRemaining(stripe = getStripe()) {
  return Math.max(0, FOUNDING_SLOTS - (await foundingUsed(stripe)));
}

async function rewardReferrer(user) {
  const meta = user.private_metadata || {};
  if (!meta.referredByUserId || meta.referralRewarded) return;
  try {
    const referrer = await clerkFetch(`/users/${meta.referredByUserId}`);
    const count = (Number((referrer.private_metadata || {}).referralConverts) || 0) + 1;
    await patchPrivateMetadata(referrer, { referralConverts: count });
    const customerId = (referrer.private_metadata || {}).stripeCustomerId;
    if (customerId) {
      const stripe = getStripe();
      await stripe.customers.update(customerId, {
        metadata: {
          app: "screenshotsticky",
          lastReferralReward: String(nowSeconds()),
        },
      });
      try {
        await stripe.customers.createBalanceTransaction(customerId, {
          amount: 0,
          currency: "usd",
          description: "Referral conversion",
        });
      } catch {
        // balance tx optional
      }
      const existing = await stripe.customers.retrieve(customerId);
      if (existing) {
        await stripe.subscriptions
          .list({ customer: customerId, status: "active", limit: 1 })
          .then(async (subs) => {
            const sub = subs.data[0];
            if (!sub) return;
            await stripe.subscriptions.update(sub.id, {
              discounts: [{ coupon: CATALOG.coupons.referrer50 }],
            });
          })
          .catch(() => {});
      }
    }
    await patchPrivateMetadata(user, { referralRewarded: true });
  } catch {
    // referral reward is best-effort
  }
}

async function planForUser(user) {
  const stripe = getStripe();
  const meta = user.private_metadata || {};
  if (meta.lifetime) {
    return {
      ...PLANS.lifetime,
      status: "active",
      customerId: meta.stripeCustomerId || null,
      subscriptionId: null,
      currentPeriodEnd: null,
      paid: true,
      lifetime: true,
    };
  }

  let customerId = meta.stripeCustomerId || null;
  const email = primaryEmail(user);
  if (!customerId && email) {
    const existing = await findCustomer(stripe, email);
    if (existing) customerId = existing.id;
  }

  if (customerId) {
    const best = bestPaidPlan(await listCustomerSubscriptions(stripe, customerId));
    if (best) return { ...best, paid: true, lifetime: false };
    return { ...FREE, status: "none", customerId, subscriptionId: null, currentPeriodEnd: null, paid: false };
  }

  return { ...FREE, status: "none", customerId: null, subscriptionId: null, currentPeriodEnd: null, paid: false };
}

function entitlementPayload(user, plan, usage) {
  const meta = user.private_metadata || {};
  const lifetime = Boolean(meta.lifetime || plan.lifetime);
  const stripePaid = Boolean(plan.paid && isPaidStatus(plan.status));
  const paid = lifetime || stripePaid;
  const onTrial = !paid && trialActive(user);
  const effective = paid ? plan : onTrial ? { ...PLANS.unlimited, id: "trial", name: "Unlimited trial" } : FREE;
  const limits = publicPlan(effective);
  return {
    userId: user.id,
    name: displayName(user),
    email: primaryEmail(user),
    phone: primaryPhone(user),
    plan: limits.id,
    namePlan: onTrial ? "Unlimited trial" : limits.name,
    price: limits.price,
    annualPrice: limits.annualPrice || 0,
    interval: plan.interval || limits.interval,
    screenshotsPerMonth: limits.screenshotsPerMonth,
    videosPerMonth: limits.videosPerMonth,
    blurb: limits.blurb,
    status: paid ? plan.status || "active" : onTrial ? "trialing" : "free",
    paid,
    lifetime,
    trialActive: onTrial,
    trialEndsAt: Number(meta.trialEndsAt) || null,
    founding: limits.id === "founding",
    customerId: plan.customerId || meta.stripeCustomerId || null,
    subscriptionId: plan.subscriptionId || null,
    currentPeriodEnd: plan.currentPeriodEnd || null,
    cancelAtPeriodEnd: Boolean(plan.cancelAtPeriodEnd),
    usage,
    canScreenshot: canUse(usage.screenshots, limits.screenshotsPerMonth),
    canVideo: canUse(usage.videos, limits.videosPerMonth),
    affiliateCode: meta.affiliateCode || "",
    affiliateUrl: meta.affiliateCode ? `${siteUrl()}/r?code=${encodeURIComponent(meta.affiliateCode)}` : "",
    referredBy: meta.referredBy || "",
    referralConverts: Number(meta.referralConverts) || 0,
  };
}

async function loadAccount(user) {
  user = await ensureTrial(user);
  user = await ensureAffiliateCode(user);
  const plan = await planForUser(user);
  const usage = rolledUsage(user.private_metadata || {});
  if ((user.private_metadata || {}).usageMonth !== usage.month) {
    user = await patchPrivateMetadata(user, {
      usageMonth: usage.month,
      screenshots: 0,
      videos: 0,
    });
  }
  if (plan.customerId && (user.private_metadata || {}).stripeCustomerId !== plan.customerId) {
    user = await patchPrivateMetadata(user, { stripeCustomerId: plan.customerId });
  }
  return entitlementPayload(user, plan, usage);
}

async function incrementUsage(user, kind) {
  const account = await loadAccount(user);
  const plan = planFromId(account.plan === "trial" ? "unlimited" : account.plan) || FREE;
  const usage = { ...account.usage };
  if (kind === "video") {
    if (!canUse(usage.videos, plan.videosPerMonth)) {
      return { ok: false, reason: "video_limit", account };
    }
    usage.videos += 1;
  } else {
    if (!canUse(usage.screenshots, plan.screenshotsPerMonth)) {
      return { ok: false, reason: "screenshot_limit", account };
    }
    usage.screenshots += 1;
  }
  const updatedUser = await patchPrivateMetadata(user, {
    usageMonth: usage.month,
    screenshots: usage.screenshots,
    videos: usage.videos,
  });
  const next = entitlementPayload(
    updatedUser,
    {
      ...plan,
      paid: account.paid,
      lifetime: account.lifetime,
      status: account.status,
      customerId: account.customerId,
      subscriptionId: account.subscriptionId,
      currentPeriodEnd: account.currentPeriodEnd,
    },
    usage
  );
  return { ok: true, account: next };
}

async function ensureStripeCustomer(user) {
  const stripe = getStripe();
  const meta = user.private_metadata || {};
  if (meta.stripeCustomerId) {
    try {
      const existing = await stripe.customers.retrieve(meta.stripeCustomerId);
      if (existing && !existing.deleted) return existing;
    } catch {
      // create a new one below
    }
  }
  const customer = await findOrCreateCustomer(stripe, primaryEmail(user), {
    phone: primaryPhone(user),
    name: displayName(user),
    metadata: { clerkUserId: user.id },
  });
  await patchPrivateMetadata(user, { stripeCustomerId: customer.id });
  return customer;
}

function planFromSubscription(sub) {
  const paid = isPaidStatus(sub.status);
  const catalog = planFromPriceId(subscriptionPriceId(sub));
  if (!paid || !catalog) {
    return {
      ...NONE,
      status: sub.status || "none",
      customerId: typeof sub.customer === "string" ? sub.customer : sub.customer?.id || null,
      subscriptionId: sub.id || null,
      currentPeriodEnd: subscriptionPeriodEnd(sub),
      paid: false,
    };
  }
  return {
    ...catalog,
    status: sub.status,
    customerId: typeof sub.customer === "string" ? sub.customer : sub.customer?.id || null,
    subscriptionId: sub.id,
    currentPeriodEnd: subscriptionPeriodEnd(sub),
    cancelAtPeriodEnd: Boolean(sub.cancel_at_period_end),
    paid: true,
  };
}

async function applySubscriptionToUser(userId, subscription) {
  if (!userId) return;
  const user = await clerkFetch(`/users/${userId}`);
  const plan = planFromSubscription(subscription);
  const updated = await patchPrivateMetadata(user, {
    stripeCustomerId: plan.customerId,
    stripeSubscriptionId: plan.subscriptionId,
    stripeStatus: plan.status,
    stripePlan: plan.paid ? plan.id : (user.private_metadata || {}).lifetime ? "lifetime" : "free",
    stripePeriodEnd: plan.currentPeriodEnd,
  });
  if (plan.paid) await rewardReferrer(updated);
}

async function applyLifetimeToUser(userId, customerId) {
  if (!userId) return;
  const user = await clerkFetch(`/users/${userId}`);
  const updated = await patchPrivateMetadata(user, {
    lifetime: true,
    stripeCustomerId: customerId || (user.private_metadata || {}).stripeCustomerId || null,
    stripePlan: "lifetime",
    stripeStatus: "active",
  });
  if (customerId) {
    const stripe = getStripe();
    const subs = await listCustomerSubscriptions(stripe, customerId);
    for (const sub of subs) {
      if (isPaidStatus(sub.status)) {
        try {
          await stripe.subscriptions.cancel(sub.id);
        } catch {
          // ignore
        }
      }
    }
  }
  await rewardReferrer(updated);
  return updated;
}

async function clerkUserIdFromCustomer(stripe, customerId) {
  if (!customerId) return null;
  const customer = await stripe.customers.retrieve(customerId);
  return customer?.metadata?.clerkUserId || null;
}

async function syncSubscriptionRecord(subscription) {
  const stripe = getStripe();
  const expanded =
    subscription.items && subscription.items.data
      ? subscription
      : await stripe.subscriptions.retrieve(subscription.id, { expand: ["items.data.price"] });
  const userId =
    expanded.metadata?.userId ||
    (await clerkUserIdFromCustomer(stripe, typeof expanded.customer === "string" ? expanded.customer : expanded.customer?.id));
  if (userId) await applySubscriptionToUser(userId, expanded);
  return expanded;
}

module.exports = {
  rolledUsage,
  planForUser,
  entitlementPayload,
  loadAccount,
  incrementUsage,
  ensureStripeCustomer,
  planFromSubscription,
  applySubscriptionToUser,
  applyLifetimeToUser,
  syncSubscriptionRecord,
  listCustomerSubscriptions,
  ensureTrial,
  ensureAffiliateCode,
  attachReferral,
  findUserByAffiliateCode,
  foundingRemaining,
  rewardReferrer,
  trialActive,
};
