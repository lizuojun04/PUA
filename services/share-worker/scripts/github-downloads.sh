#!/usr/bin/env bash
set -euo pipefail

REPO=lizuojun04/PUA
DRY=0
case "${1:-}" in
  '') ;;
  --dry-run) DRY=1 ;;
  *) echo "usage: $0 [--dry-run]" >&2; exit 2 ;;
esac
cmd=(gh api --paginate "repos/$REPO/releases?per_page=100")
if [[ $DRY == 1 ]]; then
  echo "dry run: ${cmd[*]} | jq (release, published, asset, download_count)"
  exit 0
fi
command -v gh >/dev/null && command -v jq >/dev/null || { echo "github-downloads: needs gh and jq" >&2; exit 1; }
gh_() { if [[ -n "${GH_TOKEN_FILE:-}" ]]; then GH_TOKEN="$(tr -d '[:space:]' <"$GH_TOKEN_FILE")" gh "$@"; else gh "$@"; fi; }

gh_ "${cmd[@]:1}" | jq -s 'add // []' | jq -r '
  (["release", "published", "asset", "downloads"] | @tsv),
  (.[] | select(.draft | not) | . as $r
    | (.assets | sort_by(.name))[]
    | [$r.tag_name + (if $r.prerelease then " (pre)" else "" end), (($r.published_at // "") | .[0:10]), .name, (.download_count | tostring)] | @tsv),
  (["", "", "APKs in all", ([.[] | select(.draft | not) | .assets[] | select(.name | endswith(".apk")) | .download_count] | add // 0 | tostring)] | @tsv)
' | column -t -s $'\t'
