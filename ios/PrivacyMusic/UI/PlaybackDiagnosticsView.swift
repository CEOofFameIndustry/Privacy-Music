import SwiftUI

struct PlaybackDiagnosticsView: View {
    @ObservedObject private var metrics = PlaybackDiagnostics.shared
    @AppStorage("phone.offline") private var offline = false

    private func milliseconds(_ value: Double) -> String {
        String(format: "%.0f мс", max(0, value) * 1000)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Вимірювати час запуску", isOn: $metrics.enabled).disabled(offline)
            } footer: {
                Text("Увімкніть і запустіть кілька пісень. Останні 64 успішні старти зберігаються лише в пам’яті, без назв і посилань. Вимкнення стирає виміри.")
            }
            if let sample = metrics.samples.last {
                Section("Останній запуск · " + sample.source.rawValue) {
                    if let stages = sample.stages {
                        LabeledContent("Ініціалізація та мережа", value: milliseconds(stages.setup))
                        LabeledContent("Запит до каталогу", value: milliseconds(stages.catalog))
                        LabeledContent("Обробка адреси", value: milliseconds(stages.processing))
                        LabeledContent("Очікування доступу", value: milliseconds(stages.wait))
                    }
                    LabeledContent("Підготовка AVPlayer", value: milliseconds(sample.ready - sample.attach))
                }
                Section {
                    LabeledContent("Готовність", value: milliseconds(sample.ready))
                    LabeledContent("Стан відтворення", value: milliseconds(sample.playing))
                    LabeledContent("Рух таймера", value: milliseconds(sample.progress))
                } header: { Text("Від початку запиту") } footer: { Text("Таймер оновлюється періодично. Момент появи звуку в динаміку не вимірюється.") }
                ForEach(StartupSample.Source.allCases, id: \.self) { source in
                    let values = metrics.samples.filter { $0.source == source }.map(\.progress)
                    if let median = StartupSample.percentile(values, 0.5),
                       let high = StartupSample.percentile(values, 0.95) {
                        Section(source.rawValue + " · " + String(values.count)) {
                            LabeledContent("Медіана до руху таймера", value: milliseconds(median))
                            LabeledContent("P95", value: milliseconds(high))
                        }
                    }
                }
                Button("Очистити виміри", role: .destructive) { metrics.reset() }
            }
        }
        .phoneSurface().navigationTitle("Діагностика").navigationBarTitleDisplayMode(.inline)
    }
}
