# Premium pricing 1.6.0: Stripe (TEST mode only until John flips live)
Decision (delegated by John, Dec 5 2026): Premium = $4.99/month and $39/year (USD, recurring).

## Status
- TEST objects NOT created yet. The only Stripe connector available to me ("tiktokautomated") reaches a different
  sandbox ("New business", acct_1UhUP9Be4QPUofAP), not ScreenshotSticky's account (the live catalog's IDs belong to the
  account with the `6GhxbWOrW8` suffix). The ScreenshotSticky Stripe connector (`user-Stripe`) is signed out.
  Creating the prices in the wrong account would break the wiring. Next: reconnect the Stripe connector to ScreenshotSticky's account, or run the
  test-mode creation below from the M1 Max with the account's TEST key (sk_test_...) already in its environment.

## Objects to create in TEST mode (then the same objects in LIVE)
1. Product: name "ScreenshotSticky Premium", metadata app=screenshotsticky, tier=premium.
   (Or reuse the existing Unlimited product prod_V4zgYGITgeG1NG, which lib/plans.js already uses for premium. In live mode, reuse it.)
2. Price premium_monthly_499: unit_amount 499, currency usd, recurring interval=month, lookup_key `sst_premium_monthly_499`.
3. Price premium_annual_3900: unit_amount 3900, currency usd, recurring interval=year, lookup_key `sst_premium_annual_3900`.
The app/API read the price IDs ONLY from env vars STRIPE_PREMIUM_MONTHLY_PRICE_ID and STRIPE_PREMIUM_ANNUAL_PRICE_ID (left unset in 1.6.0; with them unset the Premium checkout returns a clear 'Premium pricing not configured' error instead of a wrong price). Lookup keys are recommended for bookkeeping only.

## Env vars (Vercel project for the site/api, and .env.local for dev)
- STRIPE_SECRET_KEY: sk_test_... now, sk_live_... at go-live (set by John only)
- STRIPE_WEBHOOK_SECRET: whsec_ of the endpoint in the matching mode
- STRIPE_PREMIUM_MONTHLY_PRICE_ID: the price ID of the $4.99/mo price (already read by lib/plans.js)
- STRIPE_PREMIUM_ANNUAL_PRICE_ID: the price ID of the $39/yr price (new, added in 1.6.0)

## John's go-live steps (exact)
1. In Stripe Dashboard LIVE mode, on product prod_V4zgYGITgeG1NG (Unlimited/Premium): add price $4.99 USD monthly (lookup key sst_premium_monthly_499) and $39.00 USD yearly (lookup key sst_premium_annual_3900).
2. In LIVE mode, open Developers > Webhooks and confirm the endpoint https://<site>/api/webhook listens for checkout.session.completed, customer.subscription.created/updated/deleted and invoice.paid. Copy its whsec_.
3. In Vercel project env (Production), set STRIPE_SECRET_KEY=sk_live_..., STRIPE_WEBHOOK_SECRET=whsec_..., STRIPE_PREMIUM_MONTHLY_PRICE_ID=price_..., STRIPE_PREMIUM_ANNUAL_PRICE_ID=price_..., then redeploy.
4. Run one real checkout with a 100% coupon (code `hundred` exists) and confirm the app unlocks Premium.

## Hosted plan
The existing Hosted $5/mo plan (CATALOG.foundingMonthly) is left untouched in 1.6.0.

## FFmpeg helper codesigning (1.6.0 Pro Tools)
The ffmpeg/ffprobe helpers live in Resources/Helpers/ (gitignored binaries; built with scripts/build-ffmpeg-lgpl.sh).
scripts/build-app.sh copies them into Contents/Helpers/, codesigns each with the hardened runtime using the same
SIGN_IDENTITY and a timestamp, and signs them before the app bundle. For the MAS build, each helper gets
Resources/FFmpegHelper.entitlements (com.apple.security.app-sandbox + com.apple.security.inherit). Licenses
(Resources/Licenses + THIRD_PARTY_LICENSES) are copied into Contents/Resources and are tracked in git.

## Flag for John
1.5.0 sells "Hosted" at $5/mo (founding price) and planned Premium at $10/mo. The new Premium price of $4.99/mo is
cheaper than Hosted. Either Hosted gets folded into Premium, or Hosted's price changes. This isn't decided yet; I'm flagging it rather than guessing.
For the MAS build, Guideline 3.1.1 requires StoreKit IAP. Check that Apple offers $4.99/mo and $39/yr as price points in ASC. If $39.00 isn't offered, use the nearest one (likely $39.99).
