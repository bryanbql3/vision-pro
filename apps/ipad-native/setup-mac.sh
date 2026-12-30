#!/bin/bash
# Prepares a Mac for the iPad app, then builds it and runs its tests.
# Usage, from a clone of the repository:  bash apps/ipad-native/setup-mac.sh
set -euo pipefail
cd "$(dirname "$0")"

[ "$(uname)" = Darwin ] || { echo "This script runs on macOS only." >&2; exit 1; }

version=$(sw_vers -productVersion)
IFS=. read -r major minor _ <<< "$version.0.0"
if [ "$major" -lt 15 ] || { [ "$major" -eq 15 ] && [ "$minor" -lt 6 ]; }; then
  echo "macOS $version is too old: Xcode 26 needs macOS 15.6 or later." >&2
  echo "Use the GitHub Actions build instead (see README.md)." >&2
  exit 1
fi

if ! command -v brew >/dev/null; then
  for path in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$path" ]; then eval "$("$path" shellenv)"; fi
  done
fi
if ! command -v brew >/dev/null; then
  echo "Install Homebrew first (https://brew.sh), then run this script again." >&2
  exit 1
fi
command -v xcodegen >/dev/null || brew install xcodegen

if ! xcodebuild -version 2>/dev/null | grep -q '^Xcode 26\.'; then
  command -v xcodes >/dev/null || brew install xcodesorg/made/xcodes
  echo "Installing Xcode 26: Apple asks for your Apple Account, then for the Mac password."
  xcodes install --latest --select
  sudo xcodebuild -license accept
  sudo xcodebuild -runFirstLaunch
fi

simulator() {
  xcrun simctl list devices available | grep -E '^ +iPad' | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | tail -1
}
device=$(simulator || true)
if [ -z "$device" ]; then
  xcodebuild -downloadPlatform iOS
  device=$(simulator)
fi

xcodegen generate
xcodebuild -project VisionPro.xcodeproj -scheme VisionPro -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath build/sim \
  -parallel-testing-enabled NO test
echo "Ready: open $(pwd)/VisionPro.xcodeproj"
