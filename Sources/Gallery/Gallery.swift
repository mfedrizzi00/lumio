import SwiftUI
import Vision
import ImageIO
import AVKit
import Photos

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

    // `id` = nome del file al sicuro nel vault: con quello si ritrova l'originale in Foto
    static func add(data: Data, metadata: [String: Any], id: String = UUID().uuidString) {
        let info = ShotInfo.text(metadata)

        queue.async {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                  ] as CFDictionary),
                  let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.85) else { return }
            let shot = Shot(id: id, date: Date(), info: info, score: nil)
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

    // Miniatura e durata si leggono dal file prima che passi a Foto
    static func addVideo(_ url: URL, summary: String) async {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        let frame = try? await generator.image(at: .zero).image
        let info = summary + " · " + Recording.clock(Int(duration.rounded()))
        let shot = Shot(id: url.deletingPathExtension().lastPathComponent, date: Date(),
                        info: info, score: nil, video: true)
        queue.sync {
            let previous = load()
            if let frame, let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.85) {
                try? jpeg.write(to: file(shot))
            }
            write([shot] + previous.filter { $0.id != shot.id })
        }
    }

    static func link(_ id: String, asset: String) {
        queue.async {
            var shots = load()
            if let i = shots.firstIndex(where: { $0.id == id }) {
                shots[i].asset = asset
                write(shots)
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
    var onEdit: ((Data) -> Void)?
    @State private var opening = false
    @State private var editNote = ""
    @State private var shots: [Shot] = []
    @State private var comparing = false
    @State private var picked: [Shot] = []
    @State private var open: Shot?
    @State private var showPair = false

    init(onClose: @escaping () -> Void, onEdit: ((Data) -> Void)? = nil) {
        self.onClose = onClose
        self.onEdit = onEdit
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
            .overlay(alignment: .bottomLeading) {
                if shot.video == true {
                    Image(systemName: "play.fill").font(.system(size: 12))
                        .padding(6)
                        .shadow(radius: 3)
                }
            }
            .overlay {
                if picked.contains(shot) { Rectangle().stroke(Color.gold, lineWidth: 4) }
            }
    }

    private func tap(_ shot: Shot) {
        guard comparing else {
            open = shot
            return
        }
        // il confronto è solo tra foto
        guard shot.video != true else { return }
        if picked.contains(shot) {
            picked.removeAll { $0 == shot }
        } else if picked.count < 2 {
            picked.append(shot)
        }
        if picked.count == 2 { showPair = true }
    }

    private func detail(_ shot: Shot) -> some View {
        VStack(spacing: 14) {
            if shot.video == true {
                VideoPreview(shot: shot)
            } else if let image = ShotStore.image(shot) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            }
            Text(shot.info.isEmpty ? "Nessun dato di scatto" : shot.info)
                .font(.footnote.monospacedDigit())
            Text(shot.date.formatted(date: .abbreviated, time: .shortened)).eyebrow()
            if let score = shot.score { Text("Estetica automatica \(score)/10").foregroundStyle(Color.gold) }
            if shot.video != true, onEdit != nil {
                GoldButton(title: opening ? "Apro l'originale…" : "Sviluppa in Studio") { edit(shot) }
                    .disabled(opening)
                if !editNote.isEmpty {
                    Text(editNote).font(.caption2).foregroundStyle(Color.amber).multilineTextAlignment(.center)
                }
            }
            Button("Togli dalla galleria", role: .destructive) {
                ShotStore.delete(shot)
                shots = ShotStore.load()
                open = nil
            }
            .font(.footnote)
            Text(shot.video == true ? "Il video resta nell'app Foto" : "La foto originale resta nell'app Foto").font(.caption2).foregroundStyle(Color.muted)
        }
        .padding()
        .presentationBackground(Color.graphite)
        .preferredColorScheme(.dark)
        .onDisappear { editNote = "" }
    }

    // Lo Studio lavora sull'originale in Foto, non sulla copia ridotta della Galleria
    private func edit(_ shot: Shot) {
        opening = true
        editNote = ""
        Task {
            do {
                let data = try await PhotoOriginals.load(shotID: shot.id)
                opening = false
                open = nil
                onEdit?(data)
            } catch {
                opening = false
                editNote = (error as? PhotoOriginals.Failure)?.text ?? "Non riesco ad aprire l'originale"
            }
        }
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

// Riproduce il video che sta in Foto: l'accesso si chiede solo quando serve
struct VideoPreview: View {
    let shot: Shot
    @State private var player: AVPlayer?
    @State private var note = ""

    var body: some View {
        VStack(spacing: 8) {
            if let player {
                VideoPlayer(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            } else {
                if let image = ShotStore.image(shot) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Radius.small))
                }
                GoldButton(title: "Riproduci") { Task { await load() } }
                if !note.isEmpty { Text(note).font(.caption2).foregroundStyle(Color.muted) }
            }
        }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        // l'identificativo può essere arrivato dopo l'apertura della griglia
        let id = ShotStore.load().first { $0.id == shot.id }?.asset
        guard let id else {
            note = "Il video non è ancora arrivato in Foto"
            return
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            note = "Non trovo il video: controlla l'accesso a Foto"
            return
        }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
            DispatchQueue.main.async {
                guard let item else {
                    note = "Video non disponibile"
                    return
                }
                player = AVPlayer(playerItem: item)
                player?.play()
            }
        }
    }
}
