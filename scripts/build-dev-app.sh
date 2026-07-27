#!/usr/bin/env bash
# Build "Muxy Dev" — a self-signed, side-by-side bundle for local development.
#
# Differences from build-release.sh, all deliberate:
#   - debug configuration (fast incremental rebuilds)
#   - bundle id com.muxy.app.dev, so LaunchServices and UserDefaults stay separate
#   - Sparkle auto-update stripped, so the dev build can never update itself
#   - its own Application Support directory, so it cannot corrupt the installed app's
#     workspaces.json (which has no schema version and would silently drop new fields)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_NAME="Muxy Dev"
BUNDLE_ID="com.muxy.app.dev"
STATE_DIR="${MUXY_DEV_STATE_DIR:-$HOME/Library/Application Support/Muxy Dev}"
INSTALL_DIR="${MUXY_DEV_INSTALL_DIR:-/Applications}"
APP_BUNDLE="$PROJECT_ROOT/.build/dev/$APP_NAME.app"
INSTALLED_APP="$INSTALL_DIR/$APP_NAME.app"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
if [[ ! -d "$DEVELOPER_DIR" ]]; then
    echo "Error: DEVELOPER_DIR not found: $DEVELOPER_DIR" >&2
    echo "       Full Xcode is required (actool). Override with DEVELOPER_DIR=..." >&2
    exit 1
fi

cd "$PROJECT_ROOT"

echo "==> Building (debug)"
swift build --product Muxy
swift build --product MuxyExtensionHost
swift build --product muxy-hook
SPM_BUILD_DIR=$(swift build --show-bin-path)

echo "==> Quitting $APP_NAME if running"
# Ask politely, then escalate. Matches on bundle id so the production app is never touched.
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
for _ in $(seq 1 20); do
    pgrep -f "$INSTALLED_APP/Contents/MacOS/Muxy" >/dev/null 2>&1 || break
    sleep 0.25
done
pkill -f "$INSTALLED_APP/Contents/MacOS/Muxy" >/dev/null 2>&1 || true

echo "==> Assembling $APP_NAME.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"

cp "$SPM_BUILD_DIR/Muxy" "$APP_BUNDLE/Contents/MacOS/Muxy"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP_BUNDLE/Contents/MacOS/Muxy" 2>/dev/null || true
cp "$SPM_BUILD_DIR/MuxyExtensionHost" "$APP_BUNDLE/Contents/MacOS/MuxyExtensionHost"
cp "$SPM_BUILD_DIR/muxy-hook" "$APP_BUNDLE/Contents/MacOS/muxy-hook"

RESOURCE_BUNDLE="$SPM_BUILD_DIR/Muxy_Muxy.bundle"
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
    echo "Error: resource bundle missing at $RESOURCE_BUNDLE (run scripts/setup.sh?)" >&2
    exit 1
fi
cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE/Contents/Resources/Muxy_Muxy.bundle"

cp "$PROJECT_ROOT/Muxy/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
PLIST="$APP_BUNDLE/Contents/Info.plist"
# PlistBuddy syntax differs between the two verbs: `Set <key> <value>` takes no type,
# `Add <key> <type> <value>` requires one. Passing Add-style args to Set writes the
# literal word "string" into the value.
plist_set() { # <key> <type> <value>
    local key="$1" type="$2" value="$3"
    /usr/libexec/PlistBuddy -c "Set $key $value" "$PLIST" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add $key $type $value" "$PLIST" >/dev/null
}

plist_set ":CFBundleIdentifier" string "$BUNDLE_ID"
plist_set ":CFBundleName" string "$APP_NAME"
plist_set ":CFBundleDisplayName" string "$APP_NAME"
plist_set ":CFBundleShortVersionString" string "0.0.0-dev"
plist_set ":CFBundleVersion" string "$(date +%Y%m%d%H%M%S)"

# Point this build at its own state so it cannot write the installed app's files.
/usr/libexec/PlistBuddy -c ":LSEnvironment" "$PLIST" >/dev/null 2>&1 \
    || /usr/libexec/PlistBuddy -c "Add :LSEnvironment dict" "$PLIST"
plist_set ":LSEnvironment:MUXY_APPLICATION_SUPPORT_DIRECTORY" string "$STATE_DIR"

# Sparkle must never run here: a dev build that self-updates would replace itself with
# the public release.
/usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "$PLIST" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Delete :SUPublicEDKey" "$PLIST" >/dev/null 2>&1 || true
plist_set ":SUEnableAutomaticChecks" bool false
plist_set ":SUAutomaticallyUpdate" bool false

SPARKLE_FRAMEWORK="$PROJECT_ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ -d "$SPARKLE_FRAMEWORK" ]]; then
    cp -R "$SPARKLE_FRAMEWORK" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
fi

"$SCRIPT_DIR/create-icns.sh" "$APP_BUNDLE/Contents/Resources/AppIcon.icns" >/dev/null 2>&1 || true

echo "==> Seeding state from the installed app (first run only)"
PROD_STATE="$HOME/Library/Application Support/Muxy"
if [[ ! -d "$STATE_DIR" && -d "$PROD_STATE" ]]; then
    mkdir -p "$STATE_DIR"
    # Copy state, but never the live socket or generated caches.
    rsync -a --exclude 'muxy.sock' --exclude 'muxy-dev.sock' --exclude '*.log' \
        "$PROD_STATE/" "$STATE_DIR/"
    echo "    seeded $STATE_DIR from $PROD_STATE"
    # Seed UserDefaults too — they are keyed by bundle id, so they do not carry over.
    PROD_PREFS="$HOME/Library/Preferences/com.muxy.app.plist"
    if [[ -f "$PROD_PREFS" ]]; then
        cp "$PROD_PREFS" "$HOME/Library/Preferences/$BUNDLE_ID.plist"
        defaults read "$BUNDLE_ID" >/dev/null 2>&1 || true
        echo "    seeded preferences for $BUNDLE_ID"
    fi
else
    echo "    $STATE_DIR already exists, leaving it alone"
fi

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null

echo "==> Installing to $INSTALLED_APP"
rm -rf "$INSTALLED_APP"
cp -R "$APP_BUNDLE" "$INSTALLED_APP"
# Refresh LaunchServices so the new bundle id is registered immediately.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "$INSTALLED_APP" >/dev/null 2>&1 || true

echo "==> Done: $INSTALLED_APP"
if [[ "${1:-}" == "--run" || "${MUXY_DEV_AUTORUN:-}" == "1" ]]; then
    echo "==> Launching"
    open "$INSTALLED_APP"
fi
