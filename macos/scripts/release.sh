#!/bin/bash
# Releases Open Companion for macOS. Two steps, so the published release can point at a
# commit that already contains everything the build changed:
#
#   scripts/release.sh build <notary-profile> <version>
#       Builds with your Developer ID, notarizes, staples, zips into macos/dist, writes the
#       signed update feed (appcast.xml), and updates the Homebrew cask's version and checksum
#       in packaging/open-companion.rb. Commit and push after this.
#
#   scripts/release.sh publish
#       Creates the GitHub release (tag macos-v<version>) at the current commit from what is
#       in macos/dist, and pushes the cask to the sirforce/homebrew-tap repository.
#
# Needs: Config/Signing.local.xcconfig with your team (see the .example beside it); a
# "Developer ID Application" certificate in your keychain; notarization credentials saved with
#   xcrun notarytool store-credentials <profile> --apple-id <you> --team-id <team>
# and the update-signing key in your keychain (made once with Sparkle's generate_keys).
# Release notes come from macos/RELEASE_NOTES.md.
set -euo pipefail

step="${1:-}"
cd "$(dirname "$0")/.."
repo=$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')
cask=packaging/open-companion.rb
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

case "$step" in
build)
  profile="${2:?Give the notarytool keychain profile name}"
  version="${3:?Give the version to release, e.g. 0.3.1}"
  [ -f Config/Signing.local.xcconfig ] || { echo "Config/Signing.local.xcconfig is missing; see Signing.local.xcconfig.example" >&2; exit 1; }
  project_version=$(grep -m1 "MARKETING_VERSION = " OpenCompanion.xcodeproj/project.pbxproj | sed -E 's/.*= (.*);/\1/')
  [ "$project_version" = "$version" ] || { echo "The project says $project_version; set MARKETING_VERSION to $version in the Xcode project first." >&2; exit 1; }

  identity="Developer ID Application"
  # Installed copies compare build numbers, so every release needs a larger one: the date and time.
  build_number=$(date +%Y%m%d%H%M)
  build=build/release
  app="$build/Build/Products/Release/OpenCompanion.app"
  rm -rf "$build/Build" dist
  mkdir -p dist

  xcodebuild -project OpenCompanion.xcodeproj -scheme OpenCompanion -configuration Release -derivedDataPath "$build" \
    OTHER_CODE_SIGN_FLAGS="--timestamp" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO CURRENT_PROJECT_VERSION="$build_number" build | grep -E "error|\*\* " || true
  [ -d "$app" ] || { echo "The build failed." >&2; exit 1; }

  # The updater framework arrives with its helper tools signed by its own project. Apple only
  # notarizes an app whose every executable is signed by you, so sign them, innermost first,
  # then the app again because its contents changed.
  sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
  sign() { codesign --force --sign "$identity" --options runtime --timestamp "$@" 2>&1 | grep -v "replacing existing signature" || true; }
  sign "$sparkle/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
  sign "$sparkle/Autoupdate"
  sign "$sparkle/Updater.app"
  sign "$app/Contents/Frameworks/Sparkle.framework"
  sign --preserve-metadata=entitlements "$app"
  codesign --verify --deep --strict "$app"

  ditto -c -k --keepParent "$app" dist/upload.zip
  xcrun notarytool submit dist/upload.zip --keychain-profile "$profile" --wait | grep -E "status:" | tail -1
  xcrun stapler staple "$app" | tail -1
  rm dist/upload.zip

  # Zip again so the copy people download carries the stapled ticket.
  zip="OpenCompanion-$version-macos.zip"
  ditto -c -k --keepParent "$app" "dist/$zip"
  spctl --assess --type execute --verbose "$app"

  # The feed: which version is newest, where to get it, and its signature.
  # Mac releases get their own tag prefix: tags starting with "v" trigger the Windows release build.
  "$build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" --account opencompanion \
    --download-url-prefix "https://github.com/$repo/releases/download/macos-v$version/" \
    --link "https://github.com/$repo" -o dist/appcast.xml dist
  grep -q "sparkle:edSignature" dist/appcast.xml || { echo "The update feed wasn't signed; is the update key in your keychain?" >&2; exit 1; }

  # Keep the Homebrew cask pointing at this exact zip.
  checksum=$(shasum -a 256 "dist/$zip" | cut -d' ' -f1)
  sed -i '' -E "s/^  version \".*\"/  version \"$version\"/; s/^  sha256 \".*\"/  sha256 \"$checksum\"/" "$cask"

  # The zip is the product. Remove the built app so the system doesn't register a second copy
  # (and a second set of widgets) beside the one installed in Applications.
  "$lsregister" -u "$PWD/$app" >/dev/null 2>&1 || true
  rm -rf "$build/Build/Products"

  echo "Built dist/$zip (version $version, build $build_number) and dist/appcast.xml."
  echo "Next: commit and push (packaging/open-companion.rb changed), then: scripts/release.sh publish"
  echo "To install it on this Mac: ditto -x -k dist/$zip /Applications"
  ;;

publish)
  version=$(sed -nE 's/^  version "(.*)"/\1/p' "$cask")
  zip="OpenCompanion-$version-macos.zip"
  tag="macos-v$version"
  [ -f "dist/$zip" ] && [ -f dist/appcast.xml ] || { echo "dist/$zip or dist/appcast.xml is missing; run the build step first." >&2; exit 1; }
  [ "$(shasum -a 256 "dist/$zip" | cut -d' ' -f1)" = "$(sed -nE 's/^  sha256 "(.*)"/\1/p' "$cask")" ] || { echo "dist/$zip doesn't match the checksum in $cask; rebuild." >&2; exit 1; }
  [ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so the release points at them." >&2; exit 1; }
  [ "$(git rev-parse HEAD)" = "$(git rev-parse '@{u}')" ] || { echo "Push first, so the release's commit exists on GitHub." >&2; exit 1; }

  gh release create "$tag" "dist/$zip" dist/appcast.xml --repo "$repo" --target "$(git rev-parse HEAD)" \
    --title "Open Companion $version for macOS" --notes-file RELEASE_NOTES.md
  echo "Published: https://github.com/$repo/releases/tag/$tag"

  # Now that the zip can be downloaded, point the Homebrew tap at it.
  tap_repo="${repo%%/*}/homebrew-tap"
  tap_dir=$(mktemp -d)
  if git clone -q "https://github.com/$tap_repo.git" "$tap_dir" 2>/dev/null; then
    mkdir -p "$tap_dir/Casks"
    { echo "# Generated by the release script in $repo; do not edit in the tap by hand."; cat "$cask"; } > "$tap_dir/Casks/open-companion.rb"
    git -C "$tap_dir" add -A
    if git -C "$tap_dir" diff --cached --quiet; then
      echo "The Homebrew tap already has this build."
    else
      git -C "$tap_dir" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -q -m "open-companion $version"
      git -C "$tap_dir" push -q origin HEAD && echo "Updated $tap_repo."
    fi
  else
    echo "Couldn't clone $tap_repo; copy $cask into its Casks folder by hand." >&2
  fi
  rm -rf "$tap_dir"
  ;;

*)
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
  ;;
esac
