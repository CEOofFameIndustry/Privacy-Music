import SwiftUI
import ImageIO
import PhotosUI

struct ProfilesView: View {
    @ObservedObject private var store = ProfileStore.shared
    @EnvironmentObject private var player: PlayerController
    @State private var naming = false
    @State private var editing: String?
    @State private var name = ""
    @State private var other: PhoneProfile?
    @State private var likes = true
    @State private var lists = true
    @State private var direction = 1
    @State private var done = false
    @State private var photo: PhotosPickerItem?
    @State private var revision = UUID()
    @State private var confirm = false

    private func avatarURL(_ id: String) -> URL {
        PhoneProfile.directory(for: id).appendingPathComponent("avatar.jpg")
    }

    private func avatar(_ id: String, size: CGFloat) -> some View {
        let url = avatarURL(id)
        return Circle().fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                if let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill").font(.system(size: size * 0.52)).foregroundStyle(.white)
                }
            }
            .clipShape(Circle()).id(revision).accessibilityHidden(true)
    }

    private var profileHeader: some View {
        let portrait = avatar(store.active, size: 108)
        return VStack(spacing: 12) {
            PhotosPicker(selection: $photo, matching: .images) {
                portrait
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill").padding(9).background(.regularMaterial, in: Circle())
                    }
            }.buttonStyle(.borderless).accessibilityLabel("Вибрати фото профілю")
            Button { editing = store.active; name = store.currentName; naming = true } label: {
                Label(store.currentName, systemImage: "pencil").font(.title2.bold()).multilineTextAlignment(.center)
            }.buttonStyle(.borderless)
            if FileManager.default.fileExists(atPath: avatarURL(store.active).path) {
                Button("Прибрати фото", role: .destructive) {
                    do { try FileManager.default.removeItem(at: avatarURL(store.active)); revision = UUID() }
                    catch { store.error = error.localizedDescription }
                }.buttonStyle(.borderless).font(.footnote)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: photo) {
            guard let photo else { return }
            let profile = store.active
            defer { if self.photo == photo { self.photo = nil } }
            do {
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 640]
                guard let bytes = try await photo.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let data = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.85)
                else { throw CocoaError(.fileReadCorruptFile) }
                guard !Task.isCancelled, profile == store.active else { return }
                try Storage.write(data, to: avatarURL(profile))
                revision = UUID()
            } catch { if !Task.isCancelled { store.error = error.localizedDescription } }
        }
    }

    var body: some View {
        Form {
            profileHeader.listRowBackground(Color.clear)
            Section {
                ForEach(store.profiles) { profile in
                    HStack {
                        Button { store.select(profile.id, player: player) } label: {
                            HStack {
                                avatar(profile.id, size: 40)
                                Text(profile.name).foregroundStyle(.primary)
                                Spacer()
                                if profile.id == store.active { Image(systemName: "checkmark") }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.borderless)
                        Button { editing = profile.id; name = profile.name; naming = true } label: {
                            Image(systemName: "pencil").frame(width: 44, height: 44)
                        }.buttonStyle(.borderless).accessibilityLabel(T("Перейменувати"))
                    }
                }
                Button { editing = nil; name = ""; naming = true } label: {
                    Label(T("Новий профіль"), systemImage: "person.badge.plus")
                }
            } footer: { Text(T("Файли й завантаження спільні. Історія окрема.")) }
            if store.profiles.count > 1 {
                Section {
                    Picker(T("Профілі"), selection: $other) {
                        Text(T("Вибрати")).tag(Optional<PhoneProfile>.none)
                        ForEach(store.profiles.filter { $0.id != store.active }) { profile in
                            Text(profile.name).tag(Optional(profile))
                        }
                    }
                    Toggle(T("Вподобані"), isOn: $likes)
                    Toggle(T("Плейлисти"), isOn: $lists)
                    if let other {
                        Picker(T("Синхронізація"), selection: $direction) {
                            Text(store.currentName + " → " + other.name).tag(0)
                            Text(T("В обидва боки")).tag(1)
                            Text(other.name + " → " + store.currentName).tag(2)
                        }
                        Button { confirm = true } label: {
                            Label(T("Синхронізувати зараз"), systemImage: "arrow.triangle.2.circlepath")
                        }.disabled(!likes && !lists)
                    }
                } header: {
                    Text("Обмін між профілями на цьому пристрої")
                } footer: {
                    Text("Лише вибрані пісні й плейлисти доповнять інший профіль. Видалення, фото й історія не переносяться.")
                }
            }
        }
        .onChange(of: store.active) { _, _ in other = nil; photo = nil; confirm = false }
        .confirmationDialog("Додати відсутні пісні?", isPresented: $confirm, titleVisibility: .visible) {
            if let other, other.id != store.active {
                Button(T("Синхронізувати зараз")) { exchange(other) }
            }
        } message: {
            if let other {
                Text(direction == 0 ? store.currentName + " → " + other.name :
                    direction == 2 ? other.name + " → " + store.currentName : store.currentName + " ↔ " + other.name)
            }
        }
        .phoneSurface()
        .navigationTitle(T("Профілі"))
        .alert("Нікнейм", isPresented: $naming) {
            TextField("Нікнейм", text: $name)
            Button(T("Зберегти")) { store.saveName(name, id: editing); other = nil }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(T("Скасувати"), role: .cancel) {}
        }
        .alert(T("Готово"), isPresented: $done) { Button(T("Закрити")) {} }
        .alert("Помилка профілю", isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })) {
            Button(T("Закрити")) {}
        } message: { Text(store.error ?? "") }
    }

    private func exchange(_ profile: PhoneProfile) {
        let peer = MusicLibrary(directory: PhoneProfile.directory(for: profile.id))
        guard !peer.statsUnavailable, !store.library.statsUnavailable else {
            store.error = T("Дані недоступні"); return
        }
        do {
            if direction != 2 { try ProfileStore.transfer(from: store.library, to: peer, likes: likes, lists: lists) }
            if direction != 0 { try ProfileStore.transfer(from: peer, to: store.library, likes: likes, lists: lists) }
            done = true
        } catch { store.error = error.localizedDescription }
    }
}
