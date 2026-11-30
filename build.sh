#!/bin/zsh
# Builds TouchBarWave.app in ./build and (optionally) launches it: ./build.sh run
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/TouchBarWave.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/TouchBarWave "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "run" ]]; then
    pkill -x TouchBarWave 2>/dev/null || true
    open "$APP"
fi
