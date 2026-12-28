# Encore Lite 0.5.5+store5 for RootHide

Unofficial experiment based on px86-dev/Encore-Lite at 45d16b3. The published package targets iphoneos-arm64e only. See [the changes and limits](../../docs/TWEAK.md#what-happens-on-ios-16). The widget polling change is also included.

## Build on macOS

Use Xcode with iPhoneOS and macOS SDKs, Python 3.9 or later and the macOS command line tools. Run from the repository root.

```sh
curl -fL https://repo.px86.dev/debs/dev.px86.encore-lite_0.5.5_iphoneos-arm64e.deb -o upstream.deb
bash scripts/store5/build.sh upstream.deb
shasum -a 256 build/store5/*.deb
```

The packaging script checks the upstream SHA-256, retains unchanged files from that package and replaces the controller, translations, installer hook and widget helper. It removes the old EncoreStore hook and updates removal instructions, metadata and checksums. Use a trusted upstream input. Changes in SDKs, linkers and signatures can change the package digest. In a second build, 72 of 73 payload files matched byte for byte. The widget helper had matching disassembly but different linker metadata, UUID and signature.

## Focused checks

```sh
mkdir -p build/store5
clang -fobjc-arc -Wall -Werror -framework Foundation tweak/tests/StoreVersion.m -o build/store5/test
build/store5/test
python3 tweak/tests/localization.py
```

A successful transfer does not establish that an app can launch, sign in or run every feature. Keep automatic updates off during a controlled test. To stop changing transfer requests, switch the override off in Encore Lite. This does not downgrade apps already updated.
