#!/usr/bin/env bash
#   CF_API_BASE   default https://api.cloudflare.com/client/v4 (tests point it elsewhere)
set -euo pipefail

usage() { echo "usage: CF_TOKEN_FILE=<file> $0 [--days N] [--dry-run]" >&2; exit 2; }
DAYS=14
DRY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --days) [[ "${2:-}" =~ ^[1-9][0-9]?$ ]] || usage; DAYS=$2; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    *) usage ;;
  esac
done

cd "$(dirname "$0")/.."
die() { echo "stats: $*" >&2; exit 1; }
API=${CF_API_BASE:-https://api.cloudflare.com/client/v4}
source scripts/cloudflare.sh
real_id "$ACCOUNT" || die "no Cloudflare account id: set CF_ACCOUNT_ID or write it to $ACCOUNT_FILE"
if [[ $DRY == 0 ]]; then
  [[ -r "${CF_TOKEN_FILE:-}" && -s "${CF_TOKEN_FILE:-}" ]] || die "set CF_TOKEN_FILE to a token that can read Account Analytics"
  command -v curl >/dev/null && command -v python3 >/dev/null || die "needs curl and python3"
fi

SPAN=$((DAYS + 1))
USAGE_SPAN=$((DAYS + 22))
declare -A SQL
SQL[downloads]="SELECT blob1 AS day, blob2 AS route, blob3 AS version, blob4 AS country, blob5 AS device,
  SUM(_sample_interval) AS n
FROM dshgo_downloads
WHERE timestamp > NOW() - INTERVAL '$SPAN' DAY
GROUP BY day, route, version, country, device
FORMAT JSON"
SQL[checks]="SELECT blob1 AS day, blob2 AS device, blob3 AS app, blob4 AS abi,
  SUM(_sample_interval) AS n
FROM dshgo_checks
WHERE timestamp > NOW() - INTERVAL '$SPAN' DAY
GROUP BY day, device, app, abi
FORMAT JSON"
SQL[usage]="SELECT blob1 AS day, blob2 AS device, blob3 AS app, blob4 AS abi, blob5 AS maker, blob6 AS lang, blob7 AS engine,
  blob8 AS model, blob9 AS rom,
  max(double1) AS build, max(double2) AS sdk, max(double3) AS turns, max(double4) AS voice, max(double5) AS phone,
  max(double6) AS share, max(double7) AS gen, max(double8) AS plugins,
  max(double9) AS v, max(double10) AS tavern, max(double11) AS room, max(double12) AS calls,
  max(double13) AS tok_in, max(double14) AS tok_out
FROM dshgo_usage
WHERE timestamp > NOW() - INTERVAL '$USAGE_SPAN' DAY
GROUP BY day, device, app, abi, maker, lang, engine, model, rom
FORMAT JSON"

if [[ $DRY == 1 ]]; then
  echo "dry run: POST $API/accounts/$ACCOUNT/analytics_engine/sql (Authorization from CF_TOKEN_FILE), one query each:"
  for name in downloads checks usage; do printf '\n-- %s\n%s\n' "$name" "${SQL[$name]}"; done
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
for name in downloads checks usage; do
  code=$(curl -sS --retry 3 -o "$TMP/$name.json" -w '%{http_code}' -X POST \
    -H @<(printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' <"$CF_TOKEN_FILE")") \
    --data-binary "${SQL[$name]}" "$API/accounts/$ACCOUNT/analytics_engine/sql") || die "can't reach $API"
  if [[ "$code" != 200 ]]; then
    if [[ "$code" == 400 || "$code" == 422 ]] &&
      grep -Eqi 'unknown table|(table|dataset) [^[:space:]]+ (does not exist|not found)' "$TMP/$name.json"; then echo '{"data":[]}' >"$TMP/$name.json"
    else die "$name: HTTP $code: $(head -c 300 "$TMP/$name.json")"
    fi
  fi
done
python3 scripts/stats-report.py "$TMP" "$DAYS" "${STATS_TODAY:-}"
