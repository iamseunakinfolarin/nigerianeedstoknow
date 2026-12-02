#!/usr/bin/env bash
# Deploys a separate "preview" Worker that uses the preview Supabase project (with sample
# data) and Cloudflare's public always-pass Turnstile test keys. The real Worker is
# deployed with plain `npx wrangler deploy` and never sees sample data.
#
#   CLOUDFLARE_ACCOUNT_ID=... CLOUDFLARE_API_TOKEN=... scripts/deploy-preview.sh
#
# Add the preview project's secret key as a Worker secret named SUPABASE_SECRET_KEY
# (dashboard: Workers & Pages, nigeria-wants-to-know-preview, Settings, Variables and Secrets).
set -euo pipefail
cd "$(dirname "$0")/.."

NAME=nigeria-wants-to-know-preview
SUBDOMAIN="${WORKERS_SUBDOMAIN:-nigeria-wants-to-know}"
URL="https://$NAME.$SUBDOMAIN.workers.dev"
PROJECT="${PREVIEW_SUPABASE_REF:-fjbknhlqftkxouwviygv}"
PUBLISHABLE="${PREVIEW_SUPABASE_PUBLISHABLE_KEY:-sb_publishable_8QHmZEHX_qZ7zsMiFDvXrg_f9jRDoRj}"

# Keep local settings out of the bundle.
[ -f .dev.vars ] && mv .dev.vars .dev.vars.hold
trap '[ -f .dev.vars.hold ] && mv .dev.vars.hold .dev.vars' EXIT
rm -rf dist && npm run build

npx wrangler deploy --name "$NAME" \
  --var "SITE_URL:$URL" \
  --var "SUPABASE_URL:https://$PROJECT.supabase.co" \
  --var "SUPABASE_PUBLISHABLE_KEY:$PUBLISHABLE" \
  --var "TURNSTILE_SITE_KEY:1x00000000000000000000AA" \
  --var "NOINDEX:1"

# Cloudflare's documented test secret: it accepts every token. Preview only.
printf '%s' '1x0000000000000000000000000000000AA' | npx wrangler secret put TURNSTILE_SECRET_KEY --name "$NAME"
echo "Preview: $URL"
