#!/bin/bash
# build-dmg.sh - Build the KBPulse app (with the embedded kbpulse CLI) and,
# unless asked for the app alone, package it as a DMG. One architecture per
# run, because the app and the embedded CLI must ship the same slice.
# Usage: ./build-dmg.sh [app|dmg] [release|debug] [arm64|x86_64]
# The architecture also comes from the ARCH environment variable. Without it
# both architectures are built, one after the other.

set -euo pipefail

USAGE="Usage: ./build-dmg.sh [app|dmg] [release|debug] [arm64|x86_64]"

MODE="dmg"
if [[ "${1:-}" == "app" || "${1:-}" == "dmg" ]]; then
	MODE="$1"
	shift
fi

CONFIGURATION="Release"
ARCH="${ARCH:-}"
for arg in "$@"; do
	arg="$(printf '%s' "$arg" | tr '[:upper:]' '[:lower:]')"
	case "$arg" in
		release) CONFIGURATION="Release" ;;
		debug) CONFIGURATION="Debug" ;;
		arm64 | x86_64) ARCH="$arg" ;;
		*)
			echo "$USAGE" >&2
			exit 1
			;;
	esac
done

# A hand run without an architecture builds each slice in turn. The Makefile
# always names the architecture, so this path is for the terminal only.
if [[ -z "$ARCH" ]]; then
	for arch in arm64 x86_64; do
		ARCH="$arch" "$0" "$MODE" "$CONFIGURATION"
	done
	echo "Build complete!"
	exit 0
fi

PROJECT_ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KBPulse"
APP_BUNDLE="$PROJECT_ROOT/build/$APP_NAME-$ARCH.app"
DMG_PATH="$PROJECT_ROOT/build/$APP_NAME-$ARCH.dmg"

echo "=== KBPulse Build Script ==="
echo "Building $APP_NAME ($CONFIGURATION, $ARCH)…"

# SwiftPM builds the app and the embedded CLI. The CLI product is named
# KBPulseCLI because a lowercase kbpulse product collides with the app
# product on the case-insensitive filesystem; the bundle copy below takes
# the runtime name kbpulse. Build first: --show-bin-path does not build.
SWIFT_CONFIG=()
if [ "$CONFIGURATION" = "Release" ]; then
	SWIFT_CONFIG=(-c release)
fi
swift build --package-path "$PROJECT_ROOT" "${SWIFT_CONFIG[@]+"${SWIFT_CONFIG[@]}"}" --arch "$ARCH" --scratch-path "$PROJECT_ROOT/.build/build-$ARCH"
BIN_PATH="$(swift build --package-path "$PROJECT_ROOT" "${SWIFT_CONFIG[@]+"${SWIFT_CONFIG[@]}"}" --arch "$ARCH" --scratch-path "$PROJECT_ROOT/.build/build-$ARCH" --show-bin-path)"

APP_BINARY="$BIN_PATH/$APP_NAME"
CLI_BINARY="$BIN_PATH/KBPulseCLI"
if [ ! -x "$APP_BINARY" ]; then
	echo "Error: built app executable not found at $APP_BINARY" >&2
	exit 1
fi
if [ ! -x "$CLI_BINARY" ]; then
	echo "Error: built kbpulse CLI not found at $CLI_BINARY" >&2
	exit 1
fi

# Assemble the bundle by hand: binaries, the static Info.plist with the
# release version stamped in when the Makefile names one, and the compiled
# asset catalog and icon.
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Helpers" "$APP_BUNDLE/Contents/Resources"
cp "$APP_BINARY" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$CLI_BINARY" "$APP_BUNDLE/Contents/Helpers/kbpulse"
cp "$PROJECT_ROOT/KBPulseApp/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -n "${MARKETING_VERSION:-}" ]; then
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $MARKETING_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi
if [ -n "${CURRENT_PROJECT_VERSION:-}" ]; then
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $CURRENT_PROJECT_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"
xcrun actool "$PROJECT_ROOT/KBPulseApp/Assets.xcassets" "$PROJECT_ROOT/KBPulseApp/AppIcon.icon" \
	--compile "$APP_BUNDLE/Contents/Resources" \
	--output-partial-info-plist "$APP_BUNDLE/Contents/Resources/actool-partial.plist" \
	--platform macosx --minimum-deployment-target 15.0 --target-device mac \
	--app-icon AppIcon --include-all-app-icons > /dev/null
rm -f "$APP_BUNDLE/Contents/Resources/actool-partial.plist"
echo "App bundle: $APP_BUNDLE"

# The runner may build every slice of the machine, so check the slice the app
# and the embedded CLI carry instead of trusting the build settings.
APP_EXECUTABLE="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
HELPER="$APP_BUNDLE/Contents/Helpers/kbpulse"
APP_ARCHS="$(lipo -archs "$APP_EXECUTABLE")"
HELPER_ARCHS="$(lipo -archs "$HELPER")"
if [[ "$APP_ARCHS" != "$ARCH" ]]; then
	echo "Error: the app executable carries $APP_ARCHS, not $ARCH." >&2
	exit 1
fi
if [[ "$HELPER_ARCHS" != "$APP_ARCHS" ]]; then
	echo "Error: the embedded kbpulse carries $HELPER_ARCHS, but the app carries $APP_ARCHS." >&2
	exit 1
fi
echo "Architecture: $APP_ARCHS (app and kbpulse)"

# Ad-hoc sign the bundle, including the embedded CLI helper, so the copy in
# /Applications is a valid target for the system.
codesign --force --deep --sign - --options runtime "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
echo "Signed ad-hoc: $APP_BUNDLE"

if [ "$MODE" = "app" ]; then
	echo "Build complete!"
	exit 0
fi

# Create the DMG from a staging folder containing the app and the usual
# drag-to-Applications shortcut.
DMG_TEMP="$PROJECT_ROOT/build/dmg_temp-$ARCH"
rm -rf "$DMG_TEMP"
mkdir -p "$DMG_TEMP"
cp -R "$APP_BUNDLE" "$DMG_TEMP/KBPulse.app"
ln -s /Applications "$DMG_TEMP/Applications"

echo "Creating DMG…"
rm -f "$DMG_PATH"
hdiutil create -volname "$APP_NAME" \
	-srcfolder "$DMG_TEMP" \
	-ov -format UDZO \
	"$DMG_PATH"

rm -rf "$DMG_TEMP"

echo "DMG created at $DMG_PATH"
echo "Size: $(du -h "$DMG_PATH" | cut -f1)"

if codesign --verify --deep "$APP_BUNDLE" 2>/dev/null; then
	echo "Code signature valid"
else
	echo "No code signature (expected for an unsigned build)"
fi

echo "Build complete!"