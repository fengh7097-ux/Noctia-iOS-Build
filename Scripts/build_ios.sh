#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build Artifacts

xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcodebuild -project Noctia.xcodeproj -scheme Noctia -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath Build/Device \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  -quiet build 2>&1 | tee Build/device-build.log

app=Build/Device/Build/Products/Release-iphoneos/Noctia.app
find "$app" -name '*.framework' -print | tee -a Build/device-build.log
python3 Scripts/package_ipa.py "$app" Artifacts "$(git rev-parse HEAD)"
cp Noctia.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved Artifacts/Package.resolved
