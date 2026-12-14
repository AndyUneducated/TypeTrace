<p align="center">
  <img src="docs/images/icon.png" width="128" alt="TypeTrace icon">
</p>

<h1 align="center">字迹 (TypeTrace)</h1>

<p align="center">
  一个轻量、原生的 macOS 应用，记录你每天真正打了多少字。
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

<p align="center"><a href="README.md">English</a> · <b>简体中文</b></p>

<p align="center">
  <img src="docs/images/today-dark-zh.png" width="820" alt="Today">
</p>

> **状态：0.9，预览版。**
> 引擎、存储、分析和备份由 80 个测试函数覆盖。实时采集已在真机上用自动化按键做过对照测试
> （TextEdit 和 Chrome 中共 20 多个场景，逐一与输入框实际内容比对）。
> 微信等其他应用以及第三方输入法尚未逐一验证，见[验证采集](#验证采集)。
> 可在 [Releases](https://github.com/AndyUneducated/TypeTrace/releases/latest) 下载。

## 功能

- **统计真正上屏的字。** 通过输入法打出的中文按汉字计数，而不是按背后的拼音按键。
- **看产出和工作量，不做打字训练。** 字数、净产出（打出的减去删掉的）、实际打字时长、
  每天首次和末次按键、打字段落、休息、工作时间以外的占比，按日 / 周 / 月 / 年查看。
- **字都打在了哪里。** 按应用和分类（写代码、文档写作、聊天、浏览器）统计，分类可以自己改。
- **键盘热力图。** 哪些键按得最多，哪些键后面最常跟着退格。
- **可选的原文记录。** 默认关闭。开启后，你打的字加密保存在本机，通过 Touch ID 或本机密码验证后才显示。
- **报告。** 周报、月报、日历，以及只含数字的年度回顾图片。
- **数据属于你。** 应用内没有任何网络代码。可导出为单个加密备份文件，在另一台 Mac 上合并导入；
  也可导出 CSV 给表格软件。
- **支持英文和简体中文**，跟随系统或在应用内选择。

## 截图

| | |
|---|---|
| ![Trends](docs/images/trends-dark-en.png) | ![Workload](docs/images/workload-light-en.png) |
| ![Keyboard](docs/images/keyboard-light-en.png) | ![Apps](docs/images/apps-light-en.png) |
| ![Content](docs/images/content-light-zh.png) | ![Calendar](docs/images/reports-calendar-dark-en.png) |
| ![Year in review](docs/images/reports-year-light-en.png) | ![Settings](docs/images/settings-light-zh.png) |

所有截图使用内置的演示数据（`--demo`），不是任何人的真实打字记录。

## 工作原理

### 整体架构

单进程，四层结构。除界面和系统调用之外的所有逻辑都在 `TypeTraceKit` 这个 Swift 包里，用普通的值驱动，因此不需要任何权限就能测试。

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

### 从一次按键到一个数字

只靠监听按键，无法知道输入法最终让什么上了屏：`n-i-h-a-o-空格` 是两个汉字，但如果按的是回车，就是五个字母。所以字迹有两层采集：

- **精确层**（需要辅助功能权限）：打字停顿后读取当前输入框的文字，与上一次快照做差异比较。*屏幕上的内容才是事实，按键只是线索。*
- **估算层**（始终可用）：只根据按键估算，把拼音切分成音节。用于读不到输入框的场合，比如终端、画布类编辑器，或精确层关闭时。估算出来的数字在界面上会有标记。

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

引擎明确处理并各有测试的情况：行内拼音在上屏前暂不计数 · 中文输入法内用 Shift 切换的英文 · Esc 取消输入 · 用鼠标选候选词 · 回车后自动清空的聊天输入框 · 接受代码补全 · 粘贴 · 撤销 · 选中文字后直接输入替换 · 密码框。

### 数据模型

统计表里只有计数器（图中把 `end` 列写作 `finish`）。原始按键序列从不保存，所以无法用数据库还原你打过的内容。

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

### 权限与开关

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

| 权限 | 用途 | 没有时 |
|---|---|---|
| 输入监控 | 统计按键 | 不记录任何内容 |
| 辅助功能 | 精确字数、原文记录 | 字数为估算，不记录原文 |

### 备份与跨设备迁移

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

导入可以重复进行：统计数字和段落合计只增不减，你在这台 Mac 上设置的应用名称和分类也会保留。每台 Mac 保留自己的设备标识，合并后的历史仍然可以区分来源。

## 隐私

字迹能看到你的键盘输入，所以规则很严格，并尽可能用机制来保证：

- **没有网络代码。** 应用没有遥测，也没有更新检查。只要源码匹配到一份常见网络接口和启动子进程接口的清单，CI 就会失败（[tools/check_no_network.sh](tools/check_no_network.sh)）；这是文本检查，用来防止意外引入，并不是证明。
- **原文记录需要主动开启。** 原文按段落用 AES-256-GCM 加密，密钥保存在登录钥匙串中，不在数据库里。
- **密码永不记录。** macOS 会对所有应用隐藏安全输入，安全文本框也会被跳过。
- **粘贴的内容只计数，不保存**，因为剪贴板里经常有敏感信息。与粘贴同时打出的内容也不保存。
- **没有明文搜索索引。** 解锁后在内存中解密再搜索。离开内容页或空闲五分钟后会重新锁定。
- **保留期限。** 原文在你选定的期限后自动删除（默认 90 天）。已清除的原文不会被之后的导入恢复。

*如实说明保护范围：* 解锁这一步（Touch ID 或本机密码）是应用内的一道门。加密能在数据库文件被复制或备份到别处时保护原文；但无法防御已经以你的身份运行、并能访问钥匙串的恶意软件。

## 安装

1. 在 [Releases](https://github.com/AndyUneducated/TypeTrace/releases/latest) 下载 `TypeTrace-0.9.2.zip`，解压后把 `TypeTrace.app` 拖到「应用程序」。
2. 第一次打开时 macOS 会拦截，因为这个构建没有经过 Apple 公证。打开「系统设置 → 隐私与安全性」，在页面底部点击「仍要打开」。
3. 按提示授予「输入监控」和「辅助功能」两项权限。

这个安装包是临时签名（ad-hoc）的通用构建，支持 Apple 芯片和 Intel。macOS 把权限绑定到应用签名上，所以**每次更新后都需要重新授予这两项权限**：先在系统设置的列表里删除旧的 TypeTrace 条目，再重新添加。想避免这一步，可以用自己的签名身份从源码构建。

## 从源码构建

环境要求：macOS 14 及以上、Xcode 16 及以上、[XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open TypeTrace.xcodeproj
```

在 *Signing & Capabilities* 中换成你自己的团队（或修改 `project.yml` 里的 `DEVELOPMENT_TEAM`）。请使用固定的签名身份：macOS 把这两项权限绑定到应用签名上，临时签名的构建每次重新编译后都要重新授权。

不打开 Xcode 运行核心测试：

```bash
swift test --package-path Packages/TypeTraceKit
```

用演示数据试用，不需要任何权限（先构建到 `./build`）：

```bash
xcodebuild -project TypeTrace.xcodeproj -scheme TypeTrace -derivedDataPath build build
```

```bash
build/Build/Products/Debug/TypeTrace.app/Contents/MacOS/TypeTrace --demo
```

## 验证采集

授予两项权限后，打开 **设置 → 采集诊断**。在你关心的每个应用里打几个字，列表会显示每个应用当前使用的是哪一层；如果是估算，还会说明原因。建议检查：备忘录、Safari、Chrome、VS Code、微信、飞书 / Slack、终端，并分别使用你的中文输入法。

如果某个应用的数字看起来不对，可以打开诊断日志。它只记录数字和判断规则的名称，不含任何打字内容：

```bash
defaults write dev.typetrace.app traceEnabled -bool YES
```

重启字迹后，日志写在 `~/Library/Application Support/TypeTrace/trace.log`。用完后用 `defaults delete dev.typetrace.app traceEnabled` 关闭。

`tools/livetest` 是实测用的驱动程序：向指定应用发送已知按键，再读回输入框里实际的内容，用来和字迹的统计对照。

已知限制：

- Electron 应用会被自动请求公开文本（这个请求没有副作用）。Chromium 内核的浏览器需要更强的请求，可能改变浏览器窗口的行为，所以在设置里是一个可选开关。
- 终端始终使用估算（它的“输入框”其实是整个滚动缓冲区）。
- 超过 65,536 个字符的输入框会退回到估算。
- 精确层不可用时，非拼音输入法（五笔、日文、韩文）只能粗略估算。

## 项目结构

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

## 后续计划

- 在各类应用和输入法下完成采集的真机验证，然后发布 1.0
- 使用 Developer ID 签名并公证，提供可直接下载的安装包
- 在分析页面按设备筛选（数据已经按设备保存）
- 对超大文档改用窗口化的辅助功能读取

## 许可证

[MIT](LICENSE)
