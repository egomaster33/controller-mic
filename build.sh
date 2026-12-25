#!/bin/zsh
set -e
cd "${0:h}"
A="/Applications/GFN Push to Talk.app"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp AppIcon.icns "$A/Contents/Resources/"
swiftc -O -o "$A/Contents/MacOS/GFNPushToTalk" main.swift
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.gfn-push-to-talk</string>
<key>CFBundleName</key><string>GFN Push to Talk</string>
<key>CFBundleExecutable</key><string>GFNPushToTalk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --options runtime --sign - "$A"
echo "Built $A"
