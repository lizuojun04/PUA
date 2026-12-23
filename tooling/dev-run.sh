#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
APP="$ROOT/app"
PKG=io.github.ccch1mneyyy.dsh_app
APK="$APP/build/app/outputs/flutter-apk/app-arm64-debug.apk"

usage() { sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "dev-run: $*" >&2; exit 1; }

serial='' build=1 install=1 wifi=0
while (($#)); do
  case "$1" in
    -s) serial=${2:?-s needs a serial}; shift 2 ;;
    --attach) build=0 install=0; shift ;;
    --no-build) build=0; shift ;;
    --wifi) wifi=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

tools=${DSH_ANDROID_TOOLS:-/d/Tools/android}
flutter_home=${DSH_FLUTTER:-/d/Tools/flutter-3.47.7/flutter}
to_native() { if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi; }
if [[ -d $tools/sdk ]]; then
  JAVA_HOME=$(to_native "$tools/jdk-17")
  ANDROID_HOME=$(to_native "$tools/sdk")
  GRADLE_USER_HOME=$(to_native "$tools/gradle-home")
  export JAVA_HOME ANDROID_HOME GRADLE_USER_HOME ANDROID_SDK_ROOT=$ANDROID_HOME
  PATH="$tools/jdk-17/bin:$tools/sdk/platform-tools:$PATH"
fi
[[ -d $flutter_home/bin ]] && PATH="$flutter_home/bin:$PATH"
export PATH
if [[ -n ${WINDIR:-} ]]; then
  flutter() { flutter.bat "$@"; }
  export -f flutter
  py=${DSH_PYTHON:-$HOME/.workbuddy/binaries/python/envs/default/Scripts/python.exe}
  if [[ -x $py ]]; then
    export DSH_DEV_PY=$py
    python3() { "$DSH_DEV_PY" "$@"; }
    export -f python3
  fi
fi
command -v adb >/dev/null || die "adb not found"

devices() { adb devices | tr -d '\r' | awk 'NR > 1 && $2 == "device" { print $1 }'; }
if [[ -z $serial ]]; then
  found=$(devices)
  [[ -n $found ]] || die "no device: connect the phone, or pair it with adb pair"
  (($(wc -l <<<"$found") == 1)) || die "more than one device, pick with -s: $(tr '\n' ' ' <<<"$found")"
  serial=$found
fi

if ((wifi)); then
  ip=$(adb -s "$serial" shell ip route | awk '/ src / { for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1) }' | head -n 1 | tr -d '\r')
  [[ -n $ip ]] || die "the phone has no IP address: is Wi-Fi on?"
  adb -s "$serial" tcpip 5555 >/dev/null
  sleep 2
  adb connect "$ip:5555"
  serial="$ip:5555"
  for _ in 1 2 3 4 5; do
    grep -qxF "$serial" <<<"$(devices)" && break
    sleep 1
  done
  grep -qxF "$serial" <<<"$(devices)" ||
    die "cannot reach $serial over Wi-Fi: check the network and the phone's authorization prompt"
  echo "dev-run: on Wi-Fi as $serial; the cable can go"
fi
phone() { adb -s "$serial" "$@"; }

installed_since() {
  phone shell dumpsys package "$PKG" | sed -n 's/^ *firstInstallTime=//p' | head -n 1 | tr -d '\r'
}

if ((build)); then
  "$ROOT/tooling/build-apk.sh" --debug -f arm64 --keep-daemon
fi
if ((install)); then
  [[ -f $APK ]] || die "no debug APK at $APK: run without --no-build"
  before=$(installed_since)
  if ! phone install -r "$APK"; then
    die "install did not report success; the phone may already have updated. Reconnect and check the installed build before retrying. Is it signed with the phone's key (app/android/key.properties)? Never uninstall to get past this: the app's data goes with it."
  fi
  after=$(installed_since)
  [[ -z $before || $before == "$after" ]] || die "first install time moved ($before -> $after): the app was reinstalled"
fi
package=$(phone shell dumpsys package "$PKG" | tr -d '\r')
grep -Eq 'flags=\[.*DEBUGGABLE' <<<"$package" ||
  die "the build on the phone isn't a debug build: run without --attach"

(
  trap 'kill $(jobs -pr) 2>/dev/null || true; wait; exit 0' TERM
  sleep "${DSH_ATTACH_WAIT:-10}" &
  wait "$!"
  trap '' TERM
  phone shell am force-stop "$PKG"
  phone shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
) &
restart=$!
trap 'kill "$restart" 2>/dev/null || true' EXIT

cd "$APP"
name=$(sed -n 's/^ *versionName=\([^[:space:]]*\).*/\1/p' <<<"$package" | head -n 1)
code=$(sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' <<<"$package" | head -n 1)
exec_flutter=(flutter attach -d "$serial" --app-id "$PKG" "--dart-define=DSH_APP_VERSION=$name+$code")
"${exec_flutter[@]}"
