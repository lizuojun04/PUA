#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")"
base=$HOME/.pua
mkdir -p "$base"
if [ ! -x "$base/runtime/bin/node" ]; then
  tmp=$(mktemp -d "$base/runtime.XXXXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/pua-tools"
  tar -xJf node.tar.xz --strip-components=1 -C "$tmp"
  tar -xzf tools.tar.gz -C "$tmp/pua-tools"
  "$tmp/bin/node" --version
  mv -T "$tmp" "$base/runtime"
fi
"$base/runtime/bin/node" bin/pua.js update --id "$(cat version)"
"$base/bin/pua" server start
"$base/bin/pua" console
echo "PUA installed in $base. Run $base/bin/pua to connect."
