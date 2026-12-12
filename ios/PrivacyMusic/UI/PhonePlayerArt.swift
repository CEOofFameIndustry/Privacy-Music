import Photos
import SwiftUI
import UIKit

/// Present with fullScreenCover. A captured image remains stable across track changes.
struct PhonePlayerArt: View {
    let title: String
    var thumbnail: String? = nil
    var image: UIImage? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var downloaded: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    @State private var saving = false
    @State private var saved = false
    @State private var denied = false
    @State private var saveError = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let picture = image ?? downloaded {
                    ZoomableArtwork(image: picture)
                        .accessibilityLabel(title)
                    Button {
                        saving = true
                        Task { await save(picture) }
                    } label: {
                        Label(saved ? phoneText("Збережено у Фото", "Saved to Photos") : phoneText("Зберегти у Фото", "Save to Photos"),
                              systemImage: saved ? "checkmark" : "square.and.arrow.down")
                            .frame(minHeight: 44)
                    }
                    .disabled(saving || saved)
                } else if failed {
                    LoadError(message: phoneText("Не вдалося завантажити обкладинку", "Could not load artwork")) { attempt += 1 }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(T("Готово")) { dismiss() }
                }
            }
            .alert(phoneText("Не вдалося зберегти обкладинку", "Could not save artwork"), isPresented: $saveError) {
                if denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button(T("Налаштування")) { UIApplication.shared.open(url) }
                }
                Button(T("Готово"), role: .cancel) {}
            } message: {
                Text(denied ? phoneText("Дозвольте додавати зображення у Фото в налаштуваннях iPhone.", "Allow adding pictures in iPhone Settings.") : phoneText("Спробуйте ще раз.", "Try again."))
            }
        }
        .preferredColorScheme(.dark)
        .task(id: attempt) {
            guard image == nil else { return }
            failed = false
            if let thumbnail, let file = await ImageCache.shared.load(thumbnail), !Task.isCancelled {
                downloaded = UIImage(contentsOfFile: file.path)
            }
            if !Task.isCancelled { failed = downloaded == nil }
        }
    }

    @MainActor private func save(_ image: UIImage) async {
        defer { saving = false }
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        denied = access != .authorized && access != .limited
        guard !denied else { saveError = true; return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            saved = true
        } catch {
            saveError = true
        }
    }
}

private struct ZoomableArtwork: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ArtworkScroller {
        ArtworkScroller(image: image)
    }

    func updateUIView(_ view: ArtworkScroller, context: Context) {}

    final class ArtworkScroller: UIScrollView, UIScrollViewDelegate {
        private let picture: UIImageView
        private var viewport = CGSize.zero

        init(image: UIImage) {
            picture = UIImageView(image: image)
            super.init(frame: .zero)
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            delegate = self
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            let tap = UITapGestureRecognizer(target: self, action: #selector(zoomAtTap(_:)))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { return nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard viewport != bounds.size else { return }
            viewport = bounds.size
            zoomScale = 1
            picture.frame = CGRect(origin: .zero, size: viewport)
            contentSize = viewport
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func zoomAtTap(_ gesture: UITapGestureRecognizer) {
            if zoomScale > 1 {
                setZoomScale(1, animated: true)
            } else {
                let center = gesture.location(in: picture)
                zoom(to: CGRect(x: center.x - bounds.width / 5, y: center.y - bounds.height / 5,
                                width: bounds.width / 2.5, height: bounds.height / 2.5), animated: true)
            }
        }
    }
}
