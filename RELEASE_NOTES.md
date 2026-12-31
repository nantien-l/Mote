# Mote 0.1.0 preview

Native menu bar overview for CPU, memory, GPU and network activity, with a click-to-open dashboard.

- GPU history uses a fixed 0–100% scale, with renderer/tiler details and GPU memory values when reported by the driver.
- Download/upload history uses a common labeled speed scale; line patterns distinguish both directions.
- Samples update about once per second; failed samples appear as gaps. Wake clears old history and restores monitoring.
- GPU data remains visible through two transient failures and becomes unavailable on the third; successful sampling restores it.
- About and Quit are available in the dashboard's top-right menu.

Minimum deployment target: macOS 14. Universal binary includes arm64 and x86_64. Real-device compatibility on macOS 14 and Intel is not yet verified. GPU data varies by hardware/driver.

The current ZIP is ad-hoc signed and not notarized. It is intended for local developer preview. No public GitHub release has been created. See RELEASE_CHECKLIST.md before distributing it publicly.
