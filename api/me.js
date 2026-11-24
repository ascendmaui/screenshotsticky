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
    const account = await loadAccount(actor.user);
    json(res, 200, account);
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Could not load account" });
  }
};
