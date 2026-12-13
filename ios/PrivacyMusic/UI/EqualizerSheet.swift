import SwiftUI

/// Equalizer: for all songs or just this song, built-in presets and presets of one's own, ten bands.
struct EqualizerSheet: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var eq = Equalizer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var perSong = false
    @State private var naming = false
    @State private var name = ""

    private var songID: String? { player.current.map { $0.videoId ?? $0.id } }
    private var songMode: Bool { perSong && songID != nil }
    private var gains: [Float] {
        let values = songMode ? (eq.state.songs[songID!] ?? eq.state.gains) : eq.state.gains
        return values.count == Equalizer.freqs.count ? values : Equalizer.flat
    }
    private var on: Bool { songMode ? eq.state.songs[songID!] != nil : eq.state.on }

    private func store(_ g: [Float]) { if songMode, let id = songID { eq.setSong(id, g) } else { eq.setGains(g) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $perSong) {
                        Text(T("Для всіх пісень")).tag(false)
                        Text(T("Для цієї пісні")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(songID == nil)
                    if songMode {
                        Text(on ? T("Ця пісня звучить зі своїм налаштуванням.") : T("Змініть будь-яку смугу — і ця пісня завжди звучатиме саме так."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Toggle(T("Еквалайзер"), isOn: Binding(get: { eq.state.on }, set: { eq.setOn($0) }))
                    }
                }
                Section(T("Пресети")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Equalizer.presets.indices, id: \.self) { i in
                                let p = Equalizer.presets[i]
                                chip(T(p.0), selected: on && gains == p.1) { store(p.1) }
                            }
                            ForEach(eq.state.presets, id: \.self) { p in
                                chip(p.name, selected: on && gains == p.gains) { store(p.gains) }
                                    .contextMenu { Button(T("Видалити пресет"), role: .destructive) { eq.deletePreset(p.name) } }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    ForEach(0..<10, id: \.self) { i in
                        let f = Equalizer.freqs[i]
                        HStack {
                            Text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))").font(.caption.monospacedDigit()).frame(width: 34, alignment: .leading)
                            Slider(value: Binding(get: { Double(gains[i]) }, set: { v in var g = gains; g[i] = Float(v.rounded()); store(g) }), in: -12...12, step: 1)
                            Text(String(format: "%+.0f", gains[i])).font(.caption.monospacedDigit()).frame(width: 30, alignment: .trailing)
                                .foregroundStyle(abs(gains[i]) > 0.05 ? Color.accentColor : Color.secondary)
                        }
                    }
                } footer: { Text(T("дБ на смугу, від −12 до +12.")) }
                Section {
                    Button(T("Зберегти як пресет")) { name = ""; naming = true }
                        .disabled(!gains.contains { abs($0) > 0.05 })
                    if songMode && on, let id = songID {
                        Button(T("Прибрати налаштування цієї пісні")) { eq.clearSong(id) }
                    } else {
                        Button(T("Скинути")) { store(Equalizer.flat) }
                    }
                }
            }
            .navigationTitle(T("Еквалайзер"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(T("Готово")) { dismiss() } } }
            .alert(T("Назва пресета"), isPresented: $naming) {
                TextField(T("Назва"), text: $name)
                Button(T("Скасувати"), role: .cancel) {}
                Button(T("Зберегти")) { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { eq.savePreset(String(n.prefix(30)), gains) } }
            }
            .onAppear { perSong = songID.map { eq.state.songs[$0] != nil } ?? false }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 7)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}
