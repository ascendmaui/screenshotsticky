const crypto = require("crypto");
const { verifyToken } = require("@clerk/backend");

function clerkSecret() {
  const key = process.env.CLERK_SECRET_KEY;
  if (!key) throw new Error("CLERK_SECRET_KEY is not set");
  return key;
}

function bearerToken(req) {
  const header = req.headers.authorization || req.headers.Authorization || "";
  if (header.startsWith("Bearer ")) return header.slice(7).trim();
  const cookie = req.headers.cookie || "";
  const match = cookie.match(/(?:^|;\s*)__session=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : "";
}

async function clerkFetch(path, options = {}) {
  const response = await fetch(`https://api.clerk.com/v1${path}`, {
    ...options,
    headers: {
      Authorization: `Bearer ${clerkSecret()}`,
      "Content-Type": "application/json",
      "Clerk-API-Version": "2026-05-12",
      ...(options.headers || {}),
    },
  });
  const text = await response.text();
  let body = {};
  try {
    body = text ? JSON.parse(text) : {};
  } catch {
    body = { raw: text };
  }
  if (!response.ok) {
    const message = body.errors?.[0]?.long_message || body.errors?.[0]?.message || body.message || `Clerk ${response.status}`;
    const error = new Error(message);
    error.status = response.status;
    throw error;
  }
  return body;
}

async function userFromSessionToken(token) {
  let payload;
  try {
    payload = await verifyToken(token, {
      secretKey: clerkSecret(),
      authorizedParties: [
        "https://screenshotsticky.vercel.app",
        "https://screenshotsticky-johnmatveyev-lab.vercel.app",
        "http://localhost:3000",
      ],
    });
  } catch {
    payload = await verifyToken(token, { secretKey: clerkSecret() });
  }
  const userId = payload.sub;
  if (!userId) throw new Error("Invalid Clerk session");
  return clerkFetch(`/users/${userId}`);
}

function hashSecret(secret) {
  return crypto.createHash("sha256").update(secret).digest("hex");
}

function parseDeviceToken(token) {
  if (typeof token !== "string" || !token.startsWith("ss1.")) return null;
  const rest = token.slice(4);
  const dot = rest.indexOf(".");
  if (dot < 1) return null;
  return { userId: rest.slice(0, dot), secret: rest.slice(dot + 1) };
}

function primaryEmail(user) {
  const id = user.primary_email_address_id;
  const emails = user.email_addresses || [];
  const match = emails.find((item) => item.id === id) || emails[0];
  return (match && match.email_address) || "";
}

function primaryPhone(user) {
  const id = user.primary_phone_number_id;
  const phones = user.phone_numbers || [];
  const match = phones.find((item) => item.id === id) || phones[0];
  return (match && match.phone_number) || "";
}

function displayName(user) {
  const name = [user.first_name, user.last_name].filter(Boolean).join(" ").trim();
  return name || primaryEmail(user) || primaryPhone(user) || "Member";
}

async function resolveActor(req) {
  const token = bearerToken(req);
  if (!token) return null;

  const device = parseDeviceToken(token);
  if (device) {
    const user = await clerkFetch(`/users/${device.userId}`);
    const meta = user.private_metadata || {};
    if (meta.macKeyHash !== hashSecret(device.secret)) {
      throw Object.assign(new Error("Invalid Mac app key"), { status: 401 });
    }
    return { user, via: "device" };
  }

  const user = await userFromSessionToken(token);
  return { user, via: "session" };
}

async function patchPrivateMetadata(user, patch) {
  const updated = await clerkFetch(`/users/${user.id}/metadata`, {
    method: "PATCH",
    body: JSON.stringify({ private_metadata: patch }),
  });
  return {
    ...user,
    ...updated,
    private_metadata: {
      ...(user.private_metadata || {}),
      ...(updated.private_metadata || {}),
      ...patch,
    },
  };
}

function issueDeviceSecret() {
  return crypto.randomBytes(24).toString("base64url");
}

module.exports = {
  clerkSecret,
  bearerToken,
  clerkFetch,
  userFromSessionToken,
  hashSecret,
  parseDeviceToken,
  primaryEmail,
  primaryPhone,
  displayName,
  resolveActor,
  patchPrivateMetadata,
  issueDeviceSecret,
};
