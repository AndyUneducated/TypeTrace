# TypeTrace (字迹) — Design

Status: implemented through M5 as version 0.9 (see section 13) · 2026-12-13

## 1. Intent

TypeTrace is a light, native macOS app that records how much a person types
each day: characters that actually reach the screen (including Chinese typed
through an input method), typing speed, corrections, and — optionally — the
typed text itself.

**Why:** the owner is curious about their own output (产出量) and wants a
personal measure of workload (工作量). Improving speed or accuracy is *not* a
goal; those numbers are secondary.

## 2. Goals, non-goals, anti-goals

**Goals**

- Count characters that reach the screen, Chinese and English alike.
- Treat a Backspace/Delete press as one correction. No spell checking.
- Optional recording of the full typed text, browsable by time and app.
- A real windowed app (plus a menu bar item) with a modern, simple,
  self-explanatory UI and one consistent visual style.
- Strong analysis: output, workload, rhythm, apps, keyboard, reports.
- Strong data protection: no network code, encrypted text, Touch ID gate.
- Complete export / import so data can move between Macs.
- English and Simplified Chinese UI.

**Non-goals**

- App blacklist. Spell checking. Cloud sync. Mac App Store distribution.
- Mouse / window-title tracking. Coaching or typing training.

**Anti-goals** (would make the project a failure even if it "works")

- Any typed text or raw key sequence leaving the machine, or being stored
  unencrypted.
- Recording passwords.
- A heavy app: no Electron, no background daemon zoo, no telemetry.

## 3. Constraints

- macOS 14+, Apple silicon and Intel. Swift, SwiftUI, Swift Charts.
- Not sandboxed (global key listening is incompatible with the sandbox);
  hardened runtime; distributed through GitHub Releases.
- Two TCC permissions: **Input Monitoring** (always needed) and
  **Accessibility** (only for the precise layer; user-controlled switch).
- Public repository `AndyUneducated/TypeTrace`. Commit messages and docs in
  English (Chinese in parentheses where it helps).

## 4. Approaches considered — how on-screen text is captured

| # | Approach | Trade-off | Verdict |
|---|----------|-----------|---------|
| 1 | Key listener + Accessibility: read the focused text field before/after typing and diff it | Exact characters and text, works with any input method; coverage varies by app (see 5.1 "Coverage") | **Primary** |
| 2 | Key listener only; estimate Chinese characters from pinyin keystrokes and commit keys | Works everywhere; counts are estimates, Chinese text is unavailable | **Fallback** |
| 3 | Ship our own input method | Exact, but the user must switch input method; a second product | Rejected |

Chosen by the owner: **1 as primary, 2 as fallback.** Every stored number
carries a precision flag (`exact` / `estimated`) and the UI distinguishes them.

## 5. Architecture

```
┌──────────────────────── TypeTrace.app (single process) ────────────────────────┐
│  UI (SwiftUI)        MenuBarExtra · main window · settings · onboarding        │
│  ─────────────────────────────────────────────────────────────────────────────  │
│  Analysis            queries → view models (trends, workload, apps, keyboard)  │
│  ─────────────────────────────────────────────────────────────────────────────  │
│  Pipeline            KeyEvent → Classifier → SessionTracker → Aggregator       │
│                      CompositionTracker (IME state) · TextDiff · PinyinEstimator│
│  ─────────────────────────────────────────────────────────────────────────────  │
│  Capture             EventTapSource (CGEventTap, listen-only)                  │
│                      AccessibilityReader (focused element value / caret)       │
│                      InputSourceMonitor (TIS) · FrontmostAppMonitor            │
│  ─────────────────────────────────────────────────────────────────────────────  │
│  Storage             SQLite (GRDB) · ContentCipher (AES-GCM) · Keychain key    │
│                      BackupArchive (export / import)                           │
└─────────────────────────────────────────────────────────────────────────────────┘
```

Code layout:

- `Packages/TypeTraceKit` — a Swift package holding everything that is not UI:
  `Model`, `Pipeline`, `Storage`, `Analysis`, `Backup`. Pure logic is driven by
  plain value-type events, so it is fully unit-testable with `swift test`
  without any system permission.
- `App/` — the SwiftUI app target: capture adapters that touch system APIs,
  views, design system, localization, assets.
- `project.yml` — XcodeGen spec; the `.xcodeproj` is generated, not committed.

### 5.1 Capture layers

**Base layer (always on, Input Monitoring).** A listen-only `CGEventTap` for
`keyDown` / `flagsChanged`. For each key we keep only: timestamp, key code,
modifier flags, a coarse class (letter, digit, punctuation, space, return,
backspace, forward-delete, navigation, shortcut), the frontmost app bundle id
and the current input source id. **Key sequences are never persisted** — only
per-minute and per-key counters — so the stats database cannot be used to
reconstruct text.

**Precise layer (switch, Accessibility).** After typing settles, read the
focused UI element's value and caret through the Accessibility API and diff
against the previous snapshot (`TextDiff`: common prefix / common suffix →
inserted and deleted strings). The inserted string gives exact counts by
script (Han, Latin, digit, other) and, if content recording is on, the text.

Settle points: 150 ms after the last key (coalesced), and immediately
*before* Return / Tab / Escape are processed downstream is impossible with a
listen-only tap, so those keys trigger an immediate read instead of waiting.

**The diff is the truth; key events are only hints.** A key listener cannot
know an input method's real state (Shift toggles to English inside the same
input source, Escape cancels, candidates can be picked with the mouse,
`- = [ ]` page candidates, Return commits raw letters). Therefore:

- Under a CJK input source, a trailing run of Latin letters directly before
  the caret is held as *pending* (it may be uncommitted pinyin shown inline).
  It is resolved at the next settle: if it turned into Han characters, those
  are counted; if it is still there after the composition ended (a commit
  key was seen, or focus moved), it is counted as Latin.
- Backspace while a composition is pending edits the pinyin buffer, not the
  text. It is counted in a separate `composition_backspaces` counter and
  adds nothing to `deleted_chars`.

Attribution rules:

- **Typed** = inserted characters, capped at the number of printable keys
  (for Han: commit events) seen since the last snapshot. Anything above the
  cap (accepted completions, text replacement, snippets) goes to *inserted*.
- **Pasted** = inserted after ⌘V. Counted, never stored as text (clipboards
  often hold secrets).
- **Deleted** is only counted when Backspace, Forward Delete, ⌘X or a
  selection-replace preceded the diff. ⌘Z / ⇧⌘Z diffs are ignored.
- A field that shrinks right after Return (chat apps clearing on send) is a
  baseline reset, not a deletion. Keys that were never diffed because the
  field vanished first are credited through the estimator and flagged
  `estimated`.
- Changes with no key events at all are ignored.
- Focus change or app switch resets the baseline.
- Elements with subrole `AXSecureTextField` are skipped. While
  `IsSecureEventInputEnabled()` is true the tap receives nothing; the UI
  shows "paused: secure input" rather than a silent zero.
- Large documents: anchor on `AXNumberOfCharacters` + `AXSelectedTextRange`
  and read a window around the caret with `AXStringForRange`; cap the window
  (64 KB). `AXUIElementSetMessagingTimeout` bounds every call (100 ms); on
  timeout the keys fall back to the estimate.

**Coverage.** Accessibility text is not uniformly available:

- Native AppKit / SwiftUI / WebKit fields: good.
- Chromium and Electron apps (Chrome, VS Code, Slack, Feishu, …) build no
  accessibility tree until asked. TypeTrace sets `AXManualAccessibility` on
  Electron apps (side-effect free) and does **not** force
  `AXEnhancedUserInterface` on Chromium by default (it can change window
  behaviour); it is an opt-in setting.
- Terminals expose the whole scrollback, so command output would look like
  typing: known terminals are pinned to the estimate.
- Canvas editors (Google Docs) expose nothing: estimate.

A per-app capability cache (`exact` / `estimate-only`, with the reason) is
kept and shown on a **Capture diagnostics** page so the owner can see, per
app, which layer is in effect.

**Threading.** The tap runs on its own run-loop thread and only enqueues
events. Accessibility reads happen on a separate serial queue, never in the
tap callback. The tap is re-enabled on `tapDisabledByTimeout` /
`tapDisabledByUserInput`, and recreated after a permission grant.

**Fallback (estimated).** When the precise layer is off or the element is
unreadable: Latin keys count one character each; under a CJK input method the
composition buffer is segmented into pinyin syllables (`PinyinEstimator`) and
each syllable counts as one Han character on commit; non-pinyin input methods
count one character per commit. These rows are flagged `estimated`.

### 5.2 Sessions and time

- *Active time*: sum of gaps between consecutive keys shorter than 5 s.
- *Typing session*: keys in the same app with gaps under 30 s.
- *Burst*: keys with gaps under 2 s; burst speed is the peak rolling rate.
- Speed is characters per active minute (字/分钟); for Latin text also
  words per minute (chars / 5).

### 5.3 Data model (SQLite)

| Table | Key | Contents |
|-------|-----|----------|
| `device` | `id` (UUID) | name, model, first seen |
| `app` | `bundle_id` | display name, category (code / docs / chat / browser / other), user override flag |
| `minute_stat` | `device_id, minute, bundle_id, input_source` | keystrokes, han, latin, digit, other chars, `estimated_chars` (how many of those are estimates), inserted chars, pasted chars, backspaces, composition backspaces, deleted chars, pastes, copies, cuts, undos, active ms, UTC offset |
| `key_stat` | `device_id, day (local date), key_code` | presses, presses followed by backspace |
| `session` | `id` (UUID) | device, app, start, end, chars, keystrokes, backspaces, peak speed |
| `content_segment` | `id` (UUID) | device, session, app, start, end, char count, nonce + ciphertext (inserted text), nonce + ciphertext (deleted text) |
| `meta` | `key` | schema version, settings that must travel with a backup |

`minute` is a UTC epoch-minute; the row also stores the UTC offset in effect,
so "first key of the day" and hourly charts follow the local time at which
the typing happened. One row per minute holds both exact and estimated
characters (no precision in the key), so nothing is double-counted. The base
layer owns keystrokes, backspaces and active time; the precise layer owns
character classes and deleted characters when it is available.

The device id is generated per install and stored outside the database; a
backup restored on another Mac keeps the original device's rows under the
original id and never adopts it as "this device".

All analysis is SQL aggregation over `minute_stat` (day / week / month / year,
by hour, by app, by category), plus `session` for rhythm and focus.

### 5.4 Data protection

- **No networking code.** CI fails if the sources import `Network`,
  reference `URLSession` / `CFNetwork` / `NWConnection`, or spawn `Process`.
  Consequently there is no update checker either.
- **Typed text** is encrypted per segment with AES-256-GCM (CryptoKit). The
  256-bit key lives in the Keychain, never in the database or a file. The
  stats tables hold only counters. There is **no plaintext search index**:
  search decrypts in memory after unlock. Pasted text is never stored.
  SQLite runs with `secure_delete=ON`; purges are followed by a WAL
  checkpoint + truncate.
- **Viewing text** requires Touch ID / password (LocalAuthentication); the
  unlocked state lapses when the window closes or after 5 minutes idle.
  *Honest scope:* this is an in-app gate. Encryption protects the text if
  the database file is copied, backed up or synced elsewhere; it does not
  defend against malware already running as the same user with Keychain
  access.
- **Retention:** text auto-purges after a chosen period (default 90 days,
  "forever" available); counters are kept indefinitely.
- **Passwords:** secure fields and secure-input mode are skipped (see 5.1).
- **Erase:** one action wipes text only, or everything.
- Database file permissions `0600` inside
  `~/Library/Application Support/TypeTrace/`.

### 5.5 Export / import

- **Full backup** (`.typetrace`): all tables as JSON, text decrypted and
  re-encrypted under a key derived from a user password (PBKDF2-SHA256,
  600k rounds, random salt) with AES-256-GCM. Versioned header.
- **Plain export:** CSV / JSON of counters only (never text) for spreadsheets.
- Backups carry a text-erase watermark (the latest "erase text before T"
  the user performed); import never resurrects text older than the local or
  imported watermark.
- **Import** merges by primary key: counters for the same
  `(device, minute, app, …)` row are replaced, never summed; sessions and
  segments dedupe by UUID. Each row keeps its device id, so the UI can show
  one device or all devices combined.

### 5.6 App shell

- Menu bar item shows today's count; popover with today's headline numbers
  and a pause switch. Main window opens from it.
- **Signing.** Development builds use a stable Apple Development identity so
  permission grants survive rebuilds. Public releases have no Developer ID
  yet: v1 ships as build-from-source plus an ad-hoc-signed zip, and the
  README says plainly that an ad-hoc build must be re-granted its two
  permissions after every update. At launch the app preflights both grants
  and shows a banner when a grant has gone stale. Notarized Developer ID
  releases are a follow-up once a certificate exists.
- Runs as an accessory app; becomes a regular (Dock) app while the main
  window is open. Launch at login via `SMAppService`.
- Onboarding explains and requests the two permissions step by step, and the
  app keeps working (with visibly degraded precision) when Accessibility is
  denied.

## 6. Analysis catalogue

**Output** — characters today / week / month / year; net output (typed −
deleted) and retention rate; comparison with last week and the 30-day
average; percentile vs. own history; friendly equivalents (A4 pages, book
length); Chinese / English ratio; input-method share; paste / copy / undo
counts; yearly heat-map.

**Workload** — active typing time; first and last key of the day; breaks;
after-hours and weekend share (work hours configurable); app categories;
focus (long single-app sessions, app-switch rate); fatigue curve (speed and
correction rate over session length).

**Speed & corrections** — average and burst speed, distribution; correction
rate by hour and by app.

**Keyboard** — key heat-map; keys most often followed by Backspace.

**Content** (only when recording is on) — timeline by day and app, full-text
search, most-deleted and most-typed terms.

**Reports** — weekly / monthly summary page; year-in-review image (numbers
only); calendar view with per-day drill-down.

## 7. UI and visual language

Sidebar navigation: Today · Trends · Workload · Apps · Keyboard · Content 🔒 ·
Reports · Settings.

- One big number per page, three or four supporting figures, then charts.
- Every chart element is clickable and drills into its detail.
- One shared time-range control (day / week / month / year).
- **Design system** (`App/DesignSystem`): one accent colour (also used in
  the icon), a fixed spacing scale, one card style, one chart palette,
  SF Pro / SF Rounded numerals, SF Symbols only. Light and dark modes.
  Estimated values use a lighter, hatched style everywhere.
- **Icon** (direction B): a text caret beside three rising bars on the
  accent-colour rounded square.

## 8. Localization

String Catalog with `en` and `zh-Hans`; follows the system by default, with
an in-app override. Numbers, dates and report images are locale-aware.

## 9. Testing and quality

- `swift test` on `TypeTraceKit`: classifier, composition tracker, pinyin
  segmentation, text diff, session/active-time maths, aggregation, storage
  migrations, cipher round-trips, backup export→import, merge rules.
- App target: build must pass with warnings treated seriously; view models
  tested against an in-memory database seeded with demo data.
- A `--demo` launch argument loads deterministic sample data (also used for
  README screenshots).
- Every milestone: run tests → code review → fix findings → commit → push.
- GitHub Actions: build + test on macOS.

**Cannot be automated:** granting Input Monitoring / Accessibility. Live
capture must be confirmed by the owner on their Mac; everything downstream of
the event source is tested with synthetic events.

## 10. Milestones

| # | Milestone | Done when |
|---|-----------|-----------|
| M0 | Foundation | Repo public; XcodeGen project builds an empty windowed + menu bar app with a stable signing identity; design system tokens; app icon; README skeleton with badges; CI green |
| M1 | Engine (both layers, pure logic) & storage | Event model, classifier, pinyin estimator, text diff with pending-composition and attribution rules, session tracker, minute aggregator, SQLite schema, content cipher — all unit-tested with synthetic events, including Shift-toggle, Escape, mouse-pick, paging, clear-on-Return and completion cases |
| M2 | Live capture, shell & Today | Event tap + Accessibility reader wired on their own threads; onboarding / permission flow with stale-grant banner; **Capture diagnostics** page (the owner's check of real apps and input methods); menu bar popover; Today page on live data; pause; launch at login |
| M3 | Analysis pages | Trends, Workload, Apps (with categories), Keyboard; shared range control and drill-down; demo data mode |
| M4 | Content & backup | Encrypted content segments, retention purge, Touch ID–gated timeline and in-memory search; full backup export / import with merge and watermark; CSV / JSON export; erase |
| M5 | Reports & release | Weekly / monthly reports, year in review image, calendar; both languages complete; README with diagrams and screenshots (EN + 中文); v1.0.0 release |

Manual test matrix for the owner (cannot be automated): Notes, Safari,
Chrome, VS Code, WeChat, Feishu/Slack, Terminal × Apple Pinyin and one
third-party input method, checked on the Capture diagnostics page.

## 11. Left to the builder

Exact chart types per page, copywriting, animation, category seed list for
common apps, and the pinyin syllable table source.

## 12. Calls made by the builder (not explicitly chosen by the owner)

- After review: the diff-is-truth composition model, attribution caps,
  clear-on-Return handling, per-app capability cache, the single-row
  precision model, per-install device id, erase watermark, and moving the
  precise layer ahead of the analysis UI.
- Field-level AES-GCM for text instead of whole-database SQLCipher: the
  counters are not secret, it avoids a heavy native dependency, and the
  build stays plain SwiftPM.
- Raw key sequences are never stored, only counters.
- Default text retention 90 days; session gap 30 s; active gap 5 s.
- Commits authored as `AndyUneducated` with the GitHub no-reply address, so
  no personal e-mail is published in a public repository.

## 13. Implementation status (0.9)

All six milestones are implemented and pushed. Differences from the plan above:

- **Field-verified in part (0.9.2).** Live capture was checked with automated
  typing (`tools/livetest`) in TextEdit and Chrome against the real field
  contents. That found and fixed: stale input-source detection in a background
  app (now read from the `AppleSelectedInputSources` preference on every key),
  characters typed and backspaced between two reads, and chat fields emptied
  after Return. Other apps and third-party input methods are still unchecked.
- **Large fields** fall back to the estimate above 65,536 characters instead
  of using windowed `AXStringForRange` reads.
- **Per-device filter** is stored and queryable (`allDevices:`) but the
  analysis pages always show all devices combined.
- **Erase everything** clears this Mac; importing an older backup later
  restores counters (never erased text). The dialog says so.
- **Settle scheduling**: besides the 150 ms settle, a field is read at least
  once per second during a long burst, and a single read doubles as the final
  snapshot of the old field and the baseline of the new one on focus change.
- Security review additions: imported payloads are type- and range-checked,
  erase watermarks are capped, decompression and archive size are bounded,
  CSV fields are neutralised against formula injection.
