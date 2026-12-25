#!/usr/bin/env bash
# Puts your bundle identifier and Apple team in the project and generates it.
#   ./setup.sh com.yourname.multiview YOURTEAMID
set -euo pipefail
cd "$(dirname "$0")"
[[ "${1:-}" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ && "${2:-}" =~ ^[A-Z0-9]{10}$ ]] || {
  sed -n '2,3s/^# \{0,3\}//p' "$0"; echo "The team is the ten-character ID in developer.apple.com, Membership." >&2; exit 2; }
[[ "$2" != YOURTEAMID ]] || { echo "Put your own team ID instead of YOURTEAMID." >&2; exit 2; }
command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }
yml=OpenPocketCine/ios/project.yml
watch=OpenPocketCine/ios/OpenPocketCineWatch/Info.plist
old=$(sed -nE 's/^ +PRODUCT_BUNDLE_IDENTIFIER: (.+)\.watch$/\1/p' "$yml")
[[ -n "$old" ]] || { echo "Could not find the current identifier. Run: git checkout $yml $watch" >&2; exit 1; }
BUNDLE=$1 TEAM=$2 OLD=$old perl -pi -e 's/\Q$ENV{OLD}\E(?![A-Za-z0-9-])/$ENV{BUNDLE}/g; s/(DEVELOPMENT_TEAM: ").*?"/$1$ENV{TEAM}"/' "$yml" "$watch"
(cd OpenPocketCine/ios && xcodegen generate)
echo "Ready. Open OpenPocketCine/ios/OpenPocketCine.xcodeproj"
