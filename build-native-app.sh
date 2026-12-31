#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/dist/Topping DX5 II Volume Control.app"
RES="$APP/Contents/Resources"
BUILD_ENV="${BUILD_ENV:-$ROOT/.build-venv}"
SITE_PACKAGES="$BUILD_ENV/lib/python3.12/site-packages"
UPSTREAM="$ROOT/toppingctl_upstream"

if [[ ! -d "$SITE_PACKAGES" ]]; then
  echo "Missing $BUILD_ENV. Create it with: python3.12 -m venv .build-venv" >&2
  exit 1
fi
if [[ ! -f "$UPSTREAM/toppingctl.py" ]]; then
  UPSTREAM="$ROOT/../work/toppingctl-upstream"
fi

rm -rf "$APP"
mkdir -p "$RES" "$APP/Contents/MacOS"

/usr/bin/clang -fobjc-arc "$ROOT/NativeMain.m" -o "$APP/Contents/MacOS/ToppingDX5II" -framework Cocoa -framework ApplicationServices -framework CoreAudio
/usr/bin/clang -fobjc-arc "$ROOT/IconGenerator.m" -o "$ROOT/.icon-generator" -framework Foundation -framework CoreGraphics -framework ImageIO
"$ROOT/.icon-generator" "$RES/Topping.png"
rm -f "$ROOT/.icon-generator"
cp "$ROOT/helper.py" "$ROOT/dx5_backend.py" "$RES/"
PYLIB="$RES/pythonlib"
mkdir -p "$PYLIB"
cp -R "$SITE_PACKAGES/hid" "$PYLIB/"
cp "$SITE_PACKAGES/hid.cpython-312-darwin.so" "$PYLIB/"
mkdir -p "$RES/toppingctl_upstream"
cp "$UPSTREAM"/*.py "$RES/toppingctl_upstream/"
mkdir -p "$RES/Licenses"
# The bundle keeps the third-party notices beside the project license.
sed -e 's|(toppingctl_upstream/LICENSE)|(toppingctl-apache-2.0.txt)|g' -e 's|(docs/licenses/|(|g' "$ROOT/LICENSE.md" > "$RES/Licenses/LICENSE.md"
cp "$UPSTREAM/LICENSE" "$RES/Licenses/toppingctl-apache-2.0.txt"
cp "$ROOT/docs/licenses/"*.txt "$RES/Licenses/"
cp "$ROOT/NativeInfo.plist" "$APP/Contents/Info.plist"
echo "$APP"
