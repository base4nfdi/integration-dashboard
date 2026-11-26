#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: required command not found: $1" >&2
    exit 1
  fi
}

# --pipeline-only runs the fetch and page generation, then stops before zola.
# The image build uses that so a later layer can rebuild the site without
# fetching again. Any other argument is passed through to `zola build`.
pipeline_only=0
zola_args=()
for arg in "$@"; do
  if [[ "$arg" == "--pipeline-only" ]]; then
    pipeline_only=1
  else
    zola_args+=("$arg")
  fi
done

need_cmd node
if [[ "$pipeline_only" -eq 0 ]]; then
  need_cmd zola
fi

echo "==> Fetching integration source pages"
node scripts/fetch-source-pages.mjs

echo "==> Parsing source pages"
node scripts/parse-source-pages.mjs

echo "==> Crawling NFDI news and success stories"
node scripts/crawl-nfdi-news.mjs --scope both

if [[ -z "${NOCODB_API_TOKEN:-}" && -f .env ]]; then
  dotenv_token="$(sed -n 's/^[[:space:]]*NOCODB_API_TOKEN[[:space:]]*=[[:space:]]*//p' .env | tail -n 1 | tr -d "\"'\r")"
  if [[ -n "${dotenv_token}" ]]; then
    export NOCODB_API_TOKEN="${dotenv_token}"
  fi
  unset dotenv_token
fi

INTEGRATION_PAGES_UPDATE=0
if [[ -n "${NOCODB_API_TOKEN:-}" ]]; then
  echo "==> Ensuring Incubators schema columns"
  node scripts/ensure-incubators-schema.mjs

  echo "==> Creating incubators missing from NocoDB"
  node scripts/push-source-pages-to-nocodb.mjs --apply

  echo "==> Creating PID use cases missing from NocoDB"
  node scripts/push-pid-use-cases-to-nocodb.mjs --apply

  echo "==> Syncing published integrations from public sources (source wins)"
  node scripts/patch-published-integrations.mjs --apply

  echo "==> Fetching NocoDB data"
  node scripts/fetch-nocodb-data.mjs
  echo "==> Syncing partner and institution logos"
  if [[ "${REFRESH_LOGOS:-}" == "1" ]]; then
    node scripts/sync-ref-directory.mjs --force
  else
    node scripts/sync-ref-directory.mjs
  fi
  INTEGRATION_PAGES_UPDATE=1
else
  if [[ -f static/data.json ]]; then
    echo "No NOCODB_API_TOKEN (env or .env) — using existing static/data.json" >&2
  else
    echo "No NOCODB_API_TOKEN (env or .env) and no static/data.json." >&2
    echo "Set NOCODB_API_TOKEN to fill incubator pages and logos." >&2
  fi
fi

if [[ -f static/data.json ]]; then
  echo "==> Caching partner logos into static/"
  node scripts/cache-partner-logos.mjs
else
  echo "==> No static/data.json — skipping partner logos." >&2
  echo "Set NOCODB_API_TOKEN to fill incubator pages and logos." >&2
fi

echo "==> Caching project fonts into static/"
node scripts/cache-fonts.mjs

if [[ -f static/data.json ]]; then
  echo "==> Generating integration pages"
  if [[ "${INTEGRATION_PAGES_UPDATE}" -eq 1 ]]; then
    node scripts/generate-incubator-pages.mjs --update
  else
    node scripts/generate-incubator-pages.mjs
  fi
else
  echo "==> No static/data.json — skipping integration pages." >&2
  echo "Set NOCODB_API_TOKEN to fill incubator pages and logos." >&2
fi

if [[ "$pipeline_only" -eq 1 ]]; then
  echo "==> Pipeline complete; site build skipped"
  exit 0
fi

echo "==> Building site with Zola"
if [[ ${#zola_args[@]} -gt 0 ]]; then
  zola build "${zola_args[@]}"
else
  zola build
fi
echo "==> Build complete"
