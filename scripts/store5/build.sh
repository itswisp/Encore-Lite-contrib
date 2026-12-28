#!/bin/bash
set -eu
D="$PWD/build/store5"
mkdir -p "$D"
export SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos clang -arch arm64 -arch arm64e -miphoneos-version-min=16.0 -fobjc-arc -O2 -Wall -Werror -Wno-missing-field-initializers -framework Foundation -lz -dynamiclib -install_name /Library/MobileSubstrate/DynamicLibraries/EncoreInstaller.dylib tweak/installer/EncoreInstaller.m -o "$D/EncoreInstaller.dylib"
strip -x "$D/EncoreInstaller.dylib"
codesign -f -s - -i EncoreInstaller.dylib --timestamp=none "$D/EncoreInstaller.dylib"
xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=16.0 -mcpu=apple-a9 -fobjc-arc -O2 -Wall -Wno-deprecated-declarations -framework UIKit -framework Foundation -framework CoreGraphics -framework UserNotifications -framework WebKit -lz tweak/app/{EncoreLite,DecryptDay,Install}.m -o "$D/EncoreLite"
codesign -f -s - --entitlements tweak/app/entitlements.plist -i dev.px86.encorelite --timestamp=none "$D/EncoreLite"
for f in "$D/EncoreLite" "$D/EncoreInstaller.dylib"; do codesign --verify --all-architectures --strict "$f"; xcrun vtool -show-build "$f" | grep -E 'architecture|platform|minos'; done
unset SDKROOT
clang -target arm64-apple-ios16.0-macabi -isysroot "$(xcrun --show-sdk-path)" -mcpu=apple-a9 -O2 -Wall -Werror shims/widget-memory/encore-widget-memory.c -framework CoreFoundation -o "$D/widget-validated"
cp "$D/widget-validated" "$D/widget-memory"
PYTHONPATH=scripts python3 -B -c 'import apple_platform,pathlib; apple_platform.target_platform(pathlib.Path("build/store5/widget-memory"),device=True)'
codesign --force -s - --timestamp=none --entitlements tweak/package/widget-memory.plist -i encore-widget-memory "$D/widget-memory"
python3 scripts/store5/package.py "${1:?Pass the official 0.5.5 iphoneos-arm64e deb as the first argument}"
