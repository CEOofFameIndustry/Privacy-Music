import SwiftUI
import PhotosUI
import ImageIO

struct PhonePalette: DynamicProperty {
    @AppStorage("phone.theme") var theme = 2
    @AppStorage("phone.hue") var hue = 0.976
    @AppStorage("phone.ambient") var ambient = true
    @AppStorage("phone.compact") var compact = false
    @AppStorage("phone.dense") var dense = false
    @AppStorage("phone.paper") var paper = 4
    @AppStorage("phone.monochrome") var mono = false
    @AppStorage("phone.scale") var scale = 0
    @AppStorage("phone.glass") var glass = true
    @AppStorage("phone.opacity") var opacity = 0.34
    @AppStorage("phone.intensity") var intensity = 0.76
    @AppStorage("phone.gradient") var gradient = true
    @AppStorage("phone.blur") var blur = 10.0
    @Environment(\.colorScheme) private var scheme

    var mode: ColorScheme? { theme == 1 ? .light : theme == 2 ? .dark : nil }
    var dark: Bool { (mode ?? scheme) == .dark }
    var ink: Color { Color(red: 0.073, green: 0.063, blue: 0.106) }
    var bright: Color { mono ? .primary : Color(hue: hue, saturation: 0.73, brightness: 1) }
    var glow: Color { Color(hue: (hue + 0.88).truncatingRemainder(dividingBy: 1), saturation: 0.78, brightness: 0.87) }
    var tint: Color {
        if mono { return dark ? .white : .black }
        return Color(hue: hue, saturation: dark ? intensity : min(1, intensity + 0.16), brightness: dark ? 1 : (0.12...0.52).contains(hue) ? 0.43 : 0.73)
    }
    static let swatches = [0x000000, 0x141416, 0x091326, 0x0c201b, 0x1d0c15, 0x1b132d,
        0x071f29, 0x23160e, 0x1e2334, 0x241429, 0x211e11, 0x141d23,
        0x24121a, 0x10172e, 0x14251c, 0x281c1b, 0x161724, 0x131c20]
    static let names = ["OLED","Graphite","Midnight","Forest","Wine","Violet",
        "Lagoon","Cacao","Dusk","Orchid","Olive","Storm","Cherry","Iris","Moss","Clay","Ash","Fjord"]
    func paperColor(_ n: Int) -> Color {
        let v = Self.swatches.indices.contains(n) ? Self.swatches[n] : Self.swatches[4]
        let f = dark ? 1.0 : 0.25
        let w = dark ? 0.0 : 0.93
        func c(_ b: Int) -> Double { min(1, w + f * Double(b & 255) / 255) }
        return Color(red: c(v >> 16), green: c(v >> 8), blue: c(v))
    }
    var base: Color { paperColor(paper) }
}

@MainActor
final class PhoneWallpaper: ObservableObject {
    static let shared = PhoneWallpaper()
    private let file = Storage.root.appendingPathComponent("wallpaper.jpg")
    @Published private(set) var image: UIImage?
    private init() { image = UIImage(contentsOfFile: file.path) }

    func replace(_ data: Data?) throws {
        guard let data else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            image = nil
            return
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let result = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.84) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Storage.write(result, to: file)
        image = UIImage(cgImage: thumb)
    }
}

struct PhoneBackdrop: View {
    @ObservedObject private var wallpaper = PhoneWallpaper.shared
    @Environment(\.phoneLimited) private var limited
    @Environment(\.accessibilityReduceTransparency) private var solid
    var palette = PhonePalette()
    var body: some View {
        ZStack {
            palette.base
            if !solid, !limited, let image = wallpaper.image {
                GeometryReader { geo in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: palette.blur).opacity(palette.dark ? 0.35 : 0.18).clipped()
                }
            }
            if palette.paper != 0 && !solid && !limited && palette.gradient {
                RadialGradient(colors: [palette.bright.opacity(0.12), .clear], center: .topTrailing,
                               startRadius: 0, endRadius: 390)
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

private struct PhoneGlass: ViewModifier {
    @Environment(\.phoneLimited) private var limited
    @Environment(\.accessibilityReduceTransparency) private var solid
    var palette = PhonePalette()
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if limited || solid || !palette.glass {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content.background(palette.base.opacity(palette.opacity), in: shape).glassEffect(.regular.interactive(), in: shape)
            } else {
                material(content, shape: shape)
            }
            #else
            if #available(iOS 26, *) {
                content.background(palette.base.opacity(palette.opacity), in: shape)
                    .background { RuntimeGlass(radius: radius).allowsHitTesting(false) }
            } else { material(content, shape: shape) }
            #endif
        }
    }
    private func material(_ content: Content, shape: RoundedRectangle) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .background(palette.base.opacity(palette.opacity), in: shape)
            .overlay {
                shape.fill(LinearGradient(colors: [.white.opacity(0.12), .clear, palette.tint.opacity(0.055)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.04),
                    .white.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.85)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
    }
}

extension View {
    func phoneGlass(radius: CGFloat) -> some View { modifier(PhoneGlass(radius: radius)) }

    @ViewBuilder func phoneSurface() -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            scrollContentBackground(.hidden).background { PhoneBackdrop() }
                .toolbarBackground(.regularMaterial, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        } else { self }
    }
}

struct PhoneSettings: View {
    var palette = PhonePalette()
    @ObservedObject private var wallpaper = PhoneWallpaper.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var photo: PhotosPickerItem?
    @State private var error: String?
    @State private var position = 0.38

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                Text(T("Стиль інтерфейсу")).font(.headline)
                HStack(spacing: 12) {
                    option(true, T("Як YouTube Music"), "rectangle.grid.2x2.fill")
                    option(false, T("Мінімалістичний"), "rectangle.stack.fill")
                }
                VStack(spacing: 12) {
                    HStack {
                        RecordArt(seed: "Preview").frame(width: 48, height: 48)
                        VStack(alignment: .leading) {
                            Text(T("Назва пісні")).bold()
                            Text("Privacy Music  ·  3:21").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(palette.tint)
                    }
                    Slider(value: $position).accessibilityLabel(T("Позиція"))
                }.padding(16).phoneGlass(radius: palette.dense ? 12 : 25)
                Picker(T("Тема"), selection: palette.$theme) {
                    Text(T("Як у системі")).tag(0)
                    Text(T("Світла")).tag(1)
                    Text(T("Темна")).tag(2)
                }.pickerStyle(.segmented)
                presets
                Text(T("Колір фону")).font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                    ForEach(0..<PhonePalette.swatches.count, id: \.self) { n in
                        swatch(palette.paperColor(n), selected: n == palette.paper, name: PhonePalette.names[n]) {
                            palette.paper = n
                        }
                    }
                }
                Text(T("Акцентний колір")).font(.headline)
                HStack(spacing: 6) {
                    swatch(.primary, selected: palette.mono, name: T("Як у системі")) { palette.mono = true }
                    ForEach([0.976, 0.065, 0.44, 0.59, 0.76], id: \.self) { hue in
                        swatch(Color(hue: hue, saturation: 0.78, brightness: 0.98),
                               selected: !palette.mono && abs(hue - palette.hue) < 0.002,
                               name: T("Акцентний колір") + " " + String(Int(360 * hue)) + "°") {
                            palette.hue = hue
                            palette.mono = false
                        }
                    }
                }
                Slider(value: Binding(get: { palette.hue }, set: { palette.mono = false; palette.hue = $0 }))
                    .tint(.clear).accessibilityLabel(T("Акцентний колір"))
                    .background {
                        Capsule().fill(LinearGradient(colors: (0...12).map {
                            Color(hue: Double($0) / 12, saturation: 0.8, brightness: 0.96)
                        }, startPoint: .leading, endPoint: .trailing)).frame(height: 8)
                    }
                extras
            }.padding(18)
        }
        .phoneSurface()
        .navigationTitle(T("Оформлення"))
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: palette.dense)
        .task(id: photo) {
            guard let photo else { return }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self), !Task.isCancelled else { return }
                try wallpaper.replace(data)
            } catch { self.error = error.localizedDescription }
            self.photo = nil
        }
    }

    private var presets: some View {
        let presets: [(String, Int, Double)] = [("Північ", 2, 0.57), ("Інжир", 5, 0.79), ("Роса", 6, 0.48),
            ("Теракота", 15, 0.055), ("Сакура", 12, 0.935), ("Кедр", 14, 0.29), ("Кварц", 8, 0.64), ("Мед", 7, 0.106)]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(presets, id: \.0) { name, paper, hue in
                    let color = Color(hue: hue, saturation: 0.68, brightness: 0.95)
                    Button {
                        palette.mono = false
                        palette.paper = paper
                        palette.hue = hue
                        palette.intensity = 0.68
                    } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            Image(systemName: "waveform").font(.title2.bold())
                            Text(name).font(.subheadline.bold())
                        }.padding(14).frame(minWidth: 118, alignment: .leading)
                        .foregroundStyle(.white)
                        .background(LinearGradient(colors: [color, color.opacity(0.25), .black.opacity(0.45)],
                            startPoint: .topTrailing, endPoint: .bottomLeading))
                        .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 20))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var extras: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(T("Вибрати зображення"), systemImage: "photo")
                }.buttonStyle(.bordered)
                Spacer()
                if wallpaper.image != nil {
                    Button(role: .destructive) { resetImage() } label: { Image(systemName: "trash") }
                        .accessibilityLabel(T("Видалити"))
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            if wallpaper.image != nil {
                Text(T("Розмиття: {0}", Int(palette.blur))).font(.footnote)
                Slider(value: palette.$blur, in: 0...38)
                    .accessibilityLabel(T("Розмиття"))
            }
            Toggle("Liquid Glass", isOn: palette.$glass)
            if palette.glass {
                LabeledContent("Прозорість", value: "\(Int((1 - palette.opacity) * 100))%")
                Slider(value: Binding(get: { 1 - palette.opacity }, set: { palette.opacity = 1 - $0 }), in: 0.1...1)
                    .accessibilityLabel("Прозорість")
            }
            Toggle("Градієнт фону", isOn: palette.$gradient)
            Text("Насиченість акценту").font(.headline)
            Slider(value: palette.$intensity, in: 0.3...1).accessibilityLabel("Насиченість")
            Toggle(T("Фон з обкладинки"), isOn: palette.$ambient)
            Toggle(T("Компактний мініплеєр"), isOn: palette.$compact)
            Text(T("Розмір тексту")).font(.headline)
            Picker(T("Розмір тексту"), selection: palette.$scale) {
                Text("A−").tag(-1)
                Text(T("Як у системі")).tag(0)
                Text("A+").tag(1)
            }.pickerStyle(.segmented)
            Button(T("Скинути оформлення")) {
                palette.theme = 2
                palette.hue = 0.976
                palette.mono = false
                palette.dense = false
                palette.paper = 4
                palette.scale = 0
                palette.glass = true
                palette.ambient = true
                palette.compact = false
                palette.opacity = 0.34
                palette.intensity = 0.76
                palette.gradient = true
                palette.blur = 10
                resetImage()
            }.frame(minHeight: 44)
        }.padding(16).phoneGlass(radius: 22)
    }

    private func resetImage() {
        do { try wallpaper.replace(nil) } catch { self.error = error.localizedDescription }
    }

    private func option(_ dense: Bool, _ title: String, _ icon: String) -> some View {
        Button { palette.dense = dense } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(palette.tint)
                Text(title).font(.subheadline.bold()).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 75, alignment: .leading)
            .padding(12).phoneGlass(radius: 18)
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(palette.dense == dense ? Color.primary : .clear, lineWidth: 2) }
        }.buttonStyle(.plain).accessibilityAddTraits(palette.dense == dense ? .isSelected : [])
    }

    private func swatch(_ color: Color, selected: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(color).overlay { Circle().strokeBorder(.secondary.opacity(0.5)) }
                .padding(4).overlay {
                    if selected {
                        Circle().strokeBorder(.primary, lineWidth: 2)
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white).shadow(radius: 2)
                    }
                }.frame(maxWidth: 52).aspectRatio(1, contentMode: .fit)
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
/// A record cut from concentric grooves, with a different label for each local track.
struct RecordArt: View {
    let seed: String
    var palette = PhonePalette()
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

struct PhonePower: ViewModifier {
    @AppStorage("phone.eco") private var forced = false
    @State private var limited = PhonePolicy.energySaving
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var player: PlayerController

    private func update() {
        limited = PhonePolicy.energySaving
        if limited { player.clearPreloading() }
    }

    func body(content: Content) -> some View {
        content.transaction { t in
            if forced || limited || reduced {
                t.animation = nil
                t.disablesAnimations = true
            }
        }
        .environment(\.phoneLimited, limited || forced)
        .onChange(of: forced) { _, _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in update() }
    }
}

private struct LimitedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var phoneLimited: Bool {
        get { self[LimitedKey.self] }
        set { self[LimitedKey.self] = newValue }
    }
}

private struct RuntimeGlass: UIViewRepresentable {
    let radius: CGFloat
    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: PMRegularGlass() ?? UIBlurEffect(style: .systemThinMaterial))
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        return view
    }
    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        view.layer.cornerRadius = radius
    }
}
