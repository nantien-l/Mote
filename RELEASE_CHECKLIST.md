# First public preview checklist

## Prepared locally

- [x] App entry point no longer ignored; all required files included in source export.
- [x] Shared Xcode scheme and dependency-free Swift Testing harness.
- [x] Dashboard About/Quit and bounded scrollable content.
- [x] Reproducible App icon and version 0.1.0.
- [x] Deployment target macOS 14 (runtime compatibility still to verify).
- [x] GPU memory validation, per-interface 64-bit network sampling and wake reset.
- [x] README, contribution guide, CI definition and local universal ZIP packaging.
- [x] Allowlisted public-source export excludes private runtime state and Git history.
- [x] Local Debug and Universal Release builds from an isolated source export.
- [x] Nine Swift Testing groups, including GPU failure/recovery and network interface changes.

## Before publication

- [x] Select and include the MIT open-source LICENSE.
- [ ] Review `dist/Mote-source-preview.zip`; existing `.friday` files remain tracked in the private working repository. Do not publish that history without reviewing it.
- [ ] Commit the complete reviewed source into the intended public repository. There is no configured remote in the current workspace.
- [ ] Run GitHub CI remotely; local success does not prove hosted-runner compatibility.
- [x] Capture and review actual Light/Dark dashboard renders with local readings.
- [ ] Capture a short demo and verify actual popover interaction on screen.
- [ ] Verify startup, full label clicking, About/Quit, small/scaled display and VoiceOver.
- [ ] Verify macOS 14 runtime, an Intel Mac, sleep/wake, network changes, VPN and external GPU where available. Document tested hardware precisely.
- [ ] Measure idle/high-load CPU, RSS, Mach port count and sampling latency over a long run.
- [ ] Configure Developer ID signing, hardened runtime and notarization for the public binary; verify on a separate Mac.
- [ ] Publish a tagged preview with installation steps, checksum and known limitations.

No local packaging script pushes a repository, creates a GitHub release or submits notarization.
