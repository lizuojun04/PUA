#!/usr/bin/env bash
set -euo pipefail

DEVICE="${1:?usage: phone-runner.sh <device id>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT/app"
flutter pub get >/dev/null
exec xcodebuild test -project ios/Runner.xcodeproj -scheme PhoneRunner -destination "id=$DEVICE" -allowProvisioningUpdates
