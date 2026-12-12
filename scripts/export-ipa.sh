#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APPLE_TEAM_ID:?Imposta APPLE_TEAM_ID con il Team ID del tuo account Apple Developer}"
bash scripts/test-ios.sh
xcodebuild archive -project FRB.xcodeproj -scheme FRB -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/FRB.xcarchive \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" -allowProvisioningUpdates
xcodebuild -exportArchive -archivePath build/FRB.xcarchive \
  -exportOptionsPlist Config/ExportOptions.plist -exportPath build/export -allowProvisioningUpdates
test -s build/export/FRB.ipa
echo "IPA esportata in build/export/FRB.ipa"

