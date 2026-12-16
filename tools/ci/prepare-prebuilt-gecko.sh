#!/usr/bin/env bash
set -euo pipefail

VARIANT="${1:-standard}"
REYNARD_RELEASE_TAG="0.25.1"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT_DIR"

if [[ ! -f "engine/release.txt" ]]; then
  echo "Missing engine/release.txt" >&2
  exit 1
fi
FIREFOX_TAG="$(tr -d '\000\r\n ' < engine/release.txt)"
if [[ -z "$FIREFOX_TAG" ]]; then
  echo "engine/release.txt is empty" >&2
  exit 1
fi

case "$VARIANT" in
  standard)
    IPA_NAME="Reynard.ipa"
    ;;
  nojemalloc)
    IPA_NAME="Reynard-Jailbroken.ipa"
    ;;
  *)
    echo "Usage: $0 [standard|nojemalloc]" >&2
    exit 1
    ;;
esac

IPA_URL="https://github.com/minh-ton/reynard-browser/releases/download/${REYNARD_RELEASE_TAG}/${IPA_NAME}"
GECKO_DIST="$ROOT_DIR/engine/firefox/obj-aarch64-apple-ios/dist"
DEFAULT_THEME_DEST="$ROOT_DIR/engine/firefox/toolkit/mozapps/extensions/default-theme"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fetch_with_retry() {
  local url="$1"
  local dest="$2"
  local attempt=1
  local max_attempts=6
  while (( attempt <= max_attempts )); do
    if curl -fsSL --connect-timeout 20 --max-time 180 -o "$dest" "$url"; then
      return 0
    fi
    if (( attempt == max_attempts )); then
      echo "Failed to fetch ${url} after ${max_attempts} attempts" >&2
      return 1
    fi
    local wait_secs=$(( attempt * 4 + (RANDOM % 5) ))
    echo "Fetch failed for ${url} (attempt ${attempt}/${max_attempts}), retrying in ${wait_secs}s..." >&2
    sleep "$wait_secs"
    attempt=$((attempt + 1))
  done
}

echo "Downloading prebuilt Gecko binaries from ${IPA_URL}..."
fetch_with_retry "$IPA_URL" "$TMP_DIR/reynard.ipa"

echo "Extracting IPA..."
unzip -q "$TMP_DIR/reynard.ipa" -d "$TMP_DIR/ipa"

APP_DIR="$TMP_DIR/ipa/Payload/Reynard.app"
if [[ ! -d "$APP_DIR" ]]; then
  echo "Expected Payload/Reynard.app not found in ${IPA_NAME}" >&2
  exit 1
fi

rm -rf "$ROOT_DIR/engine/firefox"
mkdir -p \
  "$GECKO_DIST/bin" \
  "$GECKO_DIST/include/GeckoView" \
  "$GECKO_DIST/include/mozilla" \
  "$(dirname "$DEFAULT_THEME_DEST")"

# Copy XUL and Gecko dylibs, explicitly skipping Swift runtime dylibs.
cp -fL "$APP_DIR/Frameworks/XUL" "$GECKO_DIST/bin/XUL"
for dylib in "$APP_DIR/Frameworks/"lib*.dylib; do
  base="$(basename "$dylib")"
  if [[ "$base" == "libswift_Concurrency.dylib" ]] || [[ "$base" == libswift*.dylib ]]; then
    continue
  fi
  cp -fL "$dylib" "$GECKO_DIST/bin/$base"
done

# Copy GeckoView resources (omni.ja, localization, binaries, dotfiles, etc.)
rsync -a "$APP_DIR/Frameworks/GeckoView.framework/Frameworks/" "$GECKO_DIST/bin/"

# Move default-theme to where browser/Scripts/AddGecko.sh expects it and avoid duplicate manifest lines.
if [[ -d "$GECKO_DIST/bin/default-theme" ]]; then
  rm -rf "$DEFAULT_THEME_DEST"
  mv "$GECKO_DIST/bin/default-theme" "$DEFAULT_THEME_DEST"
fi
if [[ -f "$GECKO_DIST/bin/chrome.manifest" ]]; then
  grep -vx 'resource default-theme file:default-theme/' "$GECKO_DIST/bin/chrome.manifest" > "$TMP_DIR/chrome.manifest.clean" || true
  mv "$TMP_DIR/chrome.manifest.clean" "$GECKO_DIST/bin/chrome.manifest"
fi

# Generate mozilla-config.h matching the extracted Milestone.
MILESTONE="162.0"
if [[ -f "$GECKO_DIST/bin/platform.ini" ]]; then
  parsed_milestone="$(awk -F= '/^Milestone=/{print $2}' "$GECKO_DIST/bin/platform.ini" | tr -d '\r\n' | head -n 1 || true)"
  if [[ -n "$parsed_milestone" ]]; then
    MILESTONE="$parsed_milestone"
  fi
fi

cat > "$GECKO_DIST/include/mozilla-config.h" <<EOF
#ifndef MOZILLA_CONFIG_H
#define MOZILLA_CONFIG_H
#define MOZILLA_VERSION "${MILESTONE}"
#endif
EOF

# Reconstruct required Firefox headers from upstream tag + Reynard patches.
PATCH_WORK="$TMP_DIR/ff_src"
mkdir -p "$PATCH_WORK/toolkit/xre" "$PATCH_WORK/widget/uikit" "$TMP_DIR/errgen"

FF_RAW="https://raw.githubusercontent.com/mozilla-firefox/firefox/${FIREFOX_TAG}"
echo "Fetching headers from Firefox ${FIREFOX_TAG}..."
fetch_with_retry "$FF_RAW/toolkit/xre/IOSBootstrap.h" "$PATCH_WORK/toolkit/xre/IOSBootstrap.h"
fetch_with_retry "$FF_RAW/widget/uikit/GeckoViewSwiftSupport.h" "$PATCH_WORK/widget/uikit/GeckoViewSwiftSupport.h"
fetch_with_retry "$FF_RAW/xpcom/base/nsError.h" "$GECKO_DIST/include/nsError.h"
fetch_with_retry "$FF_RAW/mfbt/Likely.h" "$GECKO_DIST/include/mozilla/Likely.h"
fetch_with_retry "$FF_RAW/xpcom/base/ErrorList.py" "$TMP_DIR/errgen/ErrorList.py"

patch -p1 -d "$PATCH_WORK" < "$ROOT_DIR/patches/toolkit/xre/IOSBootstrap.h.patch"
patch -p1 -d "$PATCH_WORK" < "$ROOT_DIR/patches/widget/uikit/GeckoViewRuntimeSupport.h.patch"
patch -p1 -d "$PATCH_WORK" < "$ROOT_DIR/patches/widget/uikit/GeckoViewSwiftSupport.h.patch"

cp -f "$PATCH_WORK/toolkit/xre/IOSBootstrap.h" "$GECKO_DIST/include/GeckoView/IOSBootstrap.h"
cp -f "$PATCH_WORK/widget/uikit/GeckoViewRuntimeSupport.h" "$GECKO_DIST/include/GeckoView/GeckoViewRuntimeSupport.h"
cp -f "$PATCH_WORK/widget/uikit/GeckoViewSwiftSupport.h" "$GECKO_DIST/include/GeckoView/GeckoViewSwiftSupport.h"

python3 - "$TMP_DIR/errgen" "$GECKO_DIST/include/ErrorList.h" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import ErrorList
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    ErrorList.error_list_h(fh)
PY

echo "Prepared prebuilt Gecko (${VARIANT}, ${MILESTONE}) at ${GECKO_DIST}"
