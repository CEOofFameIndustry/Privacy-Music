import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var showEq = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @AppStorage(LiveActivity.enabledKey) private var liveActivity = true
    @AppStorage(LiveActivity.hideDetailsKey) private var hideDetails = false

    var body: some View {
        Form {
            if UIDevice.current.userInterfaceIdiom == .phone { PhoneSettings() }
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
