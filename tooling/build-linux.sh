#!/usr/bin/env bash
# Native x86-64 release. See docs/design/desktop.md for the Jammy build baseline.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Build on x86_64 Linux.' >&2; exit 1; }
out=${PUA_OUT:-"$repo/dist"}
cache=$repo/runtime/.cache/linux
mkdir -p "$cache" "$out"
version=$(awk '/^version:/{split($2,a,"+");print a[1]}' app/pubspec.yaml)
build=${PUA_BUILD_NUMBER:-$(date +%m%d%H%M)}
name=PUA-$version-linux-x86_64
node=node-v24.22.3-linux-x64
runtime=$cache/runtime-20251108-x86_64
archive=$repo/runtime/.cache/node/v24.22.3/$node.tar.xz
id=io.github.lizuojun04.pua

fetch() {
  local file=$1 digest=$2 url=$3
  if [[ ! -f $file ]]; then
    mkdir -p "$(dirname "$file")"
    curl --fail --location --retry 3 --output "$file.part" "$url"
    echo "$digest  $file.part" | sha256sum --check
    mv "$file.part" "$file"
  fi
  echo "$digest  $file" | sha256sum --check
}

fetch "$runtime" 2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d \
  https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
fetch "$archive" 4f2b175a6d53a5c617a80dba2676238a0688cef28c6da4eba35c7d844e66fcfb \
  "https://nodejs.org/dist/v24.22.3/$node.tar.xz"

if [[ ${1:-} != --package-only ]]; then
  (cd app
   flutter pub get
   flutter build linux --release --no-pub --dart-define=DSH_APP_NAME=PUA \
     --dart-define=DSH_APP_WORDMARK=PUA --dart-define="DSH_APP_VERSION=$version+$build")
fi

temp=$(mktemp -d "$cache/stage-XXXXXX")
trap 'rm -rf "$temp"' EXIT
dir=$temp/PUA
mkdir -p "$dir/usr" "$dir/licenses"
cp -a app/build/linux/x64/release/bundle/. "$dir/usr/"
test -x "$dir/usr/pua"
# Flutter reuses the debug asset directory. Release runs the AOT library.
rm -f "$dir/usr/data/flutter_assets/kernel_blob.bin"
# Only ship declared skills, even if Flutter's incremental cache contains old files.
skills="$dir/usr/data/flutter_assets/assets/skills"
mv "$skills" "$temp/flutter-skills"
mkdir "$skills"
while read -r skill; do
  cp -r "app/$skill" "$skills/"
done < <(awk '$1 == "-" && $2 ~ /^assets\/skills\// {print $2}' app/pubspec.yaml)
hostAssets=$dir/usr/data/flutter_assets/packages/dsh_agent_host
test -f "$hostAssets/lib/agents/harness-registry.js"
# Incremental Flutter builds retain deleted JS files. Package the exact same
# Host tree as the CLI so both installers identify the same version.
mv "$hostAssets" "$temp/flutter-host"
mkdir "$hostAssets"
cp -r runtime/agent-host/{bin,lib,package.json} "$hostAssets/"
cp "$archive" "$dir/usr/data/node.tar.xz"
sdk=tooling/desktop/linux/mcp
# The account UI alone cannot export the verified CLI and OAuth links to AgentHub.
connectorPatches=(runtime/patches/{dsh-cli-account,dsh-mcp-client}.diff)
sdkId=$(cat "$sdk/package-lock.json" "${connectorPatches[@]}" | sha256sum | cut -c1-16)
if [[ ! -f $cache/tools-$sdkId.tar.gz ]]; then
  mkdir -p "$temp/tools"
  cp "$sdk"/package*.json "$temp/tools/"
  npm ci --prefix "$temp/tools" --legacy-peer-deps --ignore-scripts --no-audit --no-fund --prefer-offline
  for diff in "${connectorPatches[@]}"; do
    patch -d "$temp/tools" -p1 --batch --fuzz=0 < "$diff"
  done
  tar -C "$temp/tools" -czf "$cache/tools-$sdkId.tar.gz" .
fi
tui=runtime/pua-tui
target=x86_64-unknown-linux-musl
cargo build --release --locked --manifest-path "$tui/Cargo.toml" --target "$target" --target-dir "$tui/target"
# SSH already deploys this user-local archive. Include the renderer there so
# the server can use it without Cargo, dynamic libraries or a separate upload.
mkdir "$temp/tools-release"
tar xzf "$cache/tools-$sdkId.tar.gz" -C "$temp/tools-release"
install -m 755 "$tui/target/$target/release/pua-tui" "$temp/tools-release/"
tar czf "$dir/usr/data/tools.tar.gz" -C "$temp/tools-release" .
sdkId=$(printf %s "$sdkId$(sha256sum < "$temp/tools-release/pua-tui")" | sha256sum | cut -c1-16)
cp LICENSE "$dir/licenses/PUA"
tar -xJOf "$archive" "$node/LICENSE" > "$dir/licenses/Node"
cp "tooling/desktop/linux/$id.desktop" "$dir/"
cp "$dir/usr/data/flutter_assets/desktop/app_icon.png" "$dir/$id.png"
ln -s "$id.png" "$dir/.DirIcon"
sed "s/@NODE@/$node/g;s/@SDK@/$sdkId/g" tooling/desktop/linux/AppRun > "$dir/AppRun"
chmod +x "$dir/AppRun"
ln -s AppRun "$dir/pua"

# Keep the distro's desktop, GPU drivers and libc. Include optional tray and
# Secret Service libraries even on desktops that do not ship them by default.
root=${PUA_LINUX_SYSROOT:-}
lib=$dir/usr/lib
for entry in libayatana-appindicator3.so.1:libayatana-appindicator3-1 \
             libayatana-indicator3.so.7:libayatana-indicator3-7 \
             libayatana-ido3-0.4.so.0:libayatana-ido3-0.4-0 \
             libdbusmenu-glib.so.4:libdbusmenu-glib4 libdbusmenu-gtk3.so.4:libdbusmenu-gtk3-4 \
             libsecret-1.so.0:libsecret-1-0; do
  so=${entry%:*}
  pkg=${entry#*:}
  cp -L "$root/usr/lib/x86_64-linux-gnu/$so" "$lib/"
  cp -L "$root/usr/share/doc/$pkg/copyright" "$dir/licenses/$pkg"
  patchelf --set-rpath '$ORIGIN' "$lib/$so"
done
# CMake copies plugin binaries directly, including development search paths.
# The Android-only Java bridge is pulled in transitively if a build JDK
# is present. It depends on that machine's private JVM installation.
rm -f "$lib/libdartjni.so"
for plugin in "$lib"/*_plugin.so "$lib/libpua_video.so"; do
  patchelf --set-rpath '$ORIGIN' "$plugin"
done
# Catch accidental builds against the packaging computer's newer libc.
versions=$(readelf --version-info "$dir/usr/pua" "$lib"/*.so* | grep -oE 'GLIBC(XX)?_[0-9.]+' | sort -Vu)
for maximum in GLIBC_2.35 GLIBCXX_3.4.30; do
  actual=$(grep "^${maximum%_*}_" <<< "$versions" | tail -1)
  if ! printf '%s\n' "$actual" "$maximum" | sort -VC; then
    echo "$actual exceeds Ubuntu 22.04's $maximum. Build on Jammy or set PUA_LINUX_SYSROOT." >&2
    exit 1
  fi
done
if ldd "$dir/usr/pua" | grep 'not found'; then
  echo 'Missing runtime libraries' >&2
  exit 1
fi

tar -C "$temp" -cf - PUA | gzip -6 > "$temp/$name.tar.gz"
mksquashfs "$dir" "$temp/rootfs" -quiet -no-progress -root-owned -noappend -comp zstd -b 1M
cat "$runtime" "$temp/rootfs" > "$temp/$name.AppImage"
chmod +x "$temp/$name.AppImage"
mv "$temp/$name."{tar.gz,AppImage} "$out/"
(cd "$out" && sha256sum "$name."{AppImage,tar.gz} > "$name.sha256" && ls -lh "$name."*)

# The same Node runtime and connectors, without Flutter or a system package manager.
cli=pua-cli-$version-linux-x86_64
mkdir "$temp/pua-cli"
cp -r runtime/agent-host/{bin,lib,package.json,LICENSE,README.md} "$temp/pua-cli/"
cp "$dir/usr/data/"{node.tar.xz,tools.tar.gz} "$temp/pua-cli/"
install -m 755 tooling/desktop/linux/install-cli.sh "$temp/pua-cli/install.sh"
echo "$version+$build" > "$temp/pua-cli/version"
tar -C "$temp" -czf "$temp/$cli.tar.gz" pua-cli
mv "$temp/$cli.tar.gz" "$out/"
(cd "$out" && sha256sum "$cli.tar.gz" > "$cli.sha256" && ls -lh "$cli.tar.gz")
