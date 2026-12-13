import ImageIO
import CryptoKit
import PhotosUI
import SwiftUI

/// Covers stay inside the active profile, separate from shared playlists and cloud exports.
enum PlaylistArt {
    static let changed = Notification.Name("PlaylistArt.changed")

    static func file(_ id: String) -> URL {
        let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return PhoneProfile.currentDirectory.appendingPathComponent("playlist-\(digest).jpg")
    }

    static func save(_ image: UIImage?, for id: String) throws {
        let url = file(id)
        if let image {
            guard let bytes = image.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
            try Storage.write(bytes, to: url)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        NotificationCenter.default.post(name: changed, object: url)
    }

    static func composite(_ images: [UIImage]) -> UIImage? {
        guard images.count == 1 || images.count == 4 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side: CGFloat = 1024
        let tile = images.count == 4 ? side / 2 : side
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            for (i, image) in images.enumerated() {
                let cell = CGRect(x: CGFloat(i % 2) * tile, y: CGFloat(i / 2) * tile, width: tile, height: tile)
                let scale = tile / max(1, min(image.size.width, image.size.height))
                let w = image.size.width * scale, h = image.size.height * scale
                context.cgContext.saveGState()
                context.cgContext.clip(to: cell)
                image.draw(in: CGRect(x: cell.midX - w / 2, y: cell.midY - h / 2, width: w, height: h))
                context.cgContext.restoreGState()
            }
        }
    }
}

struct PlaylistCover: View {
    let playlist: UserPlaylist
    @State private var image: UIImage?

    var body: some View {
        let url = PlaylistArt.file(playlist.id)
        Color.clear.overlay {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if playlist.id.isEmpty {
                LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "heart.fill").resizable().scaledToFit().scaleEffect(0.44).foregroundStyle(.white)
            } else {
                RemoteImage(url: YTParser.resize(playlist.songs.first?.thumbnail, 544))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { image = UIImage(contentsOfFile: url.path) }
        .onReceive(NotificationCenter.default.publisher(for: PlaylistArt.changed)) { note in
            if note.object as? URL == url { image = UIImage(contentsOfFile: url.path) }
        }
        .accessibilityHidden(true)
    }
}

struct PlaylistArtPicker: View {
    let playlist: UserPlaylist
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var failure: String?
    @State private var search = ""

    private var choices: [Song] {
        var seen = Set<String>()
        return playlist.songs.filter { song in
            guard let url = song.thumbnail, song.matchesPlaylistQuery(search) else { return false }
            return seen.insert(url).inserted
        }
    }

    var body: some View {
        let songs = choices
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(phoneText("Вибрати з Фото", "Choose from Photos"), systemImage: "photo.on.rectangle")
                    }
                    if songs.count >= 4 {
                        Button { choose(Array(songs.prefix(4))) } label: {
                            HStack {
                                Label(phoneText("Колаж", "Collage"), systemImage: "square.grid.2x2")
                                Spacer()
                                ForEach(songs.prefix(4), id: \.thumbnail) { song in
                                    RemoteImage(url: YTParser.resize(song.thumbnail, 120), thumbnail: true).frame(width: 30, height: 30)
                                }
                            }
                        }
                    }
                    Button { save(nil) } label: { Label(phoneText("Стандартна обкладинка", "Default artwork"), systemImage: "arrow.uturn.backward") }
                } footer: {
                    Text(phoneText("Власна обкладинка зберігається лише в цьому профілі на пристрої.", "Custom artwork stays in this profile on this device."))
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                if !songs.isEmpty {
                    Section(phoneText("З пісень плейлиста", "From playlist tracks")) {
                        ForEach(songs, id: \.thumbnail) { song in
                            Button { choose([song]) } label: {
                                HStack {
                                    RemoteImage(url: YTParser.resize(song.thumbnail, 180), thumbnail: true).frame(width: 56, height: 56)
                                    VStack(alignment: .leading) {
                                        Text(song.title)
                                        Text(song.artistText).font(.caption).foregroundStyle(.secondary)
                                    }.lineLimit(1)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
            .searchable(text: $search, prompt: phoneText("Пісня, виконавець або альбом", "Song, artist or album"))
            .navigationTitle(T("Змінити обкладинку"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(T("Скасувати")) { dismiss() }.disabled(busy) }
            .task(id: item) {
                guard let item else { return }
                busy = true
                defer { busy = false }
                guard let bytes = try? await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { failed(); return }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let image = PlaylistArt.composite([UIImage(cgImage: cgImage)]) else { failed(); return }
                if !Task.isCancelled { save(image) }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func choose(_ songs: [Song]) {
        busy = true
        Task {
            defer { busy = false }
            var images: [UIImage] = []
            for song in songs {
                guard let url = YTParser.resize(song.thumbnail, 544), let file = await ImageCache.shared.load(url),
                      let image = UIImage(contentsOfFile: file.path) else { failed(); return }
                images.append(image)
            }
            guard let result = PlaylistArt.composite(images) else { failed(); return }
            save(result)
        }
    }

    private func failed() { failure = phoneText("Не вдалося прочитати обкладинку", "Could not read artwork") }

    private func save(_ image: UIImage?) {
        do {
            try PlaylistArt.save(image, for: playlist.id)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
