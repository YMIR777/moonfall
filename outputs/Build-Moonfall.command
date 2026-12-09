#!/bin/bash
set -euo pipefail

output_dir="$(cd "$(dirname "$0")" && pwd)"
source_dir="$output_dir/Moonfall-source"
app="$output_dir/Moonfall.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$source_dir/Info.plist" "$app/Contents/Info.plist"
cp "$source_dir/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$source_dir/NowPlaying.js" "$app/Contents/Resources/NowPlaying.js"
swiftc -O -target arm64-apple-macosx14.0 -framework SwiftUI -framework AppKit -framework IOKit \
  "$source_dir/Playback.swift" "$source_dir/Engine.swift" "$source_dir/MoonfallApp.swift" \
  -o "$app/Contents/MacOS/Moonfall"
swiftc -O -target arm64-apple-macosx13.0 -framework AppKit -framework IOKit \
  "$source_dir/Playback.swift" "$source_dir/Engine.swift" "$source_dir/WorkerMain.swift" \
  -o "$app/Contents/Resources/MoonfallWorker"
chmod 755 "$app/Contents/MacOS/Moonfall" "$app/Contents/Resources/MoonfallWorker"
codesign --force --deep --sign - "$app"
echo "Built $app"
