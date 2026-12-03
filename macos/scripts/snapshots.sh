#!/bin/bash
# Builds a locally signed copy under its own identifier, runs it with demo data, and collects a
# PNG of each main screen in macos/build/snapshots. Used to review the UI without screen recording.
# (A team-signed app's data folder can't be read by other tools, so this variant is signed ad hoc.)
set -euo pipefail
cd "$(dirname "$0")/.."
id=io.github.opencalendarcompanion.OpenCompanion.snapshots
xcodebuild -project OpenCompanion.xcodeproj -scheme OpenCompanion -configuration Debug -derivedDataPath build/snapshot-build \
  APP_BUNDLE_ID="$id" CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  APP_ENTITLEMENTS=OpenCompanion/OpenCompanion.entitlements WIDGET_ENTITLEMENTS=Config/Widgets.entitlements build | grep -E "error|\*\* " || true
out="$HOME/Library/Containers/$id/Data/tmp/snapshots"
rm -rf "$out" build/snapshots
open -n -W build/snapshot-build/Build/Products/Debug/OpenCompanion.app --args --demo --snapshot "$@"
mkdir -p build/snapshots
cp "$out"/* build/snapshots/
# Extra arguments are passed to the app: --real-time keeps the actual clock, --menu-only stops after the menu bar item.
# Don't leave this copy lying around: the system would list its (empty) widgets beside the real app's.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$lsregister" -u "$PWD/build/snapshot-build/Build/Products/Debug/OpenCompanion.app" >/dev/null 2>&1 || true
rm -rf build/snapshot-build/Build/Products
ls build/snapshots | wc -l
