#!/usr/bin/env bash
# Builds Photo Updater in Release and installs it into /Applications.
#
# Usage: scripts/install.sh [--no-open]
#
# Environment:
#   DEVELOPMENT_TEAM  Your Apple team ID. When set, the app is signed with your
#                     Apple Development certificate, so macOS remembers the
#                     Photos permission across rebuilds. When unset, the app is
#                     signed ad hoc: it runs only on this Mac, and macOS may ask
#                     for Photos access again after each rebuild.
#   INSTALL_DIR       Where to install (default: /Applications).
set -euo pipefail

APP_NAME="PhotoUpdater"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
OPEN_AFTER=1

for arg in "$@"; do
    case "$arg" in
        --no-open) OPEN_AFTER=0 ;;
        -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
    esac
done

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

if ! command -v xcodebuild >/dev/null; then
    echo "xcodebuild not found. Install Xcode from the App Store first." >&2
    exit 1
fi
if ! command -v xcodegen >/dev/null; then
    echo "xcodegen not found. Install it with: brew install xcodegen" >&2
    exit 1
fi

echo "==> Generating Xcode project"
xcodegen generate --quiet

SIGNING_ARGS=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    echo "==> Building Release (signed for team $DEVELOPMENT_TEAM)"
    SIGNING_ARGS+=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" "-allowProvisioningUpdates")
else
    echo "==> Building Release (ad-hoc signed; set DEVELOPMENT_TEAM to sign with your team)"
    SIGNING_ARGS+=("CODE_SIGN_IDENTITY=-")
fi

xcodebuild \
    -project "$APP_NAME.xcodeproj" \
    -scheme "$APP_NAME" \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath build \
    -quiet \
    "${SIGNING_ARGS[@]}" \
    build

BUILT_APP="build/Build/Products/Release/$APP_NAME.app"
DEST_APP="$INSTALL_DIR/$APP_NAME.app"

if pgrep -xq "$APP_NAME"; then
    echo "==> Quitting the running copy"
    osascript -e "tell application id \"com.symplany.PhotoUpdater\" to quit" || true
    for _ in {1..20}; do pgrep -xq "$APP_NAME" || break; sleep 0.25; done
fi

echo "==> Installing to $DEST_APP"
mkdir -p "$INSTALL_DIR"
rm -rf "$DEST_APP"
ditto "$BUILT_APP" "$DEST_APP"

if [[ "$OPEN_AFTER" == 1 ]]; then
    open "$DEST_APP"
fi
echo "==> Done"
