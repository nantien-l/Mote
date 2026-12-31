#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_dir"
output_dir="$repo_dir/dist"
mkdir -p "$output_dir"
build_dir="$(mktemp -d /private/tmp/mote-preview.XXXXXX)"
log_file="$output_dir/build.log"
if ! xcodebuild -project Mote.xcodeproj -scheme Mote -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$build_dir" \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- \
    build > "$log_file" 2>&1; then
    tail -80 "$log_file"
    exit 1
fi
app_path="$build_dir/Build/Products/Release/Mote.app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app_path/Contents/Info.plist")
archive_name="Mote-$version-preview-universal.zip"
archive="$output_dir/$archive_name"
ditto -c -k --sequesterRsrc --keepParent "$app_path" "$archive"
(cd "$output_dir" && shasum -a 256 "$archive_name" > "$archive_name.sha256")
printf 'Created %s\nBuild log: %s\n' "$archive" "$log_file"
printf 'Local preview uses ad-hoc signing; it is not notarized.\n'
