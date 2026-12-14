import AppKit
import LocalAuthentication
import TypeTraceKit
import UniformTypeIdentifiers

/// Text access, backup, export and erase. Kept apart from `AppState`'s settings.
extension AppState {
    enum Retention: Int, CaseIterable, Identifiable {
        case days30 = 30, days90 = 90, year = 365, forever = 0
        var id: Int { rawValue }
    }

    /// The key for typed text. Loading it may show a Keychain prompt once.
    func contentCipher() -> ContentCipher? {
        if let cached = cachedCipher { return cached }
        let keyData = AppState.isDemo ? ContentCipher.generateKeyData() : try? KeychainKey.loadOrCreate()
        cachedCipher = keyData.map(ContentCipher.init(keyData:))
        return cachedCipher
    }

    /// Asks for Touch ID or the login password before text is shown.
    func unlockContent() async -> Bool {
        if AppState.isDemo { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                  localizedReason: text("show the text you typed"))) ?? false
    }

    /// Removes text older than the retention period. Counters are kept.
    func applyRetention() {
        guard retention != .forever, !AppState.isDemo else { return }
        let cutoff = Date().timeIntervalSince1970 - Double(retention.rawValue) * 86400
        let store = store
        Task.detached(priority: .utility) { _ = try? store.eraseText(before: cutoff, permanent: false) }
    }

    // MARK: Backup

    func exportBackup(password: String) async -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "TypeTrace-\(Date().formatted(.iso8601.year().month().day())).typetrace"
        panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let url = panel.url else { return nil }
        prepareToQuit()   // write anything still in memory first
        let store = store, cipher = contentCipher()
        if cipher == nil, ((try? store.textSegmentCount()) ?? 0) > 0 {
            return text("The text key could not be read from the Keychain, so the backup was not made.")
        }
        do {
            try await Task.detached(priority: .userInitiated) {
                let payload = try store.exportPayload(cipher: cipher)
                try BackupArchive.seal(payload, password: password).write(to: url, options: .atomic)
            }.value
            return nil
        } catch {
            return describe(error)
        }
    }

    func importBackup(password: String, url: URL) async -> Result<ImportSummary, BackupFailure> {
        let store = store, cipher = contentCipher()
        do {
            let summary = try await Task.detached(priority: .userInitiated) {
                let payload = try BackupArchive.open(try Data(contentsOf: url), password: password)
                return try store.importPayload(payload, cipher: cipher)
            }.value
            applyRetention()
            bumpRevision()
            return .success(summary)
        } catch {
            return .failure(BackupFailure(message: describe(error)))
        }
    }

    func chooseBackupFile() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return await panel.begin() == .OK ? panel.url : nil
    }

    func exportCSV() async -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "TypeTrace-\(Date().formatted(.iso8601.year().month().day())).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard await panel.begin() == .OK, let url = panel.url else { return nil }
        prepareToQuit()
        let store = store
        do {
            try await Task.detached { try store.exportCSV().write(to: url, atomically: true, encoding: .utf8) }.value
            return nil
        } catch {
            return describe(error)
        }
    }

    func eraseAllText() {
        discardPendingText()
        _ = try? store.eraseText(before: Date().timeIntervalSince1970, permanent: true)
        bumpRevision()
    }

    func eraseEverything() {
        discardPendingText()
        prepareToQuit()
        try? store.eraseEverything()
        bumpRevision()
    }

    private func describe(_ error: Error) -> String {
        switch error as? BackupError {
        case .wrongPassword: text("The password is wrong, or the file is damaged.")
        case .notABackup: text("This is not a TypeTrace backup file.")
        case .unsupportedFormat: text("This backup was made by a newer version of TypeTrace.")
        case .emptyPassword: text("Enter a password.")
        case .invalidData: text("This backup contains invalid data and was not imported.")
        case .tooLarge: text("This backup is too large to open.")
        case nil: error.localizedDescription
        }
    }
}

struct BackupFailure: Error {
    var message: String
}
