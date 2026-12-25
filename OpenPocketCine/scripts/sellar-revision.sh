#!/usr/bin/env bash
# Writes in the app which commit it was built from: the one in ../../REVISION, left there when the sources are
# copied without their history, or else the one git gives.
set -euo pipefail
plist="${TARGET_BUILD_DIR:?}/${INFOPLIST_PATH:?}"
rev="$(cat "${SRCROOT:?}/../../REVISION" 2>/dev/null || git -C "$SRCROOT" rev-parse --short=10 HEAD 2>/dev/null || echo unknown)"
for key in OPCSourceRevision OPCBuildIdentity; do
  /usr/libexec/PlistBuddy -c "Set :$key $rev" "$plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :$key string $rev" "$plist"
done
