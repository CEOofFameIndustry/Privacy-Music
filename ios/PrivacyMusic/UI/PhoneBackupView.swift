import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PhoneBackupView: View {
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        Form {
            Section {
                LabeledContent(T("Вподобані"), value: "\(music.liked.count)")
                LabeledContent(T("Плейлисти"), value: "\(music.playlists.count)")
            } footer: {
                Text(phoneText("У копію входять лише вподобані пісні та плейлисти YouTube Music. Аудіофайли, власні обкладинки, історія й статистика залишаються на пристрої.", "Only liked songs and YouTube Music playlists are backed up. Audio files, custom artwork, history and statistics stay on your device."))
            }
            Section(T("Створити копію")) {
                NavigationLink {
                    BackupExportView(encrypted: true).phoneBack()
                } label: {
                    Label(phoneText("Експорт із ключем (.pmbackup)", "Export with key (.pmbackup)"), systemImage: "lock.doc")
                }
                NavigationLink {
                    BackupExportView(encrypted: false).phoneBack()
                } label: {
                    Label(phoneText("Експорт без шифрування (.json)", "Export unencrypted (.json)"), systemImage: "lock.open")
                }
            }
            .disabled(music.liked.isEmpty && music.playlists.isEmpty)
            Section(phoneText("Імпорт медіатеки", "Import library")) {
                NavigationLink {
                    BackupImportView().phoneBack()
                } label: {
                    Label(T("Відновити з файлу"), systemImage: "arrow.down.doc")
                }
            }
        }
        .phoneSurface()
        .navigationTitle(T("Резервні копії"))
    }
}

struct BackupDocument: FileDocument {
    static let encryptedType = UTType(importedAs: "io.github.ceooffameindustry.privacymusic.backup", conformingTo: .data)
    static var readableContentTypes: [UTType] { [encryptedType, .json] }
    let data: Data

    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw BackupError.badPayload }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct BackupExportView: View {
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let encrypted: Bool
    @State private var key = Backup.recoveryKey()
    @State private var confirmed = false
    @State private var copied = false
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var busy = false
    @State private var failed = false
    @State private var done = false

    var body: some View {
        Form {
            if encrypted {
                Section {
                    Text(Backup.formatKey(key))
                        .font(.body.monospaced()).privacySensitive()
                        .redacted(reason: phase == .active ? [] : .placeholder)
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: Backup.formatKey(key)]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                        copied = true
                    } label: {
                        Label(copied ? T("Ключ скопійовано") : T("Копіювати"), systemImage: "doc.on.doc")
                    }
                    Toggle(phoneText("Ключ збережено в надійному місці", "I saved my key in a safe place"), isOn: $confirmed)
                } header: {
                    Text(T("Ключ відновлення"))
                } footer: {
                    Text(T("Без цього ключа копію не відкрити. Він показується лише зараз: збережіть його в менеджері паролів або запишіть."))
                }
            } else {
                Section {
                    Label(T("Кожен, хто має доступ до файлу, може прочитати його вміст."), systemImage: "exclamationmark.triangle")
                }
            }
            Section {
                Button { export() } label: {
                    HStack {
                        Label(T("Зберегти резервну копію"), systemImage: "square.and.arrow.up")
                        Spacer()
                        if busy { ProgressView() } else { Text(encrypted ? ".pmbackup" : ".json").foregroundStyle(.secondary) }
                    }
                }
                .disabled(busy || exporting || done || (encrypted && !confirmed))
                if failed {
                    Label(T("Не вдалося створити копію"), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
        }
        .phoneSurface()
        .navigationTitle(encrypted ? T("Зашифрована резервна копія") : T("Без шифрування"))
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exporting, document: document,
                      contentType: encrypted ? BackupDocument.encryptedType : .json,
                      defaultFilename: "PrivacyMusic-\(Date.now.ISO8601Format().prefix(10))") { result in
            document = nil
            switch result {
            case .success: done = true
            case .failure: failed = true
            }
        }
        .alert(T("Готово"), isPresented: $done) {
            Button(T("Закрити")) { dismiss() }
        }
    }

    private func export() {
        let snapshot = BackupLibrary(music)
        let protection: Backup.Protection = encrypted ? .encrypted(key) : .plain
        busy = true
        failed = false
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Backup.export(snapshot, protection: protection)
                }.value
                document = BackupDocument(data)
                exporting = true
            } catch { failed = true }
        }
    }
}
