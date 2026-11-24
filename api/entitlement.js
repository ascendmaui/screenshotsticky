const { json } = require("../lib/plans");
const { resolveActor } = require("../lib/clerk");
const { loadAccount } = require("../lib/account");

module.exports = async (req, res) => {
  if (req.method === "OPTIONS") {
    json(res, 204, {});
    return;
  }
  if (req.method !== "GET") {
    json(res, 405, { error: "Method not allowed" });
    return;
  }

  try {
    const actor = await resolveActor(req);
    if (!actor) {
      json(res, 401, { error: "Sign in required" });
      return;
    }
    json(res, 200, await loadAccount(actor.user));
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Entitlement lookup failed" });
  }
};
