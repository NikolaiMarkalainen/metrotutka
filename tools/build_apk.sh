#!/usr/bin/env bash
# Build a release APK to hand out, built for the backend and app key in
# app/config.local.json (copy app/config.example.json; never commit it).
#
#   tools/build_apk.sh            build into dist/
#   tools/build_apk.sh --install  also install it on a phone connected by USB
#
# The build number is the commit count, so every new build installs as an
# update over the previous one.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cfg=$root/app/config.local.json
install=false
[ "${1:-}" = "--install" ] && install=true

if [ ! -f "$cfg" ]; then
  echo "Missing app/config.local.json: copy app/config.example.json and fill it in." >&2
  exit 1
fi
if [ ! -f "$root/app/android/key.properties" ]; then
  echo "Missing app/android/key.properties: the release signing key (see README, Signing)." >&2
  exit 1
fi
command -v flutter >/dev/null || PATH="$HOME/development/flutter/bin:$PATH"

name=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$root/app/pubspec.yaml")
build=$(git -C "$root" rev-list --count HEAD)
commit=$(git -C "$root" rev-parse --short HEAD)
if [ -n "$(git -C "$root" status --porcelain -- app)" ]; then
  echo "Note: app/ has uncommitted changes; they are included in this build." >&2
fi

echo "Building Metrotutka $name ($build, $commit)..."
(cd "$root/app" && flutter build apk --release \
  --dart-define-from-file=config.local.json \
  --build-name="$name" --build-number="$build" \
  --dart-define=APP_VERSION="$name" --dart-define=APP_BUILD="$build")

mkdir -p "$root/dist"
out=$root/dist/metrotutka-$name-$build.apk
cp "$root/app/build/app/outputs/flutter-apk/app-release.apk" "$out"
echo "APK: $out"

if $install; then
  command -v adb >/dev/null || PATH="$HOME/Android/Sdk/platform-tools:$PATH"
  adb install -r "$out"
fi
