import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: PlayerController
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @AppStorage(LiveActivity.enabledKey) private var liveActivity = true
    @AppStorage(LiveActivity.hideDetailsKey) private var hideDetails = false

    var body: some View {
        Form {
            Section(T("Мова інтерфейсу")) {
                Picker(T("Мова"), selection: $language) {
                    Text(T("Як у системі")).tag("system")
                    ForEach(I18n.languages) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }
            }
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
            Section(T("Резервні копії")) {
                NavigationLink {
                    BackupImportView()
                } label: {
                    Label(T("Відновити з файлу"), systemImage: "arrow.down.doc")
                }
            }
            Section(T("Приватність")) {
                Text(T("Застосунок нічого не надсилає: без аналітики, реклами й сервісів Google. Музика, медіатека й ключ залишаються на цьому пристрої."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section(T("Про застосунок")) {
                LabeledContent("Privacy Music", value: T("Версія {0}", appVersion))
            }
        }
        .navigationTitle(T("Налаштування"))
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
