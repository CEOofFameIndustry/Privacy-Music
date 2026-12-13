import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var showEq = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @AppStorage(LiveActivity.enabledKey) private var liveActivity = true
    @AppStorage(LiveActivity.hideDetailsKey) private var hideDetails = false

    @State private var taste = false
    @AppStorage("phone.offline") private var offline = false
    var palette = PhonePalette()

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone { phoneSettings }
        else { tabletSettings }
    }

    private var phoneSettings: some View {
        Form {
            Section {
                NavigationLink { ProfilesView().phoneBack() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 40)).foregroundStyle(palette.tint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ProfileStore.shared.currentName).font(.headline)
                            Text(T("Профілі")).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 6)
                }
                Button { taste = true } label: { Label(T("Ваші виконавці"), systemImage: "person.2.fill") }
                    .foregroundStyle(.primary)
            }
            Section(T("Оформлення")) {
                NavigationLink { PhoneSettings().phoneBack() } label: {
                    Label(T("Кольори, фон і обкладинки"), systemImage: "paintpalette.fill")
                }
                Picker(selection: $language) {
                    Text(T("Як у системі")).tag("system")
                    ForEach(I18n.languages) { Text($0.name).tag($0.code) }
                } label: { Label(T("Мова"), systemImage: "globe") }
            }
            Section("Музика") {
                NavigationLink { PlaybackOptions().phoneBack() } label: {
                    Label("Звук і переходи", systemImage: "waveform")
                }
                NavigationLink { CacheOptions().phoneBack() } label: {
                    Label("У дорогу й кеш", systemImage: "externaldrive.fill")
                }
                NavigationLink { DevicesView().phoneSurface().phoneBack() } label: {
                    Label(T("Пристрої поруч"), systemImage: "laptopcomputer.and.iphone")
                }.disabled(offline)
                Button { showEq = true } label: { Label(T("Еквалайзер"), systemImage: "slider.vertical.3") }
            }
            Section("Дані й доступ") {
                NavigationLink { PrivacyOptions().phoneBack() } label: {
                    Label(offline ? "Приватний режим увімкнено" : "Приватність і регіон", systemImage: "hand.raised.fill")
                }
                NavigationLink { StatsView().phoneBack() } label: {
                    Label(T("Статистика"), systemImage: "chart.bar.fill")
                }
                NavigationLink { PhoneBackupView().phoneBack() } label: {
                    Label(T("Резервні копії"), systemImage: "lock.doc.fill")
                }
            }
            Section {
                LabeledContent("Privacy Music", value: appVersion)
            }
        }
        .phoneSurface()
        .navigationTitle(T("Налаштування"))
        .sheet(isPresented: $showEq) { EqualizerSheet() }
        .fullScreenCover(isPresented: $taste) { PhoneTastePicker() }
    }

    private var tabletSettings: some View {
        Form {
            Section(T("Мова інтерфейсу")) {
                Picker(T("Мова"), selection: $language) {
                    Text(T("Як у системі")).tag("system")
                    ForEach(I18n.languages) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }
            }
            if UIDevice.current.userInterfaceIdiom != .phone {
                Section {
                    Toggle(T("Показувати під час відтворення"), isOn: $liveActivity)
                    Toggle(T("Приховувати назву й обкладинку"), isOn: $hideDetails)
                        .disabled(!liveActivity)
                } header: {
                    Text(T("Dynamic Island і банер на екрані блокування"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(T("Коли приховано, банер показує лише «Privacy Music» без обкладинки. Звичайні кнопки керування на екрані блокування й у Пункті керування все одно показують пісню."))
                        if !LiveActivity.systemAllows {
                            Text(T("iOS зараз забороняє такі банери для цього застосунку. Увімкніть їх у Параметри → Privacy Music."))
                        }
                    }
                }
                .onChange(of: liveActivity) { _, _ in player.publishState() }
                .onChange(of: hideDetails) { _, _ in player.publishState() }
            } else {
                Section(T("Dynamic Island і банер на екрані блокування")) {
                    Toggle(T("Приховувати назву й обкладинку"), isOn: $hideDetails)
                }
                .onChange(of: hideDetails) { _, _ in player.publishState() }
            }
            Section(T("Відтворення")) {
                NavigationLink { DevicesView() } label: { Label(T("Пристрої поруч"), systemImage: "laptopcomputer.and.iphone") }
                Button { showEq = true } label: { Label(T("Еквалайзер"), systemImage: "slider.vertical.3") }
                Toggle(isOn: $music.statsOn) { Label(T("Збирати статистику"), systemImage: "chart.bar") }
            }
            Section(T("Резервні копії")) {
                NavigationLink {
                    BackupImportView()
                } label: {
                    Label(T("Відновити з файлу"), systemImage: "arrow.down.doc")
                }
            }
            Section(T("Приватність")) {
                Text(T("Без аналітики, реклами й сервісів Google. Запити йдуть лише до YouTube як гість, без акаунта й cookies. Медіатека, лайки й статистика залишаються на цьому пристрої (або на вашому комп'ютері, якщо ввімкнено «Пристрої поруч»)."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section(T("Про застосунок")) {
                LabeledContent("Privacy Music", value: T("Версія {0}", appVersion))
            }
        }
        .navigationTitle(T("Налаштування"))
        .sheet(isPresented: $showEq) { EqualizerSheet() }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

struct PlaybackOptions: View {
    @EnvironmentObject private var player: PlayerController
    @AppStorage("phone.preheat") private var preheat = true
    @AppStorage("phone.quality") private var quality = "auto"
    @AppStorage("phone.trimTail") private var trimTail = true
    @AppStorage("phone.transition") private var duration = 0.0
    @AppStorage("phone.eco") private var eco = false
    @AppStorage("phone.official") private var official = false
    @AppStorage("phone.lyrics.estimate") private var estimated = false
    @AppStorage("phone.lyrics.progressive") private var progressive = false

    var body: some View {
        Form {
            Section {
                Toggle("Плеєр YouTube для онлайн-пісень", isOn: $official)
                    .onChange(of: official) { _, _ in player.clearPreloading() }
            } footer: {
                Text("Відкриває відео через YouTube IFrame API. Відео працює у відкритому вікні. YouTube отримує дані запиту й може попросити ввійти.")
            }
            Section(T("Відтворення")) {
                Picker(T("Якість звуку"), selection: $quality) {
                    Text(T("Авто")).tag("auto")
                    Text(T("Висока")).tag("high")
                    Text(T("Економна")).tag("low")
                }.disabled(official)
                Toggle(T("Швидкий старт"), isOn: $preheat)
                    .onChange(of: preheat) { _, enabled in if !enabled { player.clearPreloading() } }
                    .disabled(official || eco)
                Toggle("Енергозбереження", isOn: $eco)
                Text("Коли iPhone починає нагріватися або економить заряд, застосунок автоматично вимикає підготовку пісень і спрощує ефекти.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Toggle(T("Скорочувати тишу в кінці файлів"), isOn: $trimTail)
                LabeledContent("Перехід до", value: duration == 0 ? "Вимкнено" : String(format: "%.1f с", duration))
                Slider(value: $duration, in: 0...5, step: 0.5).accessibilityLabel("Тривалість переходу")
            } header: { Text("Розумні переходи") } footer: {
                Text("Для файлів на iPhone. Поєднуємо лише тихе закінчення зі схожим ритмом. В одному альбомі зберігаємо оригінальні переходи.")
            }
            Section("Тексти пісень") {
                Toggle("Поступове підсвічування", isOn: $progressive)
                Toggle("Оцінювати час без міток", isOn: $estimated)
            }
        }.phoneSurface().navigationTitle("Звук і переходи").navigationBarTitleDisplayMode(.inline)
    }
}

struct PrivacyOptions: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.noSearch") private var noSearch = false
    @AppStorage("phone.region") private var region = "global"
    @AppStorage(LiveActivity.hideDetailsKey) private var hidden = false
    @State private var clear = false
    private let regions = ["UA","PL","GB","US","DE","FR","IT","ES","BR","JP","KR","CA","AU","IN","MX","NL","SE","TR","CZ","RO","AT"]

    var body: some View {
        Form {
            Section {
                Toggle("Повна приватність", isOn: $offline)
                    .onChange(of: offline) { _, value in player.changePrivacy(value) }
            } footer: {
                Text("Лише файли й кеш на iPhone. Без запитів до YouTube, нових записів історії та збереження черги. Дані треку приховані на екрані блокування. Зв’язок із комп’ютером вимкнеться.")
            }
            Section {
                Toggle(T("Приховувати назву й обкладинку"), isOn: $hidden)
                    .onChange(of: hidden) { _, _ in player.publishState() }
                Toggle("Не зберігати пошук", isOn: $noSearch)
                Toggle(T("Збирати статистику"), isOn: $music.statsOn)
                Picker("Регіон каталогу", selection: $region) {
                    Text("Стандартний (США)").tag("global")
                    Text("З iPhone").tag("device")
                    ForEach(regions, id: \.self) { code in
                        Text(Locale.current.localizedString(forRegionCode: code) ?? code).tag(code)
                    }
                }.onChange(of: region) { _, _ in
                    player.clearPreloading()
                    Task { await YTMusic.shared.resetVisitor() }
                }
            } footer: { Text("Стандартний регіон не використовує регіон iPhone. У мережі YouTube бачить IP-адресу.") }
            .disabled(offline)
            Section {
                Button("Очистити історію пошуку", role: .destructive) { music.clearSearches() }
                Button(T("Очистити історію прослуховування"), role: .destructive) { clear = true }
            }
        }.phoneSurface().navigationTitle(T("Приватність"))
        .confirmationDialog(T("Очистити історію прослуховування?"), isPresented: $clear, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { music.clearHistory() }
        }
    }
}

struct CacheOptions: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var cache = TripCache.shared
    @State private var count = 5
    @State private var bytes = 0
    @State private var clearing = false
    @State private var done = false
    @State private var confirm = false
    @State private var error: String?
    private static let directories = [Storage.imageCache, Storage.playerJSCache, TripCache.directory]

    var body: some View {
        Form {
            Section {
                Stepper("Пісень із черги · \(count)", value: $count, in: 1...20)
                if cache.busy {
                    Button("Зупинити", role: .cancel) { cache.cancel() }
                } else {
                    Button {
                        cache.prepare(Array(player.queue.dropFirst(player.index)), count: count)
                        done = false
                    } label: { Label("Підготувати в дорогу", systemImage: "suitcase.fill") }
                        .disabled(PhonePolicy.offline || clearing || player.queue.isEmpty)
                }
                if !cache.message.isEmpty && !done { Text(cache.message).font(.footnote) }
            } footer: { Text("Від поточної пісні, до 200 МБ. Використовує інтернет. iOS може звільнити цей кеш. Для тривалого зберігання виберіть «Завантажити».") }
            Section {
                LabeledContent("Обкладинки й тимчасові файли", value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                Button(role: .destructive) { confirm = true } label: {
                    HStack {
                        Label(done ? "Кеш очищено" : "Очистити кеш", systemImage: done ? "checkmark.circle.fill" : "trash")
                            .contentTransition(.symbolEffect(.replace))
                        if clearing { ProgressView() }
                    }
                }.disabled(cache.busy || clearing)
                if let error { Text(error).font(.footnote) }
            } footer: { Text("Завантаження, власні обкладинки, плейлисти й історія залишаться.") }
        }
        .phoneSurface().navigationTitle("У дорогу й кеш").navigationBarTitleDisplayMode(.inline)
        .task(id: cache.busy) { await refresh() }
        .confirmationDialog("Очистити кеш?", isPresented: $confirm) {
            Button(T("Очистити"), role: .destructive) { Task { await purge() } }
        }
    }

    private func refresh() async {
        let folders = Self.directories
        bytes = await Task.detached(priority: .utility) { folders.reduce(0) { $0 + TripCache.bytes($1) } }.value
    }

    private func purge() async {
        clearing = true
        error = nil
        done = false
        player.clearPreloading()
        await ImageCache.shared.clear()
        await StreamResolver.shared.clear()
        let folders = Self.directories
        do {
            try await Task.detached(priority: .utility) {
                let fm = FileManager.default
                for folder in folders where fm.fileExists(atPath: folder.path) {
                    for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                        try fm.removeItem(at: file)
                    }
                }
            }.value
            withAnimation(.easeOut(duration: 0.2)) { done = true }
        } catch { self.error = error.localizedDescription }
        await refresh()
        clearing = false
    }
}
