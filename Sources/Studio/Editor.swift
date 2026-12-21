import SwiftUI
import PhotosUI
import Photos
import CoreImage

struct Adjust: Equatable {
    var exposure = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0
    var saturation = 0.0, vibrance = 0.0, warmth = 0.0, tint = 0.0
    var sharpness = 0.0, noise = 0.0
    var turns = 0
    var crop = Crop.original

    func apply(to source: CIImage) -> CIImage {
        var image = source
        image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": exposure])
        image = image.applyingFilter("CIColorControls", parameters: [
            "inputContrast": 1 + contrast * 0.3, "inputSaturation": 1 + saturation])
        image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
            "inputHighlightAmount": 1 - highlights, "inputShadowAmount": shadows])
        image = image.applyingFilter("CIVibrance", parameters: ["inputAmount": vibrance])
        image = image.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: 6500 + warmth * 2500, y: tint * 60),
            "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        if noise > 0 {
            image = image.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": noise * 0.08, "inputSharpness": 0.4])
        }
        if sharpness > 0 {
            image = image.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": sharpness])
        }
        image = image.cropped(to: source.extent)
        for _ in 0..<turns { image = image.oriented(.right) }
        if let wanted = crop.ratio {
            let e = image.extent
            // il formato segue l'orientamento della foto
            let ratio = e.width >= e.height ? max(wanted, 1 / wanted) : min(wanted, 1 / wanted)
            let width = min(e.width, e.height * ratio)
            let height = width / ratio
            image = image.cropped(to: CGRect(x: e.midX - width / 2, y: e.midY - height / 2,
                                             width: width, height: height))
        }
        return image
    }
}

enum Crop: String, CaseIterable {
    case original = "Originale", square = "1:1", social = "4:5", wide = "16:9"
    var ratio: CGFloat? {
        switch self {
        case .original: return nil
        case .square: return 1
        case .social: return 4.0 / 5.0
        case .wide: return 16.0 / 9.0
        }
    }
}

private let renderer = CIContext()

struct EditorView: View {
    let onClose: () -> Void
    @State private var tab = Tab.light

    private let initial: Data?

    init(data: Data? = nil, onClose: @escaping () -> Void) {
        self.initial = data
        self.onClose = onClose
    }
    @State private var item: PhotosPickerItem?
    @State private var full: CIImage?
    @State private var small: CIImage?
    @State private var shown: CGImage?
    @State private var before: CGImage?
    @State private var comparing = false
    @State private var adjust = Adjust()
    @State private var message = ""
    @State private var saving = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { onClose() } label: { Image(systemName: "arrow.left") }
                Spacer()
                PhotosPicker("Scegli foto", selection: $item, matching: .images)
                Spacer()
                Button("Salva copia") { save() }
                    .disabled(full == nil || saving)
            }
            .padding(.horizontal)

            ZStack {
                if let image = comparing ? before : shown {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    Text("Scegli una foto da modificare").foregroundStyle(.gray)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onLongPressGesture(minimumDuration: 30, perform: {}, onPressingChanged: { comparing = $0 })

            Text(message.isEmpty ? "Tieni premuta la foto per vedere l'originale" : message)
                .font(.caption).foregroundStyle(.gray)

            HStack(spacing: 20) {
                Button("Ruota") { adjust.turns = (adjust.turns + 1) % 4 }
                Button(adjust.crop.rawValue) {
                    let all = Crop.allCases
                    adjust.crop = all[(all.firstIndex(of: adjust.crop)! + 1) % all.count]
                }
                Button("Azzera") { adjust = Adjust() }
            }
            .font(.subheadline)

            tabBar
            ScrollView {
                VStack(spacing: 8) { controls }
                    .padding(.horizontal)
            }
            .frame(height: 200)
        }
        .background(Color.black.ignoresSafeArea())
        .tint(Color.gold)
        .preferredColorScheme(.dark)
        .onChange(of: item) { _, newItem in load(newItem) }
        .task {
            // apre subito l'ultima foto scattata
            if full == nil, let initial { await open(initial) }
        }
        .task(id: adjust) { await render() }
    }

    enum Tab: String, CaseIterable {
        case light = "Luce", color = "Colore", detail = "Dettagli", presets = "Preset"
        var icon: String {
            switch self {
            case .light: return "sun.max"
            case .color: return "drop"
            case .detail: return "triangle"
            case .presets: return "square.stack.3d.up"
            }
        }
    }

    private var tabBar: some View {
        HStack {
            ForEach(Tab.allCases, id: \.self) { item in
                Button { tab = item } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                        Text(item.rawValue).font(.caption2)
                    }
                    .foregroundStyle(tab == item ? Color.gold : Color.white)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 8)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    @ViewBuilder private var controls: some View {
        switch tab {
        case .light:
            row("Esposizione", $adjust.exposure, -2...2)
            row("Contrasto", $adjust.contrast, -1...1)
            row("Recupera luci", $adjust.highlights, 0...1)
            row("Ombre", $adjust.shadows, -1...1)
        case .color:
            row("Temperatura", $adjust.warmth, -1...1)
            row("Tinta", $adjust.tint, -1...1)
            row("Saturazione", $adjust.saturation, -1...1)
            row("Vividezza", $adjust.vibrance, -1...1)
        case .detail:
            row("Nitidezza", $adjust.sharpness, 0...2)
            row("Rumore", $adjust.noise, 0...1)
        case .presets:
            preset("Alba in montagna", Adjust(contrast: 0.2, highlights: 0.3, shadows: 0.2, vibrance: 0.3, warmth: 0.25))
            preset("Cinema", Adjust(contrast: 0.35, shadows: -0.1, saturation: -0.15, warmth: 0.1, tint: 0.05))
            preset("Bianco e nero", Adjust(contrast: 0.3, saturation: -1, sharpness: 0.5))
            preset("Naturale", Adjust(shadows: 0.1, vibrance: 0.15, sharpness: 0.3))
        }
    }

    private func preset(_ name: String, _ value: Adjust) -> some View {
        Button(name) {
            var new = value
            new.turns = adjust.turns
            new.crop = adjust.crop
            adjust = new
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name).font(.caption).frame(width: 92, alignment: .leading)
            Slider(value: value, in: range)
        }
    }

    private func load(_ newItem: PhotosPickerItem?) {
        guard let newItem else { return }
        message = "Carico la foto..."
        Task {
            guard let data = try? await newItem.loadTransferable(type: Data.self) else {
                message = "Non riesco ad aprire questa foto"
                return
            }
            await open(data)
        }
    }

    private func open(_ data: Data) async {
            guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
                message = "Non riesco ad aprire questa foto"
                return
            }
            let scale = min(1, 1200 / max(image.extent.width, image.extent.height))
            let reduced = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            full = image
            small = reduced
            before = renderer.createCGImage(reduced, from: reduced.extent)
            adjust = Adjust()
            message = ""
            await render()
    }

    private func render() async {
        guard let small else { return }
        let settings = adjust
        let result = await Task.detached { () -> CGImage? in
            let output = settings.apply(to: small)
            return renderer.createCGImage(output, from: output.extent)
        }.value
        if !Task.isCancelled { shown = result }
    }

    // Salva sempre una copia: l'originale non viene toccato
    private func save() {
        guard let full else { return }
        saving = true
        message = "Salvo..."
        let settings = adjust
        Task {
            let data = await Task.detached { () -> Data? in
                let output = settings.apply(to: full)
                return renderer.heifRepresentation(of: output, format: .RGBA8,
                    colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, options: [:])
            }.value
            var ok = false
            if let data {
                let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                if status == .authorized || status == .limited {
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                        }
                        ok = true
                    } catch {}
                }
            }
            message = ok ? "Copia salvata in Foto" : "Salvataggio non riuscito"
            saving = false
        }
    }
}
