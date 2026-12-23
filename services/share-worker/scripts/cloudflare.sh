# shellcheck shell=bash

ACCOUNT_FILE=${CF_ACCOUNT_ID_FILE:-$HOME/keys/dshgo-cloudflare-account-id}
KV_ID_FILE=${CF_KV_QUOTA_ID_FILE:-$HOME/keys/dshgo-cloudflare-kv-quota-id}

wrangler_json() {
  python3 - <<'PY'
import json, re, sys
text = open("wrangler.jsonc", encoding="utf-8").read()
text = re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/', lambda m: m.group(0) if m.group(0).startswith('"') else "", text, flags=re.S)
json.dump(json.loads(re.sub(r",(\s*[}\]])", r"\1", text)), sys.stdout)
PY
}

cf_id() {
  if [[ -n "$1" ]]; then printf '%s' "$1"
  elif [[ -r "$2" ]]; then tr -d '[:space:]' <"$2"
  else wrangler_json | jq -r "$3 // empty"
  fi
}
ACCOUNT=$(cf_id "${CF_ACCOUNT_ID:-}" "$ACCOUNT_FILE" .account_id)
KV_ID=$(cf_id "${CF_KV_QUOTA_ID:-}" "$KV_ID_FILE" '.kv_namespaces[] | select(.binding == "QUOTA") | .id')

real_id() { [[ "$1" =~ ^[0-9a-f]{32}$ && "$1" != 00000000000000000000000000000000 ]]; }

wrangler_config() {
  WRANGLER_CONFIG=$(CF_ACCOUNT_ID="$ACCOUNT" CF_KV_QUOTA_ID="$KV_ID" ANALYTICS="${ANALYTICS:-1}" \
    node scripts/wrangler-config.mjs --host "${1:-}") || return
  trap 'rm -f "$WRANGLER_CONFIG"' EXIT
}

wr() {
  CLOUDFLARE_API_TOKEN="$(cat "$CF_TOKEN_FILE")" CLOUDFLARE_ACCOUNT_ID="$ACCOUNT" WRANGLER_SEND_METRICS=false \
    npx wrangler "$@" --config "$WRANGLER_CONFIG"
}
