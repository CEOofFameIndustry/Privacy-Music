import SwiftUI

struct SettingsView: View {
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage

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
