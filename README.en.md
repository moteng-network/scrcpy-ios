# scrcpy-ios

[简体中文](README.md) · [Website](https://scrcpy.oh-my-term.cn/) · [Documentation](docs/README.md) · [Android app](https://github.com/moteng-network/scrcpy-apk)

View and control an Android phone directly from an iPhone or iPad. Built with native SwiftUI, direct network ADB, and hardware-accelerated VideoToolbox decoding — no relay server, no computer in the middle, and no persistent app installed on Android.

## Why scrcpy-ios

- **Direct, low-latency, zero relay**: Uses the official scrcpy protocol with hardware H.264 / H.265 VideoToolbox decoding. Video, audio, and input travel directly between your devices with no developer relay server, ads, or analytics SDKs.
- **Ready-to-use wireless ADB & proxies**: Built-in Android 11+ QR / six-digit pairing with TLS 1.3 encryption, plus classic TCP ADB and `altdb` compatibility. Save multiple device profiles with per-connection HTTP(S) / SOCKS5 proxies for remote networks.
- **Controls built for touchscreens**: Full six-row QWERTY keyboard (Ctrl / Alt / Shift / Win / Fn, swipe up for symbols, swipe down for capitals), customizable edge-docked quick-action tray, zoom slider with a live zoomed overview map, Picture in Picture, optional edge gestures, adaptive landscape layout, and remote screen wake / off / power controls.
- **Independent two-way audio**: Toggle remote system audio playback and local microphone forwarding independently at runtime without restarting the video stream.
- **Experimental AI control with no extra IAP**: Off by default; enable in Settings and bring your own OpenAI-compatible or Anthropic API key to operate Android with natural language. Supports built-in tools, Skills, MCP servers, searchable multi-turn conversations, automatic retries, and Markdown rendering with rich/plain copy. No extra in-app purchase is charged (provider usage fees may apply).
- **Open source & one-time purchase**: GPL-3.0 licensed so you can build from source, or get it from the [App Store](https://apps.apple.com/app/id6832577723) for a one-time US$0.99 purchase covering iPhone, iPad, and Apple silicon Macs, alongside the open-source [Android client](https://github.com/moteng-network/scrcpy-apk).

## Current release & download

**Version 1.3.0 is now live on the [App Store](https://apps.apple.com/app/id6832577723)** as a US$0.99 one-time purchase. Requires iOS / iPadOS 16 or later.

- **1.3.0**: Experimental opt-in AI control (bring your own API key, no IAP), multi-conversation history with Markdown rendering and rich/original copy, and improved ADB compatibility and input responsiveness. See [1.3.0 release notes](appstore/releases/1.3.0.json).
- **1.2.0**: Draggable, resizable, pinnable zoom overview map, viewport-docked handles, local IP picker, and per-connection HTTP(S) / SOCKS5 proxies. See [1.2.0 release notes](appstore/releases/1.2.0.json).
- **1.1.0**: Quick-action tray, zoom, Picture in Picture, full-height settings, and remote wake / display controls. See [1.1.0 release notes](appstore/releases/1.1.0.json).

Apple silicon Macs (M1 or later, macOS 13+) can install the same iOS app from the App Store and run it as an iPad app. Full functionality has not yet been tested on a physical Mac. See [Support](https://scrcpy.oh-my-term.cn/support.html) for installation and purchase details.

## Features

- Android 11+ wireless debugging: QR code / six-digit pairing code, TLS 1.3 connections, and a customizable client name.
- Multiple connection profiles, including host, port, video quality, control options, and optional HTTP(S) / SOCKS5 proxies.
- H.264 / H.265 video, touch, multitouch, Back / Home / Recents, quick-action tray, zoom slider, zoomed overview map, and Picture in Picture.
- Six-row QWERTY keyboard: two control rows, three letter/symbol rows, and a bottom row with Space and Enter. Ctrl / Alt / Shift / Win / Fn; swipe up for symbols, down for capitals.
- Experimental AI control is off by default. Enable it in Settings and bring your own API key. The app charges no extra fee. Your provider receives task instructions and screen content and may bill for usage.
- Optional inward edge gestures: either side for Back, bottom for Home, top for Quick Settings. Adaptive landscape layout, optional orientation sync and manual rotation.
- Independent remote audio and local microphone switches. Remote playback defaults on; microphone forwarding defaults off.
- Runtime settings, view-only mode, keep-awake, disconnect confirmation, and English / Simplified Chinese with system-language support.

<img src="docs/assets/keyboard.png" width="260" alt="Six-row keyboard">

<img src="docs/assets/landscape.png" width="700" alt="Landscape remote control">

## Connect

1. Enable **Wireless debugging** in Android 11+ Developer options. Tap **Pair wireless debugging** in the app: scan the iOS QR code with Android, or enter the address, port and six-digit code from Android’s pairing dialog. QR discovery requires the same local network.
2. After pairing, use the discovered connection port, or enter it from Android’s main Wireless debugging page. The connection and pairing ports are different.
3. Allow Local Network access on iOS. Customize **This device’s name** in Settings to identify the client in Android’s paired-device list.

Classic TCP ADB remains available: run `adb tcpip 5555` from a computer, enter the device address / port, and approve debugging on Android. Direct USB connection is unavailable on iOS. See [usage and limits](docs/usage.md) (Chinese).

## Build

Install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) on a Mac, then run:

```sh
scripts/build-ios.sh simulator  # Generate project and build simulator app
scripts/build-ios.sh device     # Build an unsigned device IPA
```

The script downloads pinned Android services and verifies SHA-256. Generated JARs, Xcode projects, build outputs and signing materials stay out of Git. Device installation requires your own Apple signing. Use `scripts/sign-ios.py` for registered Ad Hoc devices; see [building](docs/building.md) (Chinese).

## License

The client is licensed under [GPL-3.0](LICENSE). The bundled official scrcpy server is Apache-2.0; the microphone service comes from the GPL-3.0 Android app. See [licenses and corresponding source](docs/licensing.md) for versions and notices.
