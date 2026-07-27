#!/usr/bin/env bash
# Watch Swift sources and rebuild/reinstall/relaunch "Muxy Dev" on every change.
#
# No external watcher dependency (no fswatch/entr): fingerprints source mtimes and
# polls. Debounced so a burst of saves triggers one rebuild, not N.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

POLL_SECONDS="${MUXY_DEV_POLL:-1}"
DEBOUNCE_SECONDS="${MUXY_DEV_DEBOUNCE:-2}"

WATCH_PATHS=(Muxy MuxyShared MuxyServer MuxyHookKit MuxyHookBridge MuxyExtensionHost GhosttyKit Package.swift)

fingerprint() {
    find "${WATCH_PATHS[@]}" \
        -type f \( -name '*.swift' -o -name '*.plist' -o -name '*.h' \) \
        -not -path '*/.build/*' \
        -exec stat -f '%m %N' {} + 2>/dev/null | sort | md5
}

rebuild() {
    echo ""
    echo "──────── $(date '+%H:%M:%S') change detected, rebuilding ────────"
    if "$SCRIPT_DIR/build-dev-app.sh" --run; then
        echo "──────── $(date '+%H:%M:%S') ready ────────"
    else
        # Never exit the loop on a compile error — the next save should retry.
        echo "──────── $(date '+%H:%M:%S') BUILD FAILED (watching for the fix) ────────" >&2
    fi
}

echo "Watching ${WATCH_PATHS[*]}"
echo "Ctrl-C to stop."
last="$(fingerprint)"

while true; do
    sleep "$POLL_SECONDS"
    current="$(fingerprint)"
    [[ "$current" == "$last" ]] && continue

    # Debounce: wait for writes to settle before building.
    while true; do
        sleep "$DEBOUNCE_SECONDS"
        settled="$(fingerprint)"
        [[ "$settled" == "$current" ]] && break
        current="$settled"
    done

    last="$current"
    rebuild || true
done
