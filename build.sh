#!/bin/zsh
# Builds TouchBarWave.app in ./build.
#   ./build.sh run   also installs it to ~/Applications (a stable path for Launch at Login) and launches it.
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
    INSTALLED="$HOME/Applications/TouchBarWave.app"
    pkill -x TouchBarWave 2>/dev/null && sleep 1 || true
    mkdir -p "$HOME/Applications"
    rm -rf "$INSTALLED"
    ditto "$APP" "$INSTALLED"
    echo "Installed $INSTALLED"
    open "$INSTALLED"
fi
