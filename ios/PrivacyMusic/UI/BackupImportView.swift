import SwiftUI
import UniformTypeIdentifiers

/// Restores a .pmbackup made by the Android app. Decryption happens on the device only.
struct BackupImportView: View {
    @State private var picking = false
    @State private var fileName: String?
    @State private var fileData: Data?
    @State private var keyText = ""
    @State private var useSavedKey = KeyStore.load() != nil
    @State private var busy = false
    @State private var error: String?
    @State private var summary: RestoreSummary?

    private static let backupType = UTType(importedAs: "io.github.ceooffameindustry.privacymusic.backup", conformingTo: .data)

    var body: some View {
        Form {
            Section {
                Text(T("Виберіть файл .pmbackup, створений у Privacy Music на Android (Налаштування → Резервні копії), і введіть ключ відновлення. Розшифрування відбувається лише на цьому пристрої."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button { picking = true } label: {
                    LabeledContent(T("Файл резервної копії"), value: fileName ?? T("Вибрати файл"))
                }
                if KeyStore.load() != nil {
                    Toggle(T("Використати збережений ключ"), isOn: $useSavedKey)
                }
                if !useSavedKey {
                    TextField("XXXX-XXXX-XXXX-…", text: $keyText, axis: .vertical)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .accessibilityLabel(T("Ключ відновлення"))
                }
            } footer: {
                if !useSavedKey {
                    Text(T("Введіть ключ відновлення (52 символи, дефіси й пробіли можна не вводити). Поточні дані на пристрої буде замінено."))
                }
            }
            Section {
                Button {
                    restore()
                } label: {
                    HStack {
                        Text(T("Відновити"))
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(fileData == nil || (!useSavedKey && keyText.isEmpty) || busy)
            }
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            if let summary {
                resultSections(summary)
            }
        }
        .navigationTitle(T("Відновити з файлу"))
        .fileImporter(isPresented: $picking, allowedContentTypes: [Self.backupType, .data]) { result in
            switch result {
            case .success(let url): load(url)
            case .failure(let e): error = e.localizedDescription
            }
        }
        .onDisappear {
            // The phone's interface language is applied once the user has seen the result.
            if let lang = summary?.language { UserDefaults.standard.set(lang, forKey: I18n.defaultsKey) }
        }
    }

    @ViewBuilder
    private func resultSections(_ s: RestoreSummary) -> some View {
        Section(T("Відновлено")) {
            row(T("Пісні"), s.songs)
            row(T("Сподобалися"), s.liked)
            row(T("Плейлисти"), s.playlists)
            row(T("Збережені альбоми, плейлисти й виконавці"), s.saved)
            row(T("Історія прослуховування"), s.history)
            row(T("Статистика"), s.plays)
            row(T("Історія пошуку"), s.searches)
            row(T("Налаштування"), s.settings)
        }
        if !s.playlistNames.isEmpty {
            Section(T("Плейлисти")) {
                ForEach(Array(s.playlistNames.enumerated()), id: \.offset) { _, name in Text(name) }
            }
        }
        Section {
            Label {
                VStack(alignment: .leading, spacing: 6) {
                    Text(T("Аудіофайли в резервну копію не входять. Перенесіть їх окремо через застосунок «Файли» і додайте кнопкою «Додати музику» в медіатеці."))
                    if s.phoneFiles > 0 {
                        Text(T("Пісень із файлів телефона: {0}", s.phoneFiles)).foregroundStyle(.secondary)
                    }
                    Text(T("Пісні з YouTube Music з'являться, коли в застосунку буде каталог (наступні версії)."))
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "info.circle")
            }
            .font(.subheadline)
        }
    }

    private func row(_ title: String, _ count: Int) -> some View {
        LabeledContent(title, value: "\(count)")
    }

    private func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            fileData = try Data(contentsOf: url)
            fileName = url.lastPathComponent
            error = nil
            summary = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func restore() {
        guard let data = fileData else { return }
        let typed = keyText
        let saved = useSavedKey ? KeyStore.load() : nil
        busy = true
        error = nil
        summary = nil
        Task {
            let result: Result<RestoreSummary, Error> = await Task.detached(priority: .userInitiated) {
                Result<RestoreSummary, Error> {
                    let key = try saved ?? Backup.parseKey(typed)
                    return try BackupImport.run(file: data, key: key)
                }
            }.value
            busy = false
            switch result {
            case .success(let s):
                summary = s
                keyText = ""
                useSavedKey = KeyStore.load() != nil
            case .failure(let e):
                error = e.localizedDescription
            }
        }
    }
}
