const { json, readJsonBody, siteUrl, PUBLIC_COUPONS } = require("../lib/plans");
const { resolveActor } = require("../lib/clerk");
const { loadAccount, attachReferral } = require("../lib/account");

const ASSETS = [
  {
    id: "hero-desk",
    title: "Desk hero",
    kind: "image",
    ratio: "16:9",
    src: "/assets/marketing/hero-desk.jpg",
    use: "Website banners, YouTube thumbs, X landscape posts",
  },
  {
    id: "hero-desk-video",
    title: "Desk hero clip",
    kind: "video",
    ratio: "16:9",
    src: "/assets/marketing/hero-desk.mp4",
    use: "Reels intros, site backgrounds, paid ads",
  },
  {
    id: "tiles-closeup",
    title: "Glass tiles close-up",
    kind: "image",
    ratio: "1:1",
    src: "/assets/marketing/tiles-closeup.jpg",
    use: "Instagram / X square posts, profile banners",
  },
  {
    id: "tiles-closeup-video",
    title: "Glass tiles clip",
    kind: "video",
    ratio: "1:1",
    src: "/assets/marketing/tiles-closeup.mp4",
    use: "Instagram feed, product loops",
  },
  {
    id: "story-portrait",
    title: "Story still",
    kind: "image",
    ratio: "9:16",
    src: "/assets/marketing/story-portrait.jpg",
    use: "Stories, TikTok covers, Shorts",
  },
  {
    id: "story-portrait-video",
    title: "Story clip",
    kind: "video",
    ratio: "9:16",
    src: "/assets/marketing/story-portrait.mp4",
    use: "TikTok, Reels, Shorts",
  },
  {
    id: "region-capture",
    title: "Region capture",
    kind: "image",
    ratio: "16:9",
    src: "/assets/marketing/region-capture.jpg",
    use: "Feature posts, landing sections",
  },
  {
    id: "region-capture-video",
    title: "Region capture clip",
    kind: "video",
    ratio: "16:9",
    src: "/assets/marketing/region-capture.mp4",
    use: "Feature demos, ads",
  },
  {
    id: "social-square",
    title: "Social product still",
    kind: "image",
    ratio: "1:1",
    src: "/assets/marketing/social-square.jpg",
    use: "Carousel covers, community posts",
  },
  {
    id: "unlimited-dusk",
    title: "Premium dusk",
    kind: "image",
    ratio: "16:9",
    src: "/assets/marketing/unlimited-dusk.jpg",
    use: "Premium plan campaigns",
  },
];

const COPY = [
  {
    id: "tweet",
    title: "X / Twitter",
    text: "ScreenshotSticky pins every screenshot and recording as a frosted sticky on your Mac. Free & open source to self-host ($0), or try Hosted free for 14 days ($5/month after). {link}",
  },
  {
    id: "reddit",
    title: "Reddit",
    text: "I have been using ScreenshotSticky instead of a screenshot folder graveyard. Captures become sticky tiles on the side of the screen. MIT open source to self-host for $0, or Hosted with a free 14-day trial ($5/month after): {link}",
  },
  {
    id: "email",
    title: "Email",
    text: "Quick one — if you live in screenshots, try ScreenshotSticky. It's free & open source to self-host, or the hosted notarized Mac app comes with a free 14-day trial ($5/month after) and this link takes 50% off your first payment: {link}",
  },
  {
    id: "short",
    title: "Short caption",
    text: "Capture. Pin. Keep going. Free & open source to self-host, or Hosted with a free 14-day trial ($5/month after). {link}",
  },
];

module.exports = async (req, res) => {
  if (req.method === "OPTIONS") {
    json(res, 204, {});
    return;
  }

  if (req.method === "GET") {
    json(res, 200, {
      assets: ASSETS,
      copy: COPY,
      coupons: PUBLIC_COUPONS,
      program: {
        friendDiscount: "50% off their first payment",
        yourReward: "50% off your next invoice when someone you refer pays",
        linkHint: `${siteUrl()}/r?code=YOURCODE`,
      },
    });
    return;
  }

  if (req.method !== "POST") {
    json(res, 405, { error: "Method not allowed" });
    return;
  }

  try {
    const actor = await resolveActor(req);
    if (!actor) {
      json(res, 401, { error: "Sign in to open your affiliate link." });
      return;
    }
    const body = await readJsonBody(req);
    if (body.code || body.ref) {
      actor.user = await attachReferral(actor.user, body.code || body.ref);
    }
    const account = await loadAccount(actor.user);
    json(res, 200, {
      account,
      assets: ASSETS,
      copy: COPY.map((item) => ({
        ...item,
        text: item.text.replaceAll("{link}", account.affiliateUrl || siteUrl()),
      })),
      coupons: PUBLIC_COUPONS,
    });
  } catch (error) {
    json(res, error.status || 500, { error: error.message || "Affiliate lookup failed" });
  }
};
