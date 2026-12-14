import NaturalLanguage
import SwiftUI
import TypeTraceKit

/// The typed-text timeline. Nothing is decrypted until the user unlocks.
struct ContentView: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var unlocked: Bool

    /// `startUnlocked` is only used for demo screenshots.
    init(startUnlocked: Bool = false) {
        _unlocked = State(initialValue: startUnlocked && AppState.isDemo)
    }

    @State private var day = Date()
    @State private var query = ""
    @State private var segments: [Store.StoredContent] = []
    @State private var names: [String: String] = [:]
    @State private var activity = ActivityClock()

    private struct Key: Equatable { var day: Date; var query: String; var revision: Int; var unlocked: Bool }

    var body: some View {
        Page(title: "Content") {
            if !unlocked {
                locked
            } else {
                controls
                if segments.isEmpty {
                    Card {
                        Text(query.isEmpty ? "No text recorded on this day" : "No matches")
                            .font(Theme.Typography.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                } else {
                    if query.isEmpty { summary }
                    Card { timeline }
                }
            }
        }
        .task(id: Key(day: Calendar.current.startOfDay(for: day), query: query, revision: state.revision, unlocked: unlocked)) {
            await load()
        }
        .onDisappear { lock() }
        .onContinuousHover { _ in activity.touch() }
        .task(id: unlocked) {
            // Lock again after five idle minutes.
            while unlocked {
                try? await Task.sleep(for: .seconds(30))
                if activity.idleSeconds > 300 { lock() }
            }
        }
    }

    private func lock() {
        unlocked = false
        segments = []
        query = ""
    }

    private func load() async {
        guard unlocked, let cipher = state.contentCipher() else { return }
        activity.touch()
        let store = state.store
        let start = Calendar.current.startOfDay(for: day).timeIntervalSince1970
        let needle = query.trimmingCharacters(in: .whitespaces)
        let loaded = await Task.detached(priority: .userInitiated) { () -> [Store.StoredContent] in
            if needle.isEmpty {
                return (try? store.content(from: start, to: start + 86400, cipher: cipher)) ?? []
            }
            // Search decrypts in memory; no plaintext index is ever written.
            let all = (try? store.content(from: 0, to: 4_102_444_800, cipher: cipher)) ?? []
            return all.filter { $0.inserted.localizedCaseInsensitiveContains(needle) }.reversed()
        }.value
        guard !Task.isCancelled else { return }
        segments = loaded
        let apps = (try? store.apps(from: 0, to: 4_102_444_800)) ?? []
        names = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0.displayName) })
    }

    private var locked: some View {
        Card {
            VStack(spacing: Theme.Spacing.l) {
                Image(systemName: state.recordContent ? "lock.fill" : "text.badge.xmark")
                    .font(.system(size: 34)).foregroundStyle(Theme.Palette.accent)
                if state.recordContent {
                    Text("Your typed text is locked").font(.system(size: 15, weight: .semibold))
                    Text("Text is stored encrypted on this Mac and only shown after you confirm it is you.")
                        .font(Theme.Typography.caption).foregroundStyle(.secondary)
                    Button("Unlock") {
                        Task { unlocked = await state.unlockContent() }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Text("Text recording is off").font(.system(size: 15, weight: .semibold))
                    Text("TypeTrace only counts characters. Turn on “Record typed text” in Settings to keep what you type, encrypted on this Mac.")
                        .font(Theme.Typography.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if (try? state.store.textSegmentCount()) ?? 0 > 0 {
                        Button("Unlock earlier text") { Task { unlocked = await state.unlockContent() } }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        }
    }

    private var controls: some View {
        HStack(spacing: Theme.Spacing.m) {
            Button { day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day } label: { Image(systemName: "chevron.left") }
            DatePicker("", selection: $day, in: ...Date(), displayedComponents: .date).labelsHidden().fixedSize()
            Button { day = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day } label: { Image(systemName: "chevron.right") }
                .disabled(Calendar.current.isDateInToday(day))
            Spacer()
            TextField("Search all text", text: $query)
                .textFieldStyle(.roundedBorder).frame(width: 240)
            Button { lock() } label: { Label("Lock", systemImage: "lock") }
        }
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.l) {
            Card("Most typed") { TermList(terms: Terms.top(in: segments.map(\.inserted)), color: Theme.Palette.accent) }
            Card("Most deleted") {
                TermList(terms: Terms.count(segments.flatMap(\.deleted).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
                         color: Theme.Palette.secondary)
            }
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            ForEach(segments) { segment in
                HStack(alignment: .top, spacing: Theme.Spacing.m) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.clock(segment.start, locale: locale)).monospacedDigit()
                        if !query.isEmpty {
                            Text(Date(timeIntervalSince1970: segment.start).formatted(.dateTime.month().day().locale(locale)))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .font(Theme.Typography.caption).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                    AppIcon(bundleID: segment.bundleID)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(names[segment.bundleID] ?? segment.bundleID).font(Theme.Typography.caption).foregroundStyle(.secondary)
                        Text(verbatim: segment.inserted).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !segment.deleted.isEmpty {
                            HStack(spacing: Theme.Spacing.s) {
                                Image(systemName: "delete.left").foregroundStyle(.secondary)
                                ForEach(Array(segment.deleted.prefix(8).enumerated()), id: \.offset) { _, piece in
                                    Text(verbatim: piece).strikethrough().lineLimit(1)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Theme.Palette.secondary.opacity(0.12), in: Capsule())
                                }
                            }
                            .font(Theme.Typography.caption)
                        }
                    }
                }
                if segment.id != segments.last?.id { Divider() }
            }
        }
    }
}

/// Last time the user did anything on the page. A reference type, so noting
/// activity does not redraw the view.
@MainActor
final class ActivityClock {
    private var last = Date()
    func touch() { last = Date() }
    var idleSeconds: TimeInterval { Date().timeIntervalSince(last) }
}

struct TermList: View {
    @Environment(\.locale) private var locale
    let terms: [(term: String, count: Int)]
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            let top = max(1, terms.first?.count ?? 1)
            ForEach(Array(terms.prefix(6).enumerated()), id: \.offset) { _, item in
                HStack(spacing: Theme.Spacing.m) {
                    Text(verbatim: item.term).lineLimit(1).frame(width: 110, alignment: .leading)
                    ProportionBar(fraction: Double(item.count) / Double(top), color: color)
                    Text(Format.number(item.count, locale: locale)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
                .font(Theme.Typography.caption)
            }
        }
        .frame(minHeight: 110, alignment: .top)
        .emptyState(terms.isEmpty, "Not enough typing yet")
    }
}

enum Terms {
    /// Most frequent words (Chinese is segmented into words, not single characters).
    static func top(in texts: [String]) -> [(term: String, count: Int)] {
        let tokenizer = NLTokenizer(unit: .word)
        var words: [String] = []
        for text in texts {
            tokenizer.string = text
            tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
                let word = String(text[range]).lowercased()
                if word.count >= 2, word.contains(where: \.isLetter), !stopwords.contains(word) { words.append(word) }
                return true
            }
        }
        return count(words)
    }

    static let stopwords: Set<String> = ["the", "and", "for", "are", "is", "in", "of", "to", "it", "on", "at", "be",
                                         "an", "as", "or", "if", "so", "we", "you", "this", "that", "with", "的", "了"]

    static func count(_ items: [String]) -> [(term: String, count: Int)] {
        Dictionary(grouping: items.filter { !$0.isEmpty }, by: { $0 }).map { ($0.key, $0.value.count) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
}
