#!/bin/zsh
set -eu
cd "${0:A:h:h}"
python3 scripts/fetch-video-tools.py
APP="$PWD/build/Video Splitter.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
    swiftc -O -swift-version 6 -target "$arch-apple-macosx15.0" Sources/VideoTools.swift Sources/SplitEngine.swift Sources/VideoSplitterApp.swift -o "build/VideoSplitter-$arch"
done
lipo -create build/VideoSplitter-arm64 build/VideoSplitter-x86_64 -output "$APP/Contents/MacOS/VideoSplitter"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>VideoSplitter</string>
<key>CFBundleIdentifier</key><string>local.videosplitter.app</string>
<key>CFBundleName</key><string>Video Splitter</string>
<key>CFBundleDisplayName</key><string>Video Splitter</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleIconFile</key><string>AppIcon</string>
</dict></plist>
PLIST
if [[ -f assets/AppIcon.icns ]]; then cp assets/AppIcon.icns "$APP/Contents/Resources/"; fi
mkdir -p "$APP/Contents/Helpers"
for arch in arm64 x86_64; do
    mkdir -p "$APP/Contents/Helpers/$arch"
    for tool in ffmpeg ffprobe; do
        cp "vendor/$arch/$tool" "$APP/Contents/Helpers/$arch/"
        codesign --force --sign - "$APP/Contents/Helpers/$arch/$tool"
    done
done
cp vendor/NOTICE.md "$APP/Contents/Resources/VideoTools-Notice.md"
codesign --force --sign - "$APP"
print "Built: $APP"
