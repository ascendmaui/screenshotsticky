const { json, readJsonBody } = require("../lib/plans");
const {
  resolveActor,
  hashSecret,
  issueDeviceSecret,
  patchPrivateMetadata,
} = require("../lib/clerk");
const { loadAccount } = require("../lib/account");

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
    if (!actor || actor.via !== "session") {
      json(res, 401, { error: "Sign in on the website to connect this Mac." });
      return;
    }
    const body = await readJsonBody(req);
    if (body.action === "revoke") {
      await patchPrivateMetadata(actor.user, { macKeyHash: "" });
      json(res, 200, { revoked: true });
      return;
    }
    const account = await loadAccount(actor.user);
    const secret = issueDeviceSecret();
    await patchPrivateMetadata(actor.user, { macKeyHash: hashSecret(secret) });
    json(res, 200, {
      token: `ss1.${actor.user.id}.${secret}`,
      account,
    });
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Could not create Mac key" });
  }
};
