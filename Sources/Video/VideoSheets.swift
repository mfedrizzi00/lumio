import SwiftUI

// Formato del montaggio: proporzioni, fotogrammi, HDR, sfondo
struct VideoSetupSheet: View {
    @ObservedObject var model: VideoModel
    let level: StudioLevel
    @Environment(\.dismiss) private var dismiss
    @State private var space = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Formato del montaggio").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                if let p = model.project {
                    Text("Proporzioni").eyebrow()
                    strip(CanvasAspect.allCases, { $0.rawValue }, p.aspect) { a in model.edit { $0.aspect = a } }
                    Text("Sfondo, dove il video non arriva").eyebrow()
                    strip(Backdrop.allCases, { $0.rawValue }, p.backdrop) { b in model.edit { $0.backdrop = b } }
                    if level != .simple {
                        Text("Fotogrammi al secondo").eyebrow()
                        strip([nil] + VideoRate.allCases.map { Optional($0) }, { $0?.rawValue ?? "Come il primo (\(p.frameRate.rawValue))" }, p.rate) { r in model.edit { $0.rate = r } }
                        Text("Se un video ha fotogrammi diversi si adatta: LUMIO ripete o salta quelli che servono").font(.caption2).foregroundStyle(Color.muted)
                    }
                    if level == .pro {
                        Text("Colore").eyebrow()
                        strip([false, true], { $0 ? "HDR (HLG)" : "Standard" }, p.hdr) { v in model.edit { $0.hdr = v } }
                        Text(p.hdr ? "Le luci forti restano forti sugli schermi HDR. I video normali si vedono come prima"
                             : "Si vede uguale ovunque. I video HDR si convertono piegando le luci, non tagliandole").font(.caption2).foregroundStyle(Color.muted)
                    }
                    if level != .simple {
                        Text("Qualità dell'anteprima").eyebrow()
                        strip([540, 720, 1080], { $0 == 540 ? "Fluida" : $0 == 720 ? "Normale" : "Alta" }, model.previewSide) { model.previewSide = $0 }
                        Text("Vale solo mentre lavori. L'esportazione usa sempre gli originali").font(.caption2).foregroundStyle(Color.muted)
                    }
                    Text("Copie nel montaggio: \(ByteCountFormatter.string(fromByteCount: Int64(space), countStyle: .file)). I video presi da Foto non si copiano, se LUMIO può leggerla")
                        .font(.caption2).foregroundStyle(Color.muted)
                }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .task {
            guard let id = model.project?.id else { return }
            space = await Task.detached { VideoFiles.store.bytes(id) }.value
        }
    }

    private func strip<T: Hashable>(_ all: [T], _ name: @escaping (T) -> String, _ now: T, _ set: @escaping (T) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(all, id: \.self) { v in Chip(title: name(v), on: v == now) { set(v) } } }
        }
    }
}

// MARK: cronologia

struct VideoHistorySheet: View {
    @ObservedObject var model: VideoModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Cronologia").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                .padding(.bottom, 14)
                let steps = model.history.steps, here = model.history.position
                ForEach(Array(steps.enumerated().reversed()), id: \.offset) { i, step in
                    Button {
                        Haptics.tick()
                        model.jump(to: i)
                    } label: {
                        HStack(spacing: 12) {
                            Circle().fill(i == here ? Color.gold : Color.clear).overlay(Circle().strokeBorder(Color.gold.opacity(0.5))).frame(width: 9, height: 9)
                            Text(i == 0 ? "All'apertura" : VideoProject.summary(from: steps[i - 1], to: step)).font(.footnote).multilineTextAlignment(.leading)
                                .foregroundStyle(i > here ? Color.muted : Color.white).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 11).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(i == here ? .isSelected : [])
                }
                Text("Vale per questa sessione. Tornare indietro non cancella i passi dopo, finché non fai una modifica nuova").font(.caption2).foregroundStyle(Color.muted).padding(.top, 14)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

// MARK: esportazione

struct VideoExportSheet: View {
    @ObservedObject var model: VideoModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("videoExport") private var stored = Data()
    @AppStorage("videoLevel") private var levelName = StudioLevel.simple.rawValue
    @State private var s = VideoExportSettings()
    @State private var shared: SharedFile?

    private var level: StudioLevel { StudioLevel(rawValue: levelName) ?? .simple }
    private var hdr: Bool { model.project?.hdr ?? false }
    private var rate: VideoRate { s.rate ?? model.project?.frameRate ?? .r30 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Esporta il video").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted).disabled(model.busy)
                }
                Group {
                    Text("Risoluzione").eyebrow()
                    row(ExportSide.allCases, \.title, s.side) { s.side = $0 }
                    if level != .simple {
                        Text("Fotogrammi al secondo").eyebrow()
                        row([nil] + VideoRate.allCases.map { Optional($0) }, { $0?.rawValue ?? "Come il montaggio" }, s.rate) { s.rate = $0 }
                        Text("Codec").eyebrow()
                        row(VideoExportSettings.codecs(hdr: hdr, prores: level == .pro && VideoExporter.hasProRes), \.rawValue, s.codec) { s.codec = $0 }
                        Text(about).font(.caption2).foregroundStyle(Color.muted)
                    }
                    if !s.codec.isProRes { quality }
                }
                .disabled(model.busy)
                summary
                if model.busy {
                    VStack(spacing: 12) {
                        ProgressView(value: min(max(model.workDone ?? 0, 0), 1)).tint(Color.gold)
                        HStack {
                            Text("\(Int((model.workDone ?? 0) * 100))% · \(model.work)").font(.footnote.monospacedDigit())
                            Spacer()
                            Button("Annulla") { model.cancelExport() }.foregroundStyle(Color.gold)
                        }
                        Text("Tieni LUMIO aperta: se vai in un'altra app l'esportazione si ferma").font(.caption2).foregroundStyle(Color.muted)
                    }
                } else {
                    HStack(spacing: 12) {
                        GoldButton(title: "Salva in Foto") { run { url in await model.saveToPhotos(url, s) } }
                        Chip(title: "Condividi o salva in File") { run { url in shared = SharedFile(url: url) } }
                    }
                    .disabled(!fits).opacity(fits ? 1 : 0.4)
                }
                if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(Color.gold) }
                Text("Crea sempre un file nuovo, dagli originali. Il file non contiene la posizione delle riprese").font(.caption2).foregroundStyle(Color.muted)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.busy)
        .onAppear {
            if let old = try? JSONDecoder().decode(VideoExportSettings.self, from: stored) { s = old }
            s.fix(hdr: hdr, prores: level == .pro && VideoExporter.hasProRes)
            model.message = ""
        }
        .onChange(of: s) { _, new in stored = (try? JSONEncoder().encode(new)) ?? Data() }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
    }

    @ViewBuilder private var quality: some View {
        HStack {
            Text("Qualità").eyebrow()
            Spacer()
            Text(String(format: "%.0f Mbit/s", bits / 1_000_000)).font(.footnote.monospacedDigit()).foregroundStyle(Color.gold)
        }
        Slider(value: Binding(get: { s.quality }, set: {
            s.quality = $0
            s.megabits = nil
        }), in: 0...1).opacity(s.megabits == nil ? 1 : 0.4)
        if level == .pro {
            HStack {
                Text("Bitrate a mano (Mbit/s)").font(.footnote)
                TextField("automatico", value: $s.megabits, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).padding(10).background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
            }
            Text("Audio").eyebrow()
            row(VideoExportSettings.audioRates, { "\($0) kbit/s" }, s.audioKilobits) { s.audioKilobits = $0 }
        }
    }

    private var size: CGSize { model.exportSize(s) }
    private var clean: VideoExportSettings {
        var c = s
        c.fix(hdr: hdr, prores: level == .pro && VideoExporter.hasProRes)
        return c
    }
    private var bits: Double { clean.videoBits(width: Int(size.width), height: Int(size.height), fps: rate.value, hdr: hdr) }
    private var bytes: Int { clean.bytes(width: Int(size.width), height: Int(size.height), fps: rate.value, hdr: hdr, length: model.layout.length) }
    private var fits: Bool { VideoExportSettings.room(needed: bytes, free: VideoFiles.freeBytes) }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Int(size.width)) × \(Int(size.height)) · \(rate.rawValue) fps · \(Ticks.clock(model.layout.length))" + (hdr ? " · HDR" : "")).font(.footnote)
            Text("Spazio previsto: circa \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) · liberi \(ByteCountFormatter.string(fromByteCount: VideoFiles.freeBytes, countStyle: .file))")
                .font(.footnote).foregroundStyle(fits ? Color.muted : Color.amber)
            if !fits { Text("Non c'è abbastanza spazio: abbassa la qualità o libera il telefono").font(.caption2).foregroundStyle(Color.amber) }
        }
    }

    private var about: String {
        switch s.codec {
        case .hevc: return hdr ? "HEVC a 10 bit, con HDR" : "Il migliore equilibrio tra qualità e peso"
        case .h264: return "Si apre anche su apparecchi vecchi. Pesa di più"
        default: return "Per continuare il montaggio al computer. File molto grandi"
        }
    }

    private func run(_ after: @escaping (URL) async -> Void) {
        let ready = clean
        Task { if let url = await model.export(ready) { await after(url) } }
    }

    private func row<T: Hashable>(_ all: [T], _ name: @escaping (T) -> String, _ now: T, _ set: @escaping (T) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(all, id: \.self) { v in Chip(title: name(v), on: v == now) { set(v) } } }
        }
    }
}
