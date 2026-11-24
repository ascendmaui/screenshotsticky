const { json, readJsonBody } = require("../lib/plans");
const { resolveActor } = require("../lib/clerk");
const { loadAccount, incrementUsage } = require("../lib/account");

module.exports = async (req, res) => {
  if (req.method === "OPTIONS") {
    json(res, 204, {});
    return;
  }
  try {
    const actor = await resolveActor(req);
    if (!actor) {
      json(res, 401, { error: "Sign in required" });
      return;
    }
    if (req.method === "GET") {
      json(res, 200, await loadAccount(actor.user));
      return;
    }
    if (req.method !== "POST") {
      json(res, 405, { error: "Method not allowed" });
      return;
    }
    const body = await readJsonBody(req);
    const kind = body.kind === "video" ? "video" : "screenshot";
    const result = await incrementUsage(actor.user, kind);
    json(res, result.ok ? 200 : 402, result);
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Usage update failed" });
  }
};
