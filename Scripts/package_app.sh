#!/usr/bin/env bash
set -euo pipefail

CALLER_PWD="$(pwd)"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

CONF="release"
OUTPUT_DIR="$ROOT"
CUSTOM_OUTPUT=0
CREATE_ZIP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    debug|release)
      CONF="$1"
      shift
      ;;
    --output)
      if [[ $# -lt 2 || -z "${2//[[:space:]]/}" || "$2" == -* ]]; then
        echo "Error: --output requires a non-empty directory path." >&2
        exit 2
      fi
      OUTPUT_DIR="$2"
      CUSTOM_OUTPUT=1
      shift 2
      ;;
    --output=*)
      OUTPUT_DIR="${1#--output=}"
      if [[ -z "${OUTPUT_DIR//[[:space:]]/}" ]]; then
        echo "Error: --output requires a non-empty directory path." >&2
        exit 2
      fi
      CUSTOM_OUTPUT=1
      shift
      ;;
    --zip)
      CREATE_ZIP=1
      shift
      ;;
    -h|--help)
      echo "Usage: ./Scripts/package_app.sh [debug|release] [--output <dir>] [--zip]"
      exit 0
      ;;
    *)
      echo "Error: Unknown argument '$1'." >&2
      echo "Usage: ./Scripts/package_app.sh [debug|release] [--output <dir>] [--zip]" >&2
      exit 2
      ;;
  esac
done

if [[ "$CUSTOM_OUTPUT" == "1" ]]; then
  case "$OUTPUT_DIR" in
    /*) ;;
    "~") OUTPUT_DIR="$HOME" ;;
    "~/"*) OUTPUT_DIR="$HOME/${OUTPUT_DIR#~/}" ;;
    *) OUTPUT_DIR="$CALLER_PWD/$OUTPUT_DIR" ;;
  esac
fi

if [[ -f "$ROOT/version.env" ]]; then
  source "$ROOT/version.env"
fi

APP_NAME=${APP_NAME:-agymg}
BUNDLE_ID=${BUNDLE_ID:-com.nikolastanojevic.agymg}
MACOS_MIN_VERSION=${MACOS_MIN_VERSION:-14.0}
MENU_BAR_APP=${MENU_BAR_APP:-1}
APP_IDENTITY=${APP_IDENTITY:-}
APP_VERSION=${APP_VERSION:-${MARKETING_VERSION:-2.0.0}}
BUILD_NUMBER=${BUILD_NUMBER:-10}

HOST_ARCH=$(uname -m)

echo "==> Building ${APP_NAME} v${APP_VERSION} (${BUILD_NUMBER}) [${CONF}] for ${HOST_ARCH}..."
if [[ "$CONF" == "release" ]]; then
  swift build --disable-sandbox -c "$CONF" --arch "$HOST_ARCH" -Xswiftc -strict-concurrency=complete
else
  swift build --disable-sandbox -c "$CONF" --arch "$HOST_ARCH"
fi

LSUI_VALUE="false"
if [[ "$MENU_BAR_APP" == "1" ]]; then
  LSUI_VALUE="true"
fi

BUILD_TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
GIT_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "initial")

# Assemble and sign in a clean staging directory outside synced folders so
# extended attributes never contaminate the bundle prior to codesigning.
STAGE_DIR=$(mktemp -d -t app_sign_stage)
trap 'rm -rf "$STAGE_DIR"' EXIT
STAGE_APP="$STAGE_DIR/${APP_NAME}.app"
mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"

cat > "$STAGE_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key><string>${MACOS_MIN_VERSION}</string>
    <key>LSUIElement</key><${LSUI_VALUE}/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>BuildTimestamp</key><string>${BUILD_TIMESTAMP}</string>
    <key>GitCommit</key><string>${GIT_COMMIT}</string>
    <key>NSDesktopFolderUsageDescription</key><string>agymg needs access to your selected projects directory to discover workspaces and synchronize MCP servers, skills, and plugins.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>agymg needs access to your Documents folder if your repositories or agent configurations are stored there.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>agymg needs access to your Downloads folder if you import skills or repositories from Downloads.</string>
</dict>
</plist>
PLIST

BIN_DIR=$(swift build --disable-sandbox -c "$CONF" --arch "$HOST_ARCH" --show-bin-path)
BIN_PATH="$BIN_DIR/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  BIN_PATH=".build/$CONF/$APP_NAME"
fi
if [[ ! -f "$BIN_PATH" ]]; then
  BIN_PATH=".build/${HOST_ARCH}-apple-macosx/$CONF/$APP_NAME"
fi

cp "$BIN_PATH" "$STAGE_APP/Contents/MacOS/$APP_NAME"
chmod +x "$STAGE_APP/Contents/MacOS/$APP_NAME"

# Copy resources if present
RESOURCE_DIR="$ROOT/Sources/$APP_NAME/Resources"
if [[ ! -d "$RESOURCE_DIR" ]]; then
  RESOURCE_DIR="$ROOT/Sources/AntigravityManager/Resources"
fi
if [[ -d "$RESOURCE_DIR" ]]; then
  cp -R "$RESOURCE_DIR/." "$STAGE_APP/Contents/Resources/"
fi

# SwiftPM resource bundles (direct glob loop safe under bash 3.2 set -u)
BUNDLE_DIR=$(dirname "$BIN_PATH")
for bundle in "$BUNDLE_DIR/"*.bundle; do
  if [[ -d "$bundle" ]]; then
    bundle_name=$(basename "$bundle")
    rm -rf "$STAGE_APP/Contents/Resources/$bundle_name"
    cp -R "$bundle" "$STAGE_APP/Contents/Resources/"
  fi
done

# Strip metadata and extended attributes strictly BEFORE signing (never after).
chmod -R u+w "$STAGE_APP"
find "$STAGE_APP" -name ".DS_Store" -delete 2>/dev/null || true
find "$STAGE_APP" -name "._*" -delete 2>/dev/null || true
xattr -cr "$STAGE_APP"

if [[ -n "$APP_IDENTITY" ]]; then
  echo "==> Signing with Developer ID identity: ${APP_IDENTITY}..."
  codesign --force --deep --options runtime --timestamp --sign "$APP_IDENTITY" "$STAGE_APP"
else
  echo "==> Ad-hoc signing with identifier ${BUNDLE_ID}..."
  codesign --force --deep -i "$BUNDLE_ID" -r "=designated => identifier \"${BUNDLE_ID}\"" -s - "$STAGE_APP"
fi

echo "==> Verifying staged code signature (strict)..."
codesign --verify --deep --strict "$STAGE_APP"

mkdir -p "$OUTPUT_DIR"
APP="$OUTPUT_DIR/${APP_NAME}.app"
rm -rf "$APP"
ditto --norsrc --noextattr "$STAGE_APP" "$APP"

echo "==> Verifying packaged code signature (strict)..."
codesign --verify --deep --strict "$APP"

if [[ "$CREATE_ZIP" == "1" ]]; then
  if [[ "$CUSTOM_OUTPUT" == "1" ]]; then
    ZIP_DIR="$OUTPUT_DIR"
  else
    ZIP_DIR="$ROOT/.build/dist"
  fi
  mkdir -p "$ZIP_DIR"
  ZIP_PATH="$ZIP_DIR/${APP_NAME}.zip"
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$STAGE_APP" "$ZIP_PATH"
  echo "==> Created distribution archive: ${ZIP_PATH}"
fi

echo "==> Code signature verified (strict): ${APP}"
echo "==> Successfully packaged ${APP}"
