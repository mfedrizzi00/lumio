import SwiftUI
import Vision
import ImageIO

// Copie ridotte degli scatti con i dati tecnici. Gli originali restano in Foto.
enum ShotStore {
    private static let queue = DispatchQueue(label: "lumio.shots")

    private static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var index: GalleryIndex { GalleryIndex(folder: folder) }

    static func load() -> [Shot] { index.load() }

    private static func write(_ shots: [Shot]) { index.save(shots) }

    private static let cache = NSCache<NSString, UIImage>()

    // Miniatura per la griglia, decodificata fuori dall'interfaccia
    static func thumbnail(_ shot: Shot) async -> UIImage? {
        if let ready = cache.object(forKey: shot.id as NSString) { return ready }
        let url = file(shot)
        let image = await Task.detached { () -> UIImage? in
            UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 400, height: 400))
        }.value
        if let image { cache.setObject(image, forKey: shot.id as NSString) }
        return image
    }

    static func file(_ shot: Shot) -> URL { folder.appendingPathComponent(shot.id + ".jpg") }

    static func image(_ shot: Shot) -> UIImage? { UIImage(contentsOfFile: file(shot).path) }

    static func add(data: Data, metadata: [String: Any]) {
        let exif = metadata["{Exif}"] as? [String: Any] ?? [:]
        var parts: [String] = []
        if let iso = (exif["ISOSpeedRatings"] as? [NSNumber])?.first { parts.append("ISO \(iso.intValue)") }
        if let time = (exif["ExposureTime"] as? NSNumber)?.doubleValue, time > 0 {
            parts.append(time < 0.5 ? "1/\(Int((1 / time).rounded())) s" : String(format: "%.1f s", time))
        }
        if let f = (exif["FNumber"] as? NSNumber)?.doubleValue { parts.append(String(format: "ƒ/%.1f", f)) }
        if let mm = (exif["FocalLenIn35mmFilm"] as? NSNumber)?.intValue { parts.append("\(mm) mm") }
        let info = parts.joined(separator: " · ")

        queue.async {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                  ] as CFDictionary),
                  let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.85) else { return }
            let shot = Shot(id: UUID().uuidString, date: Date(), info: info, score: nil)
            let previous = load()
            try? jpeg.write(to: file(shot))
            write([shot] + previous)
            Task {
                guard let result = try? await CalculateImageAestheticsScoresRequest().perform(on: small) else { return }
                let score = Int(((Double(result.overallScore) + 1) / 2 * 9 + 1).rounded())
                queue.async {
                    var shots = load()
                    if let i = shots.firstIndex(where: { $0.id == shot.id }) {
                        shots[i].score = score
                        write(shots)
                    }
                }
            }
        }
    }

    static func delete(_ shot: Shot) {
        queue.sync {
            try? FileManager.default.removeItem(at: file(shot))
            write(load().filter { $0.id != shot.id })
        }
    }
}

struct GalleryView: View {
    let onClose: () -> Void
    @State private var shots: [Shot] = []
    @State private var comparing = false
    @State private var picked: [Shot] = []
    @State private var open: Shot?
    @State private var showPair = false

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 8) {
            ScreenHeader(title: "Galleria", onBack: onClose) {
                IconButton(symbol: "rectangle.split.1x2", label: "Confronta due foto", on: comparing) {
                    comparing.toggle()
                    picked = []
                }
            }
            if comparing { Text("Scegli due foto").eyebrow(.gold) }
            if shots.isEmpty {
                EmptyState(symbol: "square.grid.2x2", text: "Qui compaiono le foto scattate con LUMIO")
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(shots) { shot in
                            cell(shot).onTapGesture { tap(shot) }
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .background(Color.ink.ignoresSafeArea())
        .onAppear { shots = ShotStore.load() }
        .sheet(item: $open) { shot in detail(shot) }
        .sheet(isPresented: $showPair, onDismiss: { picked = [] }) { PairView(shots: picked) }
    }

    private func cell(_ shot: Shot) -> some View {
        ShotCell(shot: shot)
            .contentShape(Rectangle())
            .overlay {
                if picked.contains(shot) { Rectangle().stroke(Color.gold, lineWidth: 4) }
            }
    }

    private func tap(_ shot: Shot) {
        guard comparing else {
            open = shot
            return
        }
        if picked.contains(shot) {
            picked.removeAll { $0 == shot }
        } else if picked.count < 2 {
            picked.append(shot)
        }
        if picked.count == 2 { showPair = true }
    }

    private func detail(_ shot: Shot) -> some View {
        VStack(spacing: 14) {
            if let image = ShotStore.image(shot) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            }
            Text(shot.info.isEmpty ? "Nessun dato di scatto" : shot.info)
                .font(.footnote.monospacedDigit())
            Text(shot.date.formatted(date: .abbreviated, time: .shortened)).eyebrow()
            if let score = shot.score { Text("Voto \(score)/10").foregroundStyle(Color.gold) }
            Button("Togli dalla galleria", role: .destructive) {
                ShotStore.delete(shot)
                shots = ShotStore.load()
                open = nil
            }
            .font(.footnote)
            Text("La foto originale resta nell'app Foto").font(.caption2).foregroundStyle(Color.muted)
        }
        .padding()
        .presentationBackground(Color.graphite)
        .preferredColorScheme(.dark)
    }
}

// Due foto a confronto con lo stesso ingrandimento
struct PairView: View {
    let shots: [Shot]
    @State private var scale: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var startScale: CGFloat = 1
    @State private var startOffset = CGSize.zero

    var body: some View {
        VStack(spacing: 6) {
            ForEach(shots) { shot in
                Color.black
                    .overlay {
                        if let image = ShotStore.image(shot) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .scaleEffect(scale)
                                .offset(offset)
                        }
                    }
                    .clipped()
                Text(shot.info).font(.caption2)
            }
        }
        .contentShape(Rectangle())
        .gesture(MagnifyGesture()
            .onChanged { scale = max(1, min(8, startScale * $0.magnification)) }
            .onEnded { _ in startScale = scale })
        .simultaneousGesture(DragGesture()
            .onChanged {
                offset = CGSize(width: startOffset.width + $0.translation.width,
                                height: startOffset.height + $0.translation.height)
            }
            .onEnded { _ in startOffset = offset })
        .preferredColorScheme(.dark)
    }
}

struct ShotCell: View {
    let shot: Shot
    @State private var image: UIImage?

    var body: some View {
        Color.graphite
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: shot.id) { image = await ShotStore.thumbnail(shot) }
    }
}
