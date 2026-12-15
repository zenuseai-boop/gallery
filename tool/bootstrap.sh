#!/usr/bin/env bash
# Generates android/ + ios/ via `flutter create`, applies native Mochi Gallery
# overlay (Adaptive + Legacy App Icons, AndroidManifest permissions, MainActivity),
# patches Gradle minSdk & iOS Info.plist/AppIcon, and runs `flutter pub get`.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d android ] || [ ! -d ios ]; then
  flutter create --platforms=android,ios --org com.mochi --project-name mochi_gallery .
fi
rm -f test/widget_test.dart

# 1) Apply native Android overlay (icons, manifest, MainActivity.kt)
cp -R overlay/android/. android/

# 2) Patch Gradle + iOS Info.plist + iOS AppIcons
python3 tool/patch_platforms.py

flutter pub get
echo "Bootstrap complete. Next: flutter run  (or flutter build apk --release)"
