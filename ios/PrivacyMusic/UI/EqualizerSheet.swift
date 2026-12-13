import SwiftUI

/// Equalizer: for all songs or just this song, built-in presets and presets of one's own, ten bands.
struct EqualizerSheet: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var eq = Equalizer.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var perSong = false
    @State private var naming = false
    @State private var name = ""

    private var songID: String? { player.current.map { $0.videoId ?? $0.id } }
    private var hasOverride: Bool { songID.flatMap { eq.state.songs[$0] } != nil }
    private var songMode: Bool { perSong && songID != nil }
    private var gains: [Float] {
        let selected = songMode ? (songID.flatMap { eq.state.songs[$0] } ?? eq.state.gains) : eq.state.gains
        guard selected.count == Equalizer.freqs.count, selected.allSatisfy(\.isFinite) else { return Equalizer.flat }
        return selected.map { min(12, max(-12, $0)) }
    }
    private var on: Bool { songMode ? hasOverride : eq.state.on }

    private func store(_ gains: [Float]) {
        if songMode, let id = songID {
            eq.setSong(id, gains)
        } else {
            eq.setGains(gains)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if UIDevice.current.userInterfaceIdiom == .phone {
                    phoneControls
                } else {
                    tabletControls
                }
            }
            .navigationTitle(T("Еквалайзер"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(T("Готово")) { dismiss() }
                }
            }
            .alert(T("Назва пресета"), isPresented: $naming) {
                TextField(T("Назва"), text: $name)
                Button(T("Скасувати"), role: .cancel) {}
                Button(T("Зберегти")) {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty { eq.savePreset(String(trimmed.prefix(30)), gains) }
                }
            }
            .onAppear { perSong = hasOverride }
        }
    }

    private var phoneControls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 12) {
                    if textSize.isAccessibilitySize {
                        scopePicker.pickerStyle(.menu)
                    } else {
                        scopePicker.pickerStyle(.segmented)
                    }
                    if songMode, let id = songID {
                        if let track = player.current {
                            Text(track.displayTitle).font(.headline)
                        }
                        Toggle(T("Для цієї пісні"), isOn: Binding(get: { hasOverride }, set: { enabled in
                            if enabled { eq.setSong(id, gains) } else { eq.clearSong(id) }
                        }))
                        status(hasOverride ? T("Ця пісня звучить зі своїм налаштуванням.") : T("Ця пісня використовує загальні налаштування."),
                               icon: hasOverride ? "music.note" : "globe")
                    } else {
                        globalToggle
                        if hasOverride {
                            status(T("Для поточної пісні діє окреме налаштування."), icon: "music.note")
                        }
                    }
                }
                .equalizerCard()

                VStack(alignment: .leading, spacing: 10) {
                    heading(T("Пресети"))
                    presets(minimumHeight: 44)
                }

                VStack(alignment: .leading, spacing: 14) {
                    heading(T("Смуги еквалайзера"))
                    ForEach(Equalizer.freqs.indices, id: \.self) { index in
                        VStack(spacing: 0) {
                            HStack {
                                frequency(index)
                                Spacer()
                                gainValue(index)
                            }
                            .accessibilityHidden(true)
                            bandSlider(index)
                                .frame(minHeight: 44)
                        }
                    }
                    Text(T("дБ на смугу, від −12 до +12."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .equalizerCard()

                VStack(alignment: .leading, spacing: 4) {
                    actions
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var tabletControls: some View {
        Form {
            Section {
                scopePicker.pickerStyle(.segmented)
                if songMode {
                    Text(on ? T("Ця пісня звучить зі своїм налаштуванням.") : T("Змініть будь-яку смугу — і ця пісня завжди звучатиме саме так."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    globalToggle
                }
            }
            Section(T("Пресети")) {
                presets(minimumHeight: nil)
            }
            Section {
                ForEach(Equalizer.freqs.indices, id: \.self) { index in
                    HStack {
                        frequency(index).frame(width: 34, alignment: .leading).accessibilityHidden(true)
                        bandSlider(index)
                        gainValue(index).frame(width: 30, alignment: .trailing).accessibilityHidden(true)
                    }
                }
            } footer: {
                Text(T("дБ на смугу, від −12 до +12."))
            }
            Section { actions }
        }
    }

    private var scopePicker: some View {
        Picker(T("Еквалайзер"), selection: $perSong) {
            Text(T("Для всіх пісень")).tag(false)
            Text(T("Для цієї пісні")).tag(true)
        }
        .accessibilityLabel(T("Еквалайзер"))
        .disabled(songID == nil)
    }

    private var globalToggle: some View {
        Toggle(T("Еквалайзер"), isOn: Binding(get: { eq.state.on }, set: { eq.setOn($0) }))
    }

    @ViewBuilder private var actions: some View {
        Button(T("Зберегти як пресет")) { name = ""; naming = true }
            .disabled(!gains.contains { abs($0) > 0.05 })
        if songMode && on, let id = songID {
            Button(T("Прибрати налаштування цієї пісні")) { eq.clearSong(id) }
        } else {
            Button(T("Скинути")) { store(Equalizer.flat) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }

    private func status(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.footnote).foregroundStyle(.secondary)
    }

    private func presets(minimumHeight: CGFloat?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: minimumHeight == nil ? 8 : 14) {
                ForEach(Equalizer.presets.indices, id: \.self) { index in
                    let preset = Equalizer.presets[index]
                    chip(T(preset.0), selected: on && gains == preset.1, minimumHeight: minimumHeight) {
                        store(preset.1)
                    }
                }
                ForEach(eq.state.presets, id: \.self) { preset in
                    chip(preset.name, selected: on && gains == preset.gains, minimumHeight: minimumHeight) {
                        store(preset.gains)
                    }
                    .contextMenu {
                        Button(T("Видалити пресет"), role: .destructive) { eq.deletePreset(preset.name) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func chip(_ title: String, selected: Bool, minimumHeight: CGFloat?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 7)
                .frame(minHeight: minimumHeight)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func frequency(_ index: Int) -> some View {
        let hz = Int(Equalizer.freqs[index])
        return Text(hz >= 1000 ? "\(hz / 1000)k" : "\(hz)")
            .font(.caption.monospacedDigit())
    }

    private func gainValue(_ index: Int) -> some View {
        Text(String(format: "%+.0f", gains[index]))
            .font(.caption.monospacedDigit())
            .foregroundStyle(abs(gains[index]) > 0.05 ? Color.accentColor : Color.secondary)
    }

    private func bandSlider(_ index: Int) -> some View {
        Slider(value: Binding(get: { Double(gains[index]) }, set: { value in
            var adjusted = gains
            adjusted[index] = Float(value.rounded())
            store(adjusted)
        }), in: -12...12, step: 1)
        .accessibilityLabel(T("Частота {0} Гц", Int(Equalizer.freqs[index])))
        .accessibilityValue(T("{0} децибелів", Int(gains[index].rounded())))
    }
}

private extension View {
    func equalizerCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
