import SwiftUI
import TypeTraceKit

/// The "Your data" card in Settings: retention, backup, export, erase.
struct DataSettings: View {
    enum Sheet: Identifiable {
        case export, importFile(URL)
        var id: String {
            switch self {
            case .export: "export"
            case let .importFile(url): url.path
            }
        }
    }

    @Environment(AppState.self) private var state
    @State private var sheet: Sheet?
    @State private var message: String?
    @State private var confirmEraseText = false
    @State private var confirmEraseAll = false

    var body: some View {
        @Bindable var state = state
        Card("Your data") {
            SettingRow("Keep typed text for", "Older text is deleted automatically. Counts are always kept.") {
                Picker("", selection: $state.retention) {
                    Text("30 days").tag(AppState.Retention.days30)
                    Text("90 days").tag(AppState.Retention.days90)
                    Text("1 year").tag(AppState.Retention.year)
                    Text("Forever").tag(AppState.Retention.forever)
                }
                .labelsHidden().frame(width: 140)
            }
            Divider()
            SettingRow("Full backup", "One encrypted file with everything, including text. Use it to move to another Mac; importing merges and never duplicates.") {
                HStack {
                    Button("Export…") { sheet = .export }
                    Button("Import…") {
                        Task { if let url = await state.chooseBackupFile() { sheet = .importFile(url) } }
                    }
                }
            }
            Divider()
            SettingRow("Spreadsheet export", "Counts per minute as CSV. Never contains text.") {
                Button("Export CSV…") { Task { message = await state.exportCSV() } }
            }
            Divider()
            SettingRow("Erase", "Erasing cannot be undone, and erased text is not restored by later imports.") {
                HStack {
                    Button("Erase text…") { confirmEraseText = true }
                    Button("Erase everything…", role: .destructive) { confirmEraseAll = true }
                }
            }
            if let message {
                Text(verbatim: message).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.secondary)
            }
            Text("Nothing leaves this Mac unless you export it. TypeTrace contains no networking code.")
                .font(Theme.Typography.caption).foregroundStyle(.tertiary)
        }
        .sheet(item: $sheet) { sheet in
            PasswordSheet(sheet: sheet) { result in message = result }
        }
        .confirmationDialog("Erase all typed text?", isPresented: $confirmEraseText) {
            Button("Erase text", role: .destructive) { state.eraseAllText() }
        } message: {
            Text("Counts stay. The text itself is deleted for good.")
        }
        .confirmationDialog("Erase everything?", isPresented: $confirmEraseAll) {
            Button("Erase everything", role: .destructive) { state.eraseEverything() }
        } message: {
            Text("All counts, sessions and text are deleted from this Mac. Importing a backup later can bring counts back, but never erased text.")
        }
    }
}

struct PasswordSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    let sheet: DataSettings.Sheet
    let done: (String?) -> Void
    @State private var password = ""
    @State private var confirm = ""
    @State private var working = false
    @State private var error: String?

    private var isExport: Bool { if case .export = sheet { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Text(isExport ? "Protect this backup" : "Open backup").font(.system(size: 15, weight: .semibold))
            Text(isExport ? "Choose a password. Without it the backup cannot be opened, and it cannot be recovered."
                 : "Enter the password this backup was exported with.")
                .font(Theme.Typography.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
            if isExport {
                SecureField("Repeat password", text: $confirm).textFieldStyle(.roundedBorder)
            }
            if let error {
                Text(verbatim: error).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.secondary)
            }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isExport ? "Export" : "Import") { run() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(working || password.isEmpty || (isExport && password != confirm))
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 380)
    }

    private func run() {
        working = true
        error = nil
        Task {
            switch sheet {
            case .export:
                if let failure = await state.exportBackup(password: password) {
                    error = failure
                } else {
                    done(nil)
                    dismiss()
                }
            case let .importFile(url):
                switch await state.importBackup(password: password, url: url) {
                case let .success(summary):
                    var note = "\(state.text("Imported")): \(Format.number(summary.rows, locale: locale)) · \(state.text("Text segments")): \(Format.number(summary.texts, locale: locale))"
                    if summary.textsSkipped > 0 {
                        note += " · \(state.text("Text segments skipped")): \(Format.number(summary.textsSkipped, locale: locale))"
                    }
                    done(note)
                    dismiss()
                case let .failure(failure):
                    error = failure.message
                }
            }
            working = false
        }
    }
}
