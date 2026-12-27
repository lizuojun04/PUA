#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")"
base=$HOME/.pua
mkdir -p "$base/bin"
if [ ! -x "$base/runtime/bin/node" ]; then
  tmp=$(mktemp -d "$base/runtime.XXXXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/pua-tools"
  tar -xJf tools.tar.xz -C "$tmp/pua-tools" &
  tools_pid=$!
  tar -xJf node.tar.xz --strip-components=1 -C "$tmp" || { wait "$tools_pid"; exit 1; }
  wait "$tools_pid"
  "$tmp/bin/node" --version
  mv -T "$tmp" "$base/runtime"
else
  tools="$base/runtime/pua-tools"
  mkdir -p "$tools"
  renderer=$(mktemp "$tools/.pua-tui.XXXXXXXX")
  trap 'rm -f "$renderer"' EXIT
  tar -xOJf tools.tar.xz ./pua-tui > "$renderer"
  chmod 700 "$renderer"
  mv -Tf "$renderer" "$tools/pua-tui"
fi
trap - EXIT
# Local launches and SSH transfers must use the same renderer.
ln -sfnT ../runtime/pua-tools/pua-tui "$base/bin/pua-tui"
"$base/runtime/bin/node" bin/pua.js update --id "$(cat version)"
"$base/bin/pua" server start
"$base/bin/pua" console
echo "PUA installed in $base. Run $base/bin/pua to connect."
