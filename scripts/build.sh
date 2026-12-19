#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
swift build -c "$mode"
app="output/Reel.app"
bin=$(swift build -c "$mode" --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Reel.iconset
swift scripts/icon.swift .build/Reel.iconset
iconutil --convert icns .build/Reel.iconset -o "$app/Contents/Resources/Reel.icns"
cp scripts/Info.plist "$app/Contents/"
cp scripts/reel_agent.py scripts/reel_scene.py scripts/reel_overlay.py demo/v{1,2}.blend demo/v{1,2}.mp4 "$app/Contents/Resources/"
cp "$bin/Reel" "$app/Contents/MacOS/Reel"
cp "$bin/ReelDraw" "$app/Contents/MacOS/ReelDraw"
codesign --force --sign - "$app/Contents/MacOS/ReelDraw"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
