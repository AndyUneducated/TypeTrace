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
  <img alt="Languages" src="https://img.shields.io/badge/UI-English%20%7C%20%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-8E8E93">
  <a href="https://github.com/AndyUneducated/TypeTrace/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/AndyUneducated/TypeTrace/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-MIT-lightgrey"></a>
</p>

<p align="center"><b>English</b> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="docs/images/today-light-en.png" width="820" alt="Today">
</p>

> **Status: 0.9 preview.**
> The engine, storage, analysis and backup are covered by 80 test functions.
> Live capture has been checked on a real Mac with automated typing: more than
> 20 scenarios in TextEdit and Chrome, each compared with what actually landed
> in the field. Other apps (WeChat and friends) and third-party input methods
> have not been checked one by one; see [Verifying capture](#verifying-capture).
> Download from [Releases](https://github.com/AndyUneducated/TypeTrace/releases/latest).

## What it does

- **Counts what reaches the screen.** Chinese typed through an input method is
  counted as characters, not as the pinyin keys behind it.
- **Output and workload, not coaching.** Characters, net output (typed minus
  deleted), active typing time, first and last key of the day, sessions,
  breaks, after-hours share, by day / week / month / year.
- **Where the typing goes.** Per app and per category (code, writing, chat,
  browser), with categories you can change.
- **Keyboard heat-map.** Which keys you press most, and which are most often
  followed by Backspace.
- **Optional text recording.** Off by default. When on, the text you type is
  encrypted on your Mac and shown only after Touch ID or your Mac password.
- **Reports.** Weekly and monthly summaries, a calendar, and a year-in-review
  image that contains numbers only.
- **Your data stays yours.** No networking code in the app. One-file encrypted backup
  that merges cleanly on another Mac; CSV export for spreadsheets.
- **English and 简体中文**, following macOS or chosen in the app.

## Screenshots

| | |
|---|---|
| ![Trends](docs/images/trends-dark-en.png) | ![Workload](docs/images/workload-light-en.png) |
| ![Keyboard](docs/images/keyboard-light-en.png) | ![Apps](docs/images/apps-light-en.png) |
| ![Content](docs/images/content-light-zh.png) | ![Calendar](docs/images/reports-calendar-dark-en.png) |
| ![Year in review](docs/images/reports-year-light-en.png) | ![Settings](docs/images/settings-light-zh.png) |

All screenshots use built-in demo data (`--demo`), not anyone's real typing.

## How it works

### Architecture

One process, four layers. Everything that is not UI or a system call lives in the `TypeTraceKit` Swift package and is driven by plain values, so it is tested without any permission.

```mermaid
flowchart TB
    subgraph Capture["Capture · system APIs (App/Capture)"]
        Tap["Event tap<br/>listen-only · Input Monitoring"]
        AX["Accessibility reader<br/>optional · Accessibility"]
        Ctx["Frontmost app · input source · focus observer"]
    end
    subgraph Kit["TypeTraceKit · pure logic, unit-tested"]
        Cls["Key classifier"]
        Est["Key estimator<br/>pinyin syllables"]
        Eng["Capture engine<br/>text diff + attribution"]
        Agg["Aggregator<br/>minute buckets · sessions"]
        Qry["Queries<br/>trends · workload · apps · keys"]
        Bak["Backup archive<br/>PBKDF2 + AES-256-GCM"]
    end
    subgraph Storage["Storage"]
        DB[("SQLite<br/>counters · ciphertext")]
        Key["Keychain<br/>text key"]
    end
    subgraph UI["UI · SwiftUI (App/Views)"]
        Menu["Menu bar"]
        Win["Today · Trends · Workload · Apps<br/>Keyboard · Content · Reports · Settings"]
    end
    Tap --> Cls --> Eng
    Ctx --> Eng
    AX --> Eng
    Est --> Eng
    Eng --> Agg --> DB
    Key -.-> DB
    DB --> Qry --> Win
    Qry --> Menu
    DB <--> Bak
```

### From a key press to a number

A key listener alone cannot know what an input method put on screen: `n-i-h-a-o-space` is two characters, or five letters if you pressed Return. So TypeTrace has two layers:

- **Exact layer** (needs Accessibility): after typing settles it reads the focused text field and diffs it against the previous snapshot. *The screen is the truth; key presses are only hints.*
- **Estimate layer** (always available): counts from keys alone, splitting pinyin into syllables. Used where a field cannot be read — terminals, canvas editors, or when the exact layer is off. Estimated numbers are marked as such in the UI.

```mermaid
flowchart TD
    K["Key press"] --> B["Base counters at once:<br/>key presses, corrections, active time"]
    B --> P{"Exact layer on<br/>and field readable?"}
    P -- "no" --> E["Estimate characters from keys<br/>(pinyin syllables on commit)"]
    E --> F1["Stored, flagged <i>estimated</i>"]
    P -- "yes" --> S["Wait for typing to settle<br/>150 ms · 30 ms after Return/Tab/Esc<br/>or during a long burst"]
    S --> R["Read focused field text"]
    R --> D["Diff against previous snapshot"]
    D --> C{"Composition<br/>still open?"}
    C -- "yes" --> H["Hold trailing pinyin letters<br/>until they resolve"] --> S
    C -- "no" --> A["Attribute the change"]
    A --> T["Typed → counted by script<br/>(Han · Latin · digit · other)"]
    A --> I["More than the keys explain →<br/>inserted (completion)"]
    A --> V["After ⌘V → pasted<br/>(counted, never stored)"]
    A --> X["After Backspace / ⌘X → deleted"]
    T --> F2["Stored as <i>exact</i>"]
    T -. "recording on" .-> ENC["Text encrypted with AES-256-GCM"]
```

Cases the engine handles explicitly, each with a test: inline pinyin held until it resolves · Shift-toggled English inside a Chinese input method · Escape cancelling a composition · candidates picked with the mouse · chat fields that empty themselves on Return · accepted code completions · paste · undo · selection replaced by typing · password fields.

### Data model

The statistics tables hold counters only (the diagram renames the `end` columns to `finish`). Raw key sequences are never stored, so the database cannot be used to reconstruct what you typed.

```mermaid
erDiagram
    DEVICE ||--o{ MINUTE_STAT : records
    DEVICE ||--o{ KEY_STAT : records
    DEVICE ||--o{ SESSION : records
    APP ||--o{ MINUTE_STAT : "typed in"
    APP ||--o{ SESSION : "typed in"
    SESSION ||--o| CONTENT_SEGMENT : "may have text"
    DEVICE {
        text id PK "per install"
        text name
        real first_seen
    }
    APP {
        text bundle_id PK
        text name
        text category "code, docs, chat, browser, other"
        int user_set
    }
    MINUTE_STAT {
        text device_id PK
        int minute PK "UTC epoch minute"
        text bundle_id PK
        text input_source PK
        int utc_offset
        int keystrokes
        int han
        int latin
        int digit
        int other
        int estimated_chars
        int inserted_chars
        int pasted_chars
        int backspaces
        int composition_backspaces
        int deleted_chars
        int pastes
        int copies
        int cuts
        int undos
        int active_ms
    }
    KEY_STAT {
        text device_id PK
        text day PK "local date"
        int key_code PK
        int presses
        int followed_by_backspace
    }
    SESSION {
        text id PK
        text device_id
        text bundle_id
        real start
        real finish "column name: end"
        int utc_offset
        int keystrokes
        int chars
        int backspaces
        int peak_kpm
    }
    CONTENT_SEGMENT {
        text session_id PK
        text device_id
        text bundle_id
        real start
        real finish "column name: end"
        int char_count
        blob inserted "AES-GCM ciphertext"
        blob deleted "AES-GCM ciphertext"
    }
    META {
        text key PK "e.g. text erase watermark"
        text value
    }
```

### Permissions and switches

```mermaid
flowchart LR
    L["Launch"] --> IM{"Input Monitoring<br/>granted?"}
    IM -- "no" --> B1["Banner → System Settings"] --> IM
    IM -- "yes" --> TAP["Start event tap"]
    TAP --> SW{"Exact counts<br/>switch on?"}
    SW -- "off" --> EST["Estimate layer only"]
    SW -- "on" --> AXQ{"Accessibility<br/>granted?"}
    AXQ -- "no" --> B2["Banner: Allow / Use estimates"] --> AXQ
    AXQ -- "yes" --> EX["Exact layer per app<br/>(see Capture diagnostics)"]
    EX --> REC{"Record text<br/>switch on?"}
    REC -- "off" --> CNT["Counters only"]
    REC -- "on" --> TXT["Counters + encrypted text"]
```

| Permission | Needed for | Without it |
|---|---|---|
| Input Monitoring | Counting key presses | Nothing is recorded |
| Accessibility | Exact character counts, text recording | Counts are estimates; no text |

### Backup and moving between Macs

```mermaid
flowchart LR
    subgraph A["Mac A"]
        DBA[("Database")] --> PAY["Payload<br/>counters + decrypted text"]
        PAY --> Z["zlib"] --> SEAL["AES-256-GCM<br/>key = PBKDF2(password, salt, 600k)"]
    end
    SEAL --> FILE[".typetrace file"]
    FILE --> OPEN["Password → open<br/>size and type checks"]
    subgraph B["Mac B"]
        OPEN --> MERGE["Merge<br/>counters: larger value wins<br/>sessions/text: by id"]
        MERGE --> WM{"Older than an<br/>erase watermark?"}
        WM -- "yes" --> SKIP["Skip text"]
        WM -- "no" --> REENC["Re-encrypt text<br/>with Mac B's key"]
        REENC --> DBB[("Database")]
    end
```

Importing is safe to repeat: counters and session totals never go down, and app names and categories you set on this Mac are kept. Each Mac keeps its own device id, so merged history can still be told apart.

## Privacy

TypeTrace sees your keyboard, so the rules are strict and enforced where possible:

- **No networking code.** The app has no telemetry and no update checker. CI fails if the sources match a list of common networking and process-spawning APIs ([tools/check_no_network.sh](tools/check_no_network.sh)); that is a text check, a guard against accidents rather than a proof.
- **Text recording is opt-in.** Recorded text is encrypted per segment with AES-256-GCM; the key lives in your login Keychain, never in the database.
- **Passwords are never recorded.** macOS hides secure input from every app, and secure text fields are skipped as well.
- **Pasted text is counted but never stored** — clipboards often hold secrets. Anything typed in the same moment as a paste is not stored either.
- **No plaintext search index.** Search decrypts in memory after you unlock. The Content page locks again when you leave it or after five idle minutes.
- **Retention.** Text is deleted automatically after a period you choose (default 90 days). Erased text is not restored by later imports.

*Honest scope:* the unlock step (Touch ID or your Mac password) is an in-app gate. Encryption protects your text if the database file is copied or backed up elsewhere; it does not defend against malware already running as you with Keychain access.

## Install

1. Download `TypeTrace-0.9.2.zip` from [Releases](https://github.com/AndyUneducated/TypeTrace/releases/latest), unzip it and drag `TypeTrace.app` to Applications.
2. The first time you open it, macOS blocks it because this build is not notarized by Apple. Open *System Settings → Privacy & Security* and click **Open Anyway** near the bottom.
3. Grant Input Monitoring and Accessibility when asked.

The download is an ad-hoc signed universal build (Apple silicon and Intel). macOS ties permissions to an app's signature, so **after every update you have to grant the two permissions again**: remove the old TypeTrace entry from the list in System Settings, then add it back. Building from source with your own signing identity avoids that.

## Build from source

Requirements: macOS 14+, Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open TypeTrace.xcodeproj
```

Set your own team under *Signing & Capabilities* (or change `DEVELOPMENT_TEAM` in `project.yml`). Use a stable signing identity: macOS ties the two permissions to the app's signature, so an ad-hoc build has to be granted them again after every rebuild.

Run the core tests without Xcode:

```bash
swift test --package-path Packages/TypeTraceKit
```

Try the app with sample data and no permissions (build into `./build` first):

```bash
xcodebuild -project TypeTrace.xcodeproj -scheme TypeTrace -derivedDataPath build build
```

```bash
build/Build/Products/Debug/TypeTrace.app/Contents/MacOS/TypeTrace --demo
```

## Verifying capture

After granting both permissions, open **Settings → Capture diagnostics**. Type a little in each app you care about; the list shows which layer is in effect per app and, if it is an estimate, why. Worth checking: Notes, Safari, Chrome, VS Code, WeChat, Feishu / Slack, Terminal — each with your Chinese input method.

If an app's numbers look wrong, turn on the diagnostic log. It records numbers and the names of the rules applied, never anything you typed:

```bash
defaults write dev.typetrace.app traceEnabled -bool YES
```

Restart TypeTrace; the log is written to `~/Library/Application Support/TypeTrace/trace.log`. Turn it off again with `defaults delete dev.typetrace.app traceEnabled`.

`tools/livetest` is the driver used for live testing: it types known keys into one chosen app and reads back what actually landed in the field, for comparison with TypeTrace's counters.

Known limits:

- Electron apps are asked to expose their text automatically (a harmless request). Chromium-based browsers need a stronger request that can change their window behaviour, so that one is an opt-in switch in Settings.
- Terminals always use the estimate (their "text field" is the whole scrollback).
- Fields larger than 65,536 characters fall back to the estimate.
- Non-pinyin input methods (Wubi, Japanese, Korean) are estimated roughly when the exact layer is unavailable.

## Project layout

```text
App/                      SwiftUI app target
  Capture/                event tap, Accessibility reader, focus observer, Keychain
  State/                  AppState, time range, data actions, formatting
  DesignSystem/           theme tokens and shared components
  Views/                  pages
Packages/TypeTraceKit/    engine, storage, analysis, backup + tests
docs/design.md            design document and milestones
tools/                    icon, translations, screenshots, no-network check
project.yml               XcodeGen spec
```

## Roadmap

- Field verification of capture across apps and input methods, then a 1.0 release
- Developer ID signing and notarization for a downloadable build
- Per-device filter in the analysis pages (data is already stored per device)
- Windowed Accessibility reads for very large documents

## License

[MIT](LICENSE)
