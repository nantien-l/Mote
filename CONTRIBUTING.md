# Contributing

Mote aims to stay native, compact and inexpensive to sample. Please keep changes focused, avoid third-party runtime dependencies, and never require a root helper or a per-second subprocess.

## Checks

```sh
swift test
xcodebuild -project Mote.xcodeproj -scheme Mote -configuration Debug \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
bash scripts/package-preview.sh
git diff --check
```

Swift Testing exercises the actual GPU dictionary parser and network rate tracker through the dependency-free `MoteCore` package. App builds use the same source files, not copies of the implementation. The package is a testing harness, not the application entry point.

For sampling changes, include malformed/missing fields, failure recovery and time/interface transitions. For UI changes, check Light/Dark, a scaled small display, mouse clicks across the full menu bar item, and VoiceOver labels. Use real telemetry or clearly label fixtures in screenshots.

Report the macOS version, Mac/GPU model, Xcode version, reproduction steps and whether a VPN/USB adapter is involved. Do not attach private session logs, credentials or unrelated local files.
