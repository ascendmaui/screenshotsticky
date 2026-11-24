const { getStripe } = require("../lib/stripe");
const {
  CATALOG,
  siteUrl,
  integrationIdentifier,
  json,
  readJsonBody,
  isPaidStatus,
  resolveCheckoutPlan,
} = require("../lib/plans");
const { resolveActor } = require("../lib/clerk");
const {
  ensureStripeCustomer,
  listCustomerSubscriptions,
  foundingRemaining,
  attachReferral,
} = require("../lib/account");

function discountFor(couponId) {
  return { promotion: { type: "coupon", coupon: couponId } };
}

module.exports = async (req, res) => {
  if (req.method === "OPTIONS") {
    json(res, 204, {});
    return;
  }
  if (req.method !== "POST") {
    json(res, 405, { error: "Method not allowed" });
    return;
  }

  try {
    const actor = await resolveActor(req);
    if (!actor) {
      json(res, 401, { error: "Sign in to subscribe." });
      return;
    }

    const body = await readJsonBody(req);
    if (body.ref) {
      actor.user = await attachReferral(actor.user, body.ref);
    }

    let resolved = resolveCheckoutPlan(body);
    if (!resolved) {
      json(res, 400, { error: "Unknown plan." });
      return;
    }

    const customer = await ensureStripeCustomer(actor.user);
    const origin = siteUrl();
    const stripe = getStripe();
    const existing = (await listCustomerSubscriptions(stripe, customer.id)).find((sub) =>
      isPaidStatus(sub.status)
    );

    const remaining = await foundingRemaining(stripe);
    if (
      resolved.plan.id === "founding" ||
      (resolved.plan.id === "pro" && resolved.interval !== "year" && remaining > 0 && body.founding !== false)
    ) {
      if (remaining > 0) {
        resolved = {
          plan: require("../lib/plans").PLANS.founding,
          priceId: CATALOG.foundingMonthly,
          mode: "subscription",
          interval: "month",
        };
      } else if (resolved.plan.id === "founding") {
        json(res, 409, { error: "Founding slots are gone. Pro is $8/mo." });
        return;
      }
    }

    if (existing && resolved.mode === "subscription") {
      const item = existing.items.data[0];
      if (item?.price?.id === resolved.priceId) {
        json(res, 200, { url: `${origin}/account`, alreadyActive: true });
        return;
      }
      await stripe.subscriptions.update(existing.id, {
        items: [{ id: item.id, price: resolved.priceId }],
        proration_behavior: "create_prorations",
        metadata: {
          app: "screenshotsticky",
          plan: resolved.plan.id,
          userId: actor.user.id,
        },
      });
      json(res, 200, { url: `${origin}/account?upgraded=1`, upgraded: true });
      return;
    }

    const referred = Boolean((actor.user.private_metadata || {}).referredBy);
    const applyAffiliate = referred && resolved.plan.id !== "founding";
    const sessionParams = {
      customer: customer.id,
      line_items: [{ price: resolved.priceId, quantity: 1 }],
      success_url: `${origin}/success?session_id={CHECKOUT_SESSION_ID}`,
      cancel_url: `${origin}/pricing`,
      client_reference_id: actor.user.id,
      integration_identifier: integrationIdentifier("ss-web-checkout"),
      managed_payments: { enabled: false },
      metadata: {
        app: "screenshotsticky",
        plan: resolved.plan.id,
        userId: actor.user.id,
        referredBy: (actor.user.private_metadata || {}).referredBy || "",
      },
    };

    if (resolved.mode === "payment") {
      sessionParams.mode = "payment";
      sessionParams.payment_intent_data = {
        metadata: sessionParams.metadata,
      };
    } else {
      sessionParams.mode = "subscription";
      sessionParams.payment_method_collection = "always";
      sessionParams.subscription_data = {
        metadata: sessionParams.metadata,
      };
    }

    if (applyAffiliate) {
      sessionParams.discounts = [discountFor(CATALOG.coupons.affiliate50)];
    } else {
      sessionParams.allow_promotion_codes = true;
    }

    const session = await stripe.checkout.sessions.create(sessionParams);
    json(res, 200, { url: session.url, sessionId: session.id, plan: resolved.plan.id });
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Checkout failed" });
  }
};
