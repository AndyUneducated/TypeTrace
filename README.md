<p align="center">
  <img src="docs/images/icon.png" width="128" alt="TypeTrace icon">
</p>

<h1 align="center">TypeTrace (字迹)</h1>

<p align="center">
  A light, native macOS app that shows how much you really type each day.<br>
  (一个轻量、原生的 macOS 应用，记录你每天真正打了多少字。)
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-0A84FF?logo=swift&logoColor=white">
  <img alt="Charts" src="https://img.shields.io/badge/Charts-Swift%20Charts-5E5CE6">
  <img alt="SQLite" src="https://img.shields.io/badge/Storage-SQLite%20%28GRDB%29-003B57?logo=sqlite&logoColor=white">
  <img alt="Encryption" src="https://img.shields.io/badge/Text-AES--256--GCM-2E7D32">
  <img alt="Network" src="https://img.shields.io/badge/Network-none-4F5BD5">
  <a href="https://github.com/AndyUneducated/TypeTrace/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/AndyUneducated/TypeTrace/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-MIT-lightgrey"></a>
</p>

<p align="center"><b>English</b> · <a href="README.zh-CN.md">简体中文</a></p>

> **Status:** early development. The design is in [docs/design.md](docs/design.md);
> milestones are tracked there. This README grows with each milestone.

## What it does

- Counts the characters that actually reach the screen — Chinese typed through
  an input method included, not just key presses.
- Shows output, active typing time, speed and corrections by day, week, month
  and year, by hour and by app.
- Optionally keeps the text you typed, encrypted, behind Touch ID.
- Never talks to the network. There is no networking code in the app.
- Exports and imports everything, so your history can move between Macs.

## Architecture

```mermaid
flowchart TB
    subgraph Capture["Capture (system APIs)"]
        Tap["Event tap<br/>(listen-only, Input Monitoring)"]
        AX["Accessibility reader<br/>(optional switch)"]
        Src["Input source & frontmost app"]
    end
    subgraph Pipeline["Pipeline (TypeTraceKit, pure logic)"]
        Cls["Key classifier"]
        Diff["Text diff + attribution"]
        Est["Pinyin estimator (fallback)"]
        Agg["Session tracker & minute aggregator"]
    end
    subgraph Storage["Storage"]
        DB[("SQLite<br/>counters only")]
        Enc["AES-256-GCM<br/>typed text"]
        Key["Keychain key"]
    end
    subgraph UI["UI (SwiftUI)"]
        Menu["Menu bar"]
        Win["Main window<br/>Today · Trends · Workload · Apps · Keyboard · Content · Reports"]
    end
    Tap --> Cls --> Agg
    AX --> Diff --> Agg
    Cls --> Est --> Agg
    Src --> Agg
    Agg --> DB
    Diff --> Enc --> DB
    Key -.-> Enc
    DB --> Win
    DB --> Menu
```

## Build from source

Requirements: Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
open TypeTrace.xcodeproj
```

Run the core tests without Xcode:

```bash
swift test --package-path Packages/TypeTraceKit
```

## Privacy

TypeTrace is a keystroke-aware app, so the rules are strict: no networking
code, typed text encrypted at rest, password fields skipped, raw key
sequences never stored. See [docs/design.md](docs/design.md#54-data-protection).

## License

[MIT](LICENSE)
