const { getStripe } = require("../lib/stripe");
const { syncSubscriptionRecord, applyLifetimeToUser } = require("../lib/account");

module.exports.config = {
  api: {
    bodyParser: false,
  },
};

function rawBody(req) {
  if (Buffer.isBuffer(req.body)) return req.body;
  if (typeof req.body === "string") return Buffer.from(req.body);
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on("data", (chunk) => chunks.push(chunk));
    req.on("end", () => resolve(Buffer.concat(chunks)));
    req.on("error", reject);
  });
}

async function handleEvent(stripe, event) {
  switch (event.type) {
    case "checkout.session.completed":
    case "checkout.session.async_payment_succeeded": {
      const session = event.data.object;
      if (session.payment_status && session.payment_status !== "paid" && session.payment_status !== "no_payment_required") {
        return;
      }
      const userId = session.client_reference_id || session.metadata?.userId;
      const customerId = typeof session.customer === "string" ? session.customer : session.customer?.id;
      if (session.mode === "payment" && (session.metadata?.plan === "lifetime" || session.metadata?.app === "screenshotsticky")) {
        await applyLifetimeToUser(userId, customerId);
        return;
      }
      if (session.mode !== "subscription" || !session.subscription) return;
      const subscription = await stripe.subscriptions.retrieve(session.subscription, {
        expand: ["items.data.price"],
      });
      if (userId && !subscription.metadata?.userId) {
        await stripe.subscriptions.update(subscription.id, {
          metadata: { ...subscription.metadata, userId },
        });
        subscription.metadata = { ...subscription.metadata, userId };
      }
      await syncSubscriptionRecord(subscription);
      return;
    }
    case "customer.subscription.created":
    case "customer.subscription.updated":
    case "customer.subscription.deleted":
    case "customer.subscription.paused":
      await syncSubscriptionRecord(event.data.object);
      return;
    case "invoice.paid":
    case "invoice.payment_failed": {
      const invoice = event.data.object;
      const subId = invoice.subscription || invoice.parent?.subscription_details?.subscription;
      if (!subId) return;
      const subscription = await stripe.subscriptions.retrieve(subId, {
        expand: ["items.data.price"],
      });
      await syncSubscriptionRecord(subscription);
      return;
    }
    default:
      return;
  }
}

module.exports = async (req, res) => {
  if (req.method !== "POST") {
    res.statusCode = 405;
    res.end("Method not allowed");
    return;
  }

  const secret = process.env.STRIPE_WEBHOOK_SECRET;
  if (!secret) {
    res.statusCode = 500;
    res.end("Webhook secret is not configured");
    return;
  }

  try {
    const stripe = getStripe();
    const signature = req.headers["stripe-signature"];
    const body = await rawBody(req);
    const event = stripe.webhooks.constructEvent(body, signature, secret);
    await handleEvent(stripe, event);
    res.statusCode = 200;
    res.setHeader("Content-Type", "application/json");
    res.end(JSON.stringify({ received: true }));
  } catch (error) {
    res.statusCode = 400;
    res.end(`Webhook Error: ${error.message}`);
  }
};
