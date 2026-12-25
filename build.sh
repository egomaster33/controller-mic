#!/bin/zsh
set -e
cd "${0:h}"
A="/Applications/Controller Mic.app"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp AppIcon.icns "$A/Contents/Resources/"
swiftc -O -o "$A/Contents/MacOS/ControllerMic" main.swift
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.controller-mic</string>
<key>CFBundleName</key><string>Controller Mic</string>
<key>CFBundleExecutable</key><string>ControllerMic</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --options runtime --sign - "$A"
echo "Built $A"
