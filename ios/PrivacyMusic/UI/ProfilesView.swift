import SwiftUI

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

    var body: some View {
        Form {
            Section {
                ForEach(store.profiles) { profile in
                    HStack {
                        Button { store.select(profile.id, player: player) } label: {
                            HStack {
                                Image(systemName: "person.crop.circle.fill").font(.title)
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
                Section(T("Синхронізація")) {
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
                        Button { exchange(other) } label: {
                            Label(T("Синхронізувати зараз"), systemImage: "arrow.triangle.2.circlepath")
                        }.disabled(!likes && !lists)
                    }
                }
            }
        }
        .phoneSurface()
        .navigationTitle(T("Профілі"))
        .alert(T("Назва"), isPresented: $naming) {
            TextField(T("Назва"), text: $name)
            Button(T("Зберегти")) { store.saveName(name, id: editing); other = nil }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(T("Скасувати"), role: .cancel) {}
        }
        .alert(T("Готово"), isPresented: $done) { Button(T("Закрити")) {} }
        .alert(T("Синхронізація"), isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })) {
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
