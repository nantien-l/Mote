# Mote

A small native macOS menu bar monitor for CPU, memory, GPU and network activity.

Mote keeps the overview in your menu bar. Click it for live readings and 60-second histories, then click a reading to see which apps and processes are using it. Built with SwiftUI, AppKit, Metal and IOKit, with no third-party runtime dependencies.

<img src="docs/images/dashboard-light.png" width="400" alt="Mote dashboard in light mode" /> <img src="docs/images/dashboard-dark.png" width="400" alt="Mote dashboard in dark mode" />

These are captures of the actual panel on macOS 27, over a plain backdrop, with live readings from an Apple M5 Pro; they are not performance benchmarks.

## Preview status

Mote is an open-source preview for macOS 14 or later. The source is ready to build and run locally; hosted binaries are unsigned preview artifacts until a Developer ID signing and notarization setup is configured. GPU statistics are hardware/driver dependent.

The project is licensed under the [MIT License](LICENSE). The icon is an original design, with shapes drawn in code and finished in Icon Composer, and is included in the same license unless a future release states otherwise.

## Install a preview

The most reliable path is to build from source with a recent full Xcode installation. A GitHub Actions preview artifact may also be attached to a release when available. Unsigned local previews can trigger macOS Gatekeeper; open the app with Finder's context menu once, then approve it in **System Settings → Privacy & Security** if macOS asks.

Preview binaries are not yet notarized. Do not use them for security-sensitive or production monitoring without reviewing the source and release provenance.

## Build and run

Use a recent full Xcode installation (the project uses Swift's approachable concurrency settings; Xcode 26 or later is intended). Local verification currently uses Xcode 27.

1. Open `Mote.xcodeproj` in Xcode.
2. Select the shared **Mote** scheme and **My Mac**.
3. Build and run. Mote appears in the menu bar, without a Dock icon.
4. Click the menu bar item to open the dashboard. The top-right actions menu contains **Open at Login** (on by default), **About Mote** and **Quit Mote**.
5. Click GPU, Memory, CPU or Network to list its top five apps, and click an app to see its processes with their PIDs. The lists are read-only.

If your command line tools point to CommandLineTools, set `DEVELOPER_DIR` to your full Xcode path for the commands below.

```sh
swift test
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project Mote.xcodeproj -scheme Mote -configuration Debug \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash scripts/package-preview.sh
```

The packaging script creates `dist/Mote-0.1.0-preview-universal.zip` and its SHA-256 checksum. It builds both Apple Silicon and Intel slices with ad-hoc signing. This is a local developer preview, not a notarized public release. After extracting the ZIP, move `Mote.app` to Applications. A downloaded public release needs signing/notarization before it is ready for ordinary installation.

## What the numbers mean

| Metric | Source and interpretation |
| --- | --- |
| CPU | Change in aggregate Mach CPU ticks between samples; 0–100% across all cores. |
| Memory | Wired + active + compressed page storage divided by physical memory. Not memory pressure or an exact replica of Activity Monitor. |
| GPU | IORegistry `IOAccelerator` PerformanceStatistics percentage fields. Displays the valid GPU with highest utilization; never sums percentages. Metal registry IDs identify its model where possible. |
| GPU memory | Driver-reported memory bytes. On Apple Silicon this uses unified memory; it is not dedicated VRAM capacity. |
| Network | Per-interface native 64-bit byte counters, divided by elapsed monotonic time. Includes UP Ethernet-type `en*` interfaces such as Wi-Fi/Ethernet, excludes tunnels, bridges, AWDL and loopback to reduce duplicate counting. Includes local-network traffic; not an Internet-only speed test. |

### Per-app usage

Sampled about every two seconds, and only while the panel is open with a section expanded. Values are not scaled to match the headline and may not add up to it.

| List | Source and interpretation |
| --- | --- |
| CPU | CPU time used between samples, as a share of all cores. From `proc_pid_rusage`; processes of other users come from the system's `ps`. |
| Memory | Physical footprint, as in Activity Monitor. Processes of other users show resident size instead. |
| GPU | Accumulated GPU time per driver client in IORegistry (`AppUsage`). Undocumented; the list says unavailable if the driver does not report it. |
| Network | One `nettop` child process, limited to external interfaces, that ends when the section or panel closes or Mote exits. Protocol overhead is not attributed, so the headline is higher. |

Helpers are listed under the app macOS holds responsible for them (`responsibility_get_pid_responsible_for_pid`, undocumented), otherwise under the app in their path or their parent's. Commands started in a terminal appear under that terminal app. Processes that start and end between two samples are missed, and `kernel_task` cannot be read.

The App Sandbox prevents an app from reading other processes, so Mote is built without it (`ENABLE_APP_SANDBOX = NO`). Mote therefore runs with your account's normal file and program access, and a flaw in it could affect more than it could in a sandbox. It cannot go on the Mac App Store in this form. In a build with `ENABLE_APP_SANDBOX = YES` the CPU, memory and network lists are unavailable. No administrator access is requested either way.

Samples update about once per second. Dashboard graphs hold at most 60 samples; GPU, memory and CPU use a fixed 0–100% scale, network uses a labeled shared linear speed scale. Lines differ by pattern as well as color. The menu bar's network pulse shows the latest 24 samples.

The panel uses the system popover's own background: Liquid Glass on macOS 26 and later, a system material before that, with a thin tint for legibility. With Reduce Transparency or Increase Contrast on, the background is solid.

GPU headlines retain their last valid value for two failed samples; the third failure shows unavailable. Failed history samples are gaps. CPU, memory and network unavailable readings are not presented as a measured zero. Startup and wake establish a new network baseline; sleep/wake clears old history.

## Limits and compatibility

- IORegistry GPU fields are not an Apple-guaranteed stable monitoring API. Missing or invalid percentage fields produce unavailable values.
- Only explicitly named percentage keys are used; unverified `GPU Core Utilization` units are not guessed.
- If multiple GPUs cannot be matched to Metal, Mote says `GPU (unidentified)` rather than naming the default GPU incorrectly.
- VPN traffic is measured on the underlying physical interface; a tunnel-only/virtual-only setup may not be represented. Interface types and names vary across adapters and drivers; interfaces outside the `en*` policy are omitted.
- Intel, external GPU, sleep/wake, older macOS, Light/Dark and VoiceOver scenarios need expanded real-device coverage. Building both architectures does not establish hardware support.
- Temperatures, fan control and automatic updates are not part of this preview.
- No telemetry, outgoing requests, or root helper is implemented by the app. System tools (`ps`, `nettop`) run only while a CPU, memory or network list is open. On one Apple M5 Pro, Mote used about 1% of one core with the panel closed and up to 2.5% with a list open; energy use has not been benchmarked.

## Contributing and release preparation

See [CONTRIBUTING.md](CONTRIBUTING.md) for tests and [RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md) for outstanding release checks. GitHub CI builds the app, runs the core tests and creates a preview artifact using the [macOS runner images](https://github.com/actions/runner-images).

Private FRIDAY state is excluded from the source-export script. Ignore rules alone do not remove already tracked files or existing Git history, so review an export before sharing it.

The source is licensed under MIT. Public binary distribution still requires reviewing the generated archive, signing it with Developer ID, notarizing it with Apple, and publishing checksums with the release.

## Publishing a release

The repository CI builds tests and an unsigned universal preview ZIP for Apple Silicon and Intel. It does not have access to signing credentials and never submits an app for notarization. A maintainer publishing a public binary should configure Developer ID signing, hardened runtime, notarization, and a tagged GitHub Release. The local package script is intentionally limited to building and checksumming the preview.
