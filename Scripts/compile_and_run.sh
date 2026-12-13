#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -f "$ROOT_DIR/version.env" ]]; then
  source "$ROOT_DIR/version.env"
fi
APP_NAME=${APP_NAME:-agymg}
BUNDLE_ID=${BUNDLE_ID:-com.nikolastanojevic.agymg}

stop_running_gui_app() {
  # Ask only the GUI application to quit cleanly; never kill active CLI or hook processes.
  osascript -e "tell application id \"${BUNDLE_ID}\" to quit" >/dev/null 2>&1 || true

  for _ in {1..10}; do
    if ! pgrep -f "${APP_NAME}\.app/Contents/MacOS/${APP_NAME}(\$| -psn_)" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done

  local gui_pids
  gui_pids="$(pgrep -f "${APP_NAME}\.app/Contents/MacOS/${APP_NAME}(\$| -psn_)" 2>/dev/null || true)"
  if [[ -n "$gui_pids" ]]; then
    echo "$gui_pids" | xargs kill -TERM 2>/dev/null || true
    sleep 0.3
  fi
}

echo "==> Stopping any running ${APP_NAME} GUI instance..."
stop_running_gui_app

DIST_STAGE="$(mktemp -d -t agymg_compile_stage)"
trap 'rm -rf "$DIST_STAGE"' EXIT

echo "==> Packaging application..."
"${ROOT_DIR}/Scripts/package_app.sh" release --output "$DIST_STAGE"

if [[ -w "/Applications" ]]; then
  DEST_APPS_DIR="/Applications"
else
  DEST_APPS_DIR="$HOME/Applications"
  mkdir -p "$DEST_APPS_DIR"
fi
DEST_APP="${DEST_APPS_DIR}/${APP_NAME}.app"

echo "==> Installing to ${DEST_APP}..."
rm -rf "$DEST_APP"
ditto --norsrc --noextattr "${DIST_STAGE}/${APP_NAME}.app" "$DEST_APP"
codesign --verify --deep --strict "$DEST_APP"

echo "==> Launching ${APP_NAME}..."
open "$DEST_APP"

for _ in {1..10}; do
  if pgrep -f "${DEST_APP}/Contents/MacOS/${APP_NAME}" >/dev/null 2>&1; then
    echo "==> ${APP_NAME} is running."
    exit 0
  fi
  sleep 0.3
done

echo "==> App launched."
