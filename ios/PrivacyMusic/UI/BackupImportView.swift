import SwiftUI
import UniformTypeIdentifiers

/// Read in memory, show the transferable subset, and merge only after explicit confirmation.
struct BackupImportView: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var picking = false
    @State private var fileName: String?
    @State private var fileData: Data?
    @State private var keyText = ""
    @State private var savedKey = KeyStore.load()
    @State private var useSavedKey = true
    @State private var busy = false
    @State private var error: String?
    @State private var preview: BackupLibrary?
    @State private var restored = false

    private var encrypted: Bool { fileData?.starts(with: Backup.magic) == true }
    private var usingSaved: Bool { savedKey != nil && useSavedKey }

    var body: some View {
        Form {
            Section {
                Button { picking = true } label: {
                    LabeledContent(T("Файл резервної копії"), value: fileName ?? T("Вибрати файл"))
                }
                if encrypted && preview == nil {
                    if savedKey != nil { Toggle(T("Використати збережений ключ"), isOn: $useSavedKey) }
                    if !usingSaved {
                        SecureField(T("Ключ відновлення"), text: $keyText)
                            .font(.body.monospaced()).textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                }
                if fileData != nil && preview == nil {
                    Button(T("Переглянути копію")) { inspect() }
                        .disabled(encrypted && !usingSaved && keyText.isEmpty)
                }
                if busy { ProgressView() }
            } footer: {
                Text(phoneText("Виберіть .pmbackup або .json. Спочатку ви побачите вміст копії. Дані профілю зміняться лише після підтвердження.", "Choose a .pmbackup or .json file. Review the contents before confirming changes to this profile."))
            }
            .disabled(busy)
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            if let preview {
                Section {
                    LabeledContent(T("Вподобані"), value: "\(preview.liked.count)")
                    LabeledContent(T("Плейлисти"), value: "\(preview.playlists.count)")
                    if restored {
                        Label(T("Відновлено"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if preview.liked.isEmpty && preview.playlists.isEmpty {
                        Text(T("У файлі не знайдено пісень"))
                    } else {
                        Button(T("Додати в медіатеку")) { restore(preview) }
                    }
                } footer: {
                    Text(phoneText("Додаються лише відсутні пісні та плейлисти. Ваші назви й порядок пісень збережуться. Історія й статистика не імпортуються.", "Only missing songs and playlists are added. Names and track order are preserved. History and statistics stay on this device."))
                }
                if !preview.playlists.isEmpty {
                    Section(T("Плейлисти")) {
                        ForEach(preview.playlists) { list in
                            LabeledContent(list.name, value: "\(list.songs.count)")
                        }
                    }
                }
                if !preview.liked.isEmpty {
                    Section(T("Вподобані")) {
                        ForEach(preview.liked) { song in
                            VStack(alignment: .leading) {
                                Text(song.title)
                                Text(song.artistText).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .phoneSurface()
        .navigationTitle(T("Відновити з файлу"))
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): load(url)
            case .failure(let e): error = e.localizedDescription
            }
        }
    }

    private func load(_ url: URL) {
        preview = nil
        fileData = nil
        fileName = nil
        restored = false
        keyText = ""
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }.value
                if url.lastPathComponent.lowercased().hasSuffix(".pmplaylist.json") && !data.starts(with: Backup.magic) {
                    error = phoneText("Це окремий плейлист. Відкрийте «Плейлисти» → «Імпортувати плейлист».", "This is a single playlist. Open Playlists → Import playlist.")
                    return
                }
                fileData = data
                fileName = url.lastPathComponent
            } catch { self.error = error.localizedDescription }
        }
    }

    private func inspect() {
        guard let data = fileData else { return }
        let typed = keyText
        let saved = usingSaved ? savedKey : nil
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                preview = try await Task.detached(priority: .userInitiated) {
                    var key: Data?
                    if data.starts(with: Backup.magic) { key = try saved ?? Backup.parseKey(typed) }
                    return try BackupImport.preview(file: data, key: key)
                }.value
                fileData = nil
                keyText = ""
            } catch { self.error = error.localizedDescription }
        }
    }

    private func restore(_ library: BackupLibrary) {
        do {
            try music.restore(library)
            restored = true
            error = nil
        } catch { self.error = T("Не вдалося зберегти медіатеку: {0}", error.localizedDescription) }
    }
}
