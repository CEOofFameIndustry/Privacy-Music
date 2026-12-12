import SwiftUI

/// The hue stays local. Contrast and brightness adapt to the surface behind each control.
struct PhonePalette: DynamicProperty {
    @AppStorage("phone.theme") var theme = 0
    @AppStorage("phone.hue") var hue = 0.976
    @AppStorage("phone.ambient") var ambient = true
    @AppStorage("phone.compact") var compact = false
    @Environment(\.colorScheme) private var scheme

    var mode: ColorScheme? { theme == 1 ? .light : theme == 2 ? .dark : nil }
    var ink: Color { Color(red: 0.073, green: 0.063, blue: 0.106) }
    var bright: Color { Color(hue: hue, saturation: 0.71, brightness: 1) }
    var glow: Color { Color(hue: (hue + 0.88).truncatingRemainder(dividingBy: 1), saturation: 0.78, brightness: 0.87) }
    var tint: Color {
        let dark = (mode ?? scheme) == .dark
        return Color(hue: hue, saturation: dark ? 0.54 : 0.94, brightness: dark ? 1 : (0.12...0.52).contains(hue) ? 0.43 : 0.73)
    }
}

struct PhoneSettings: View {
    private var palette = PhonePalette()
    var body: some View {
        Section(T("Оформлення")) {
            Picker(T("Тема"), selection: palette.$theme) {
                Text(T("Як у системі")).tag(0)
                Text(T("Світла")).tag(1)
                Text(T("Темна")).tag(2)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(T("Акцентний колір"))
                    Spacer()
                    Image(systemName: "waveform").foregroundStyle(palette.tint).font(.title2.bold())
                }
                Slider(value: palette.$hue, in: 0...1)
                    .tint(.clear)
                    .background {
                        Capsule().fill(LinearGradient(colors: (0...12).map {
                            Color(hue: Double($0) / 12, saturation: 0.75, brightness: 0.97)
                        }, startPoint: .leading, endPoint: .trailing)).frame(height: 10)
                    }
                    .accessibilityLabel(T("Акцентний колір"))
            }
            Toggle(T("Фонове зображення"), isOn: palette.$ambient)
            Toggle(T("Компактний мініплеєр"), isOn: palette.$compact)
            Button(T("Скинути оформлення")) {
                palette.theme = 0
                palette.hue = 0.976
                palette.ambient = true
                palette.compact = false
            }
        }
    }
}

/// A record cut from concentric grooves, with a different label for each local track.
struct RecordArt: View {
    let seed: String
    private var palette = PhonePalette()
    var body: some View {
        let offset = seed.utf8.reduce(0) { ($0 + Int($1)) % 45 }
        let label = Color(hue: (palette.hue + Double(offset) / 360).truncatingRemainder(dividingBy: 1),
                          saturation: 0.84, brightness: 1)
        ZStack {
            Circle().fill(AngularGradient(colors: [palette.ink, .white.opacity(0.32), .black, palette.ink,
                                                    .white.opacity(0.26), .black, palette.ink], center: .center))
                .background(.black, in: Circle())
            ForEach(0..<13, id: \.self) { i in
                Circle().stroke(.white.opacity(i % 4 == 0 ? 0.19 : 0.08), lineWidth: 0.7)
                    .scaleEffect(0.49 + CGFloat(i) * 0.04)
            }
            Circle().fill(LinearGradient(colors: [label, palette.glow], startPoint: .top, endPoint: .bottom))
                .scaleEffect(0.455)
            Circle().stroke(.white.opacity(0.5), lineWidth: 1).scaleEffect(0.38)
            Circle().fill(palette.ink).scaleEffect(0.067)
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

struct PhoneHomeFeature: View {
    @EnvironmentObject private var player: PlayerController
    private var palette = PhonePalette()
    let mix: [Track]
    let openSearch: () -> Void
    let openLibrary: () -> Void

    private var featured: Track? { player.current ?? mix.first }

    var body: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                Label(player.current == nil ? T("Для вас") : player.isPlaying ? T("Зараз грає") : T("Продовжити"),
                      systemImage: "waveform")
                    .font(.caption.bold()).textCase(.uppercase).tracking(1.3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(featured?.displayTitle ?? "Privacy Music")
                        .font(.system(.title, design: .rounded, weight: .bold)).lineLimit(2).minimumScaleFactor(0.8)
                    Text(featured?.displayArtist ?? T("Що хочете послухати?"))
                        .font(.subheadline).foregroundStyle(.white.opacity(0.84)).lineLimit(2)
                }
                Button {
                    if player.current != nil { player.togglePlayPause() }
                    else if !mix.isEmpty { player.play(mix, startAt: 0) }
                    else { openSearch() }
                } label: {
                    Label(featured == nil ? T("Пошук") : player.isPlaying ? T("Пауза") : T("Відтворити"),
                          systemImage: featured == nil ? "magnifyingglass" : player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.bold()).padding(.horizontal, 18).frame(minHeight: 44)
                        .foregroundStyle(palette.ink).background(.white, in: Capsule())
                }.buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 100).padding(22)
            .foregroundStyle(.white)
            .background(alignment: .trailing) {
                ZStack {
                    RecordArt(seed: featured?.id ?? "PM")
                    if let track = featured, track.hasCover || track.thumbnail != nil {
                        CoverView(track: track, size: 94).clipShape(Circle())
                    }
                }.frame(width: 225, height: 225).offset(x: 102, y: 2)
            }
            .background {
                LinearGradient(colors: [palette.ink, palette.glow.opacity(0.65), palette.bright],
                               startPoint: .leading, endPoint: .bottomTrailing).background(palette.ink)
                    .overlay(LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .leading, endPoint: .trailing))
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: palette.glow.opacity(0.18), radius: 14, y: 7)
            HStack(spacing: 12) {
                if mix.count > 1 {
                    shortcut(T("Перемішати"), "shuffle") { player.play(mix.shuffled(), startAt: 0) }
                } else {
                    shortcut(T("Пошук"), "magnifyingglass", openSearch)
                }
                shortcut(T("Медіатека"), "music.note.list", openLibrary)
            }
        }.padding(.horizontal)
    }

    private func shortcut(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(palette.tint.opacity(0.105), in: RoundedRectangle(cornerRadius: 15))
        }
    }
}
