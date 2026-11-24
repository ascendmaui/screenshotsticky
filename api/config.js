const { catalogForSite, json } = require("../lib/plans");
const { foundingRemaining } = require("../lib/account");

function frontendApiFromKey(publishableKey) {
  try {
    const raw = (publishableKey || "").split("_").slice(2).join("_");
    const padded = raw + "=".repeat((4 - (raw.length % 4)) % 4);
    return Buffer.from(padded, "base64").toString("utf8").replace(/\$+$/, "");
  } catch {
    return "";
  }
}

module.exports = async (req, res) => {
  if (req.method === "OPTIONS") {
    json(res, 204, {});
    return;
  }
  const clerkPublishableKey =
    process.env.NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY || process.env.CLERK_PUBLISHABLE_KEY || "";
  let founding = 200;
  try {
    founding = await foundingRemaining();
  } catch {
    // Stripe may be unset in local preview
  }
  json(res, 200, {
    clerkPublishableKey,
    clerkFrontendApi: frontendApiFromKey(clerkPublishableKey),
    ...catalogForSite(founding),
  });
};
