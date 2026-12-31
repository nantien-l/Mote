#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_dir"
mkdir -p dist
source_dir="$(mktemp -d /private/tmp/mote-source.XXXXXX)"
files=(.gitignore .gitattributes .github Package.swift README.md CONTRIBUTING.md RELEASE_CHECKLIST.md RELEASE_NOTES.md docs
       Mote Mote.xcodeproj Tests scripts)
if [[ -f LICENSE ]]; then files+=(LICENSE); fi
# Explicit allowlist: no chat logs, runtime state, old scratch files or Git history.
tar --no-mac-metadata --exclude=xcuserdata --exclude='*.xcuserstate' --exclude='.DS_Store' \
    --exclude='Mote.xcodeproj/Mote.app' -cf - "${files[@]}" | tar -xf - -C "$source_dir"
ditto --norsrc --noextattr --noqtn -c -k "$source_dir" "$repo_dir/dist/Mote-source-preview.zip"
printf 'Source staging directory: %s\nArchive: %s/dist/Mote-source-preview.zip\n' "$source_dir" "$repo_dir"
