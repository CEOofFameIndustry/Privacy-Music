import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var showEq = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @AppStorage(LiveActivity.enabledKey) private var liveActivity = true
    @AppStorage(LiveActivity.hideDetailsKey) private var hideDetails = false

    @State private var taste = false
    @State private var clear = false
    @AppStorage("phone.trimTail") private var trimTail = true
    @AppStorage("phone.preheat") private var preheat = true
    @AppStorage("phone.quality") private var quality = "auto"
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
            Section(T("Відтворення")) {
                Picker(selection: $quality) {
                    Text(T("Авто")).tag("auto")
                    Text(T("Висока")).tag("high")
                    Text(T("Економна")).tag("low")
                } label: { Label(T("Якість звуку"), systemImage: "waveform") }
                Toggle(T("Швидкий старт"), isOn: $preheat)
                    .onChange(of: preheat) { _, enabled in if !enabled { player.clearPreloading() } }
                Toggle(T("Скорочувати тишу в кінці файлів"), isOn: $trimTail)
                NavigationLink { DevicesView().phoneSurface().phoneBack() } label: {
                    Label(T("Пристрої поруч"), systemImage: "laptopcomputer.and.iphone")
                }
                Button { showEq = true } label: { Label(T("Еквалайзер"), systemImage: "slider.vertical.3") }
            }
            Section(T("Приватність")) {
                Toggle(T("Приховувати назву й обкладинку"), isOn: $hideDetails)
                    .onChange(of: hideDetails) { _, _ in player.publishState() }
                Toggle(T("Збирати статистику"), isOn: $music.statsOn)
                NavigationLink { StatsView().phoneBack() } label: {
                    Label(T("Статистика"), systemImage: "chart.bar.fill")
                }
                NavigationLink { PhoneBackupView().phoneBack() } label: {
                    Label(T("Резервні копії"), systemImage: "externaldrive.fill")
                }
                Button(T("Очистити історію прослуховування"), role: .destructive) { clear = true }
            }
            Section {
                LabeledContent("Privacy Music", value: appVersion)
            }
        }
        .phoneSurface()
        .navigationTitle(T("Налаштування"))
        .sheet(isPresented: $showEq) { EqualizerSheet() }
        .fullScreenCover(isPresented: $taste) { PhoneTastePicker() }
        .confirmationDialog(T("Очистити історію прослуховування?"), isPresented: $clear, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { music.clearHistory() }
        }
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
