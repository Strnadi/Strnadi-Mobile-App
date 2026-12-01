#!/bin/sh
set -eu

[ "$PLATFORM_NAME" = iphoneos ] || exit 0

# Flutter wraps native assets in a framework with its own default iOS minimum.
# The device library's Mach-O load command records the actual supported minimum.
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/onnxruntime.framework"
plist="$framework/Info.plist"
build_version=$(xcrun vtool -arch arm64 -show-build "$framework/onnxruntime")
minimum=$(printf '%s\n' "$build_version" | awk '$1 == "minos" {print $2}')
if ! printf '%s\n' "$minimum" | grep -Eq '^[0-9]+(\.[0-9]+){1,2}$'; then
  echo "error: Cannot read the iOS deployment target from $framework/onnxruntime" >&2
  exit 1
fi

declared=$(/usr/bin/plutil -extract MinimumOSVersion raw "$plist")
[ "$declared" != "$minimum" ] || exit 0

/usr/bin/plutil -replace MinimumOSVersion -string "$minimum" "$plist"
# Flutter signed the framework before embedding it. The plist is now different.
/usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" -- "$framework"
/usr/bin/codesign --verify --strict "$framework"
echo "ONNX Runtime framework minimum iOS corrected from $declared to $minimum"
