const { getStripe } = require("../lib/stripe");
const { siteUrl, json } = require("../lib/plans");
const { resolveActor, primaryEmail } = require("../lib/clerk");
const { ensureStripeCustomer } = require("../lib/account");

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
    if (!primaryEmail(actor.user)) {
      json(res, 400, { error: "Add an email to manage billing." });
      return;
    }
    const customer = await ensureStripeCustomer(actor.user);
    const session = await getStripe().billingPortal.sessions.create({
      customer: customer.id,
      return_url: `${siteUrl()}/account`,
    });
    json(res, 200, { url: session.url });
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Could not open billing portal" });
  }
};
