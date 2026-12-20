#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")"
base=$HOME/.pua
mkdir -p "$base/bin"
# Existing hosts keep their private Node and connector dependencies.
renderer=$(mktemp "$base/bin/.pua-tui.XXXXXXXX")
trap 'rm -f "$renderer"' EXIT
tar -xOzf tools.tar.gz ./pua-tui > "$renderer"
chmod 700 "$renderer"
mv -f "$renderer" "$base/bin/pua-tui"
trap - EXIT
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
