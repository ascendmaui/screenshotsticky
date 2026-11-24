const { getStripe } = require("../lib/stripe");
const { json, readJsonBody } = require("../lib/plans");
const { resolveActor, patchPrivateMetadata } = require("../lib/clerk");
const { syncSubscriptionRecord, loadAccount } = require("../lib/account");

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
      json(res, 401, { error: "Sign in required" });
      return;
    }
    const body = await readJsonBody(req);
    const sessionId = (body.session_id || "").trim();
    if (!sessionId) {
      json(res, 400, { error: "Missing session_id" });
      return;
    }
    const stripe = getStripe();
    const session = await stripe.checkout.sessions.retrieve(sessionId, {
      expand: ["subscription", "subscription.items.data.price"],
    });
    if (session.client_reference_id && session.client_reference_id !== actor.user.id) {
      json(res, 403, { error: "This checkout belongs to a different account." });
      return;
    }
    const customerId = typeof session.customer === "string" ? session.customer : session.customer?.id;
    if (customerId) {
      await patchPrivateMetadata(actor.user, { stripeCustomerId: customerId });
    }
    if (session.mode === "payment" && (session.metadata?.plan === "lifetime" || session.amount_total > 0)) {
      const { applyLifetimeToUser } = require("../lib/account");
      if (session.payment_status === "paid" || session.payment_status === "no_payment_required") {
        await applyLifetimeToUser(actor.user.id, customerId);
      }
    }
    if (session.subscription) {
      const subscription =
        typeof session.subscription === "string"
          ? await stripe.subscriptions.retrieve(session.subscription, { expand: ["items.data.price"] })
          : session.subscription;
      subscription.metadata = {
        ...(subscription.metadata || {}),
        userId: actor.user.id,
      };
      await stripe.subscriptions.update(subscription.id, {
        metadata: subscription.metadata,
      });
      await syncSubscriptionRecord(subscription);
    }
    json(res, 200, await loadAccount(actor.user));
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Could not sync checkout" });
  }
};
