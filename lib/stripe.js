const Stripe = require("stripe");

function getStripe() {
  const key = process.env.STRIPE_SECRET_KEY;
  if (!key) {
    throw new Error("STRIPE_SECRET_KEY is not set");
  }
  return new Stripe(key);
}

async function findCustomer(stripe, email) {
  if (!email) return null;
  const existing = await stripe.customers.list({ email, limit: 1 });
  return existing.data[0] || null;
}

async function findOrCreateCustomer(stripe, email, extras = {}) {
  if (email) {
    const existing = await findCustomer(stripe, email);
    if (existing) {
      await stripe.customers.update(existing.id, {
        metadata: { ...(existing.metadata || {}), app: "screenshotsticky", ...(extras.metadata || {}) },
      });
      return existing;
    }
  }
  return stripe.customers.create({
    email: email || undefined,
    phone: extras.phone || undefined,
    name: extras.name || undefined,
    metadata: { app: "screenshotsticky", ...(extras.metadata || {}) },
  });
}

module.exports = {
  getStripe,
  findOrCreateCustomer,
  findCustomer,
};
