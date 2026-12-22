import SwiftUI

struct ExportSheet: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("studioExport") private var stored = Data()
    @State private var settings = ExportSettings()
    @State private var shared: SharedFile?
    private let sizes: [Int?] = [nil, 4096, 2048, 1080]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Esporta una copia").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                choice("Formato", ExportFormat.allCases, settings.format, { $0.rawValue }) { settings.format = $0 }
                Text(about).font(.caption2).foregroundStyle(Color.muted)
                if settings.format.hasQuality {
                    HStack {
                        Text("Qualità").eyebrow()
                        Spacer()
                        Text("\(Int((settings.quality * 100).rounded()))%").font(.footnote.monospacedDigit()).foregroundStyle(Color.gold)
                    }
                    Slider(value: $settings.quality, in: 0.5...1)
                }
                Text("Dimensioni · lato lungo").eyebrow()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sizes, id: \.self) { s in
                            Chip(title: s.map { "\($0) px" } ?? "Originali", on: settings.longSide == s) { settings.longSide = s }
                        }
                    }
                }
                HStack {
                    Text("Su misura").font(.footnote)
                    TextField("pixel", value: $settings.longSide, format: .number.grouping(.never))
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        .padding(10).background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
                }
                choice("Profilo colore", ExportSpace.allCases, settings.space, { $0.rawValue }) { settings.space = $0 }
                Toggle("Dati di scatto (EXIF e IPTC)", isOn: $settings.keepMetadata).font(.footnote)
                PrivacyChoice(hasLocation: model.hasLocation, keepMetadata: settings.keepMetadata,
                              keepLocation: $settings.keepLocation)
                if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(Color.gold) }
                HStack(spacing: 12) {
                    GoldButton(title: model.busy ? "Sviluppo…" : "Salva in Foto") {
                        run { url in await model.saveToPhotos(url) }
                    }
                    Chip(title: "Condividi o salva in File") { run { url in shared = SharedFile(url: url) } }
                }
                .disabled(model.busy)
                Text("Crea sempre un file nuovo, sviluppato dall'originale. L'originale non cambia").font(.caption2).foregroundStyle(Color.muted)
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
            if let old = try? JSONDecoder().decode(ExportSettings.self, from: stored) { settings = old }
            model.say("")
        }
        .onChange(of: settings) { _, new in stored = (try? JSONEncoder().encode(new)) ?? Data() }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
    }

    private var about: String {
        switch settings.format {
        case .jpeg: return "Si apre ovunque. 8 bit"
        case .heif: return "Più leggero, sfumature più fini (10 bit quando il telefono lo permette)"
        case .tiff: return "16 bit, senza perdite: per stampa o altri programmi. File molto grande"
        }
    }

    private func run(_ after: @escaping (URL) async -> Void) {
        Task { if let url = await model.export(settings) { await after(url) } }
    }

    private func choice<T: Hashable>(_ title: String, _ all: [T], _ value: T, _ name: @escaping (T) -> String,
                                     _ set: @escaping (T) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).eyebrow()
            HStack(spacing: 8) {
                ForEach(all, id: \.self) { item in Chip(title: name(item), on: value == item) { set(item) } }
            }
        }
    }
}

// Scelta esplicita: con o senza il luogo dello scatto. Di serie si toglie
struct PrivacyChoice: View {
    let hasLocation: Bool
    let keepMetadata: Bool
    @Binding var keepLocation: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Privacy · posizione").eyebrow()
            if !hasLocation {
                Text("Questa foto non contiene la posizione").font(.footnote).foregroundStyle(Color.muted)
            } else if !keepMetadata {
                Text("Senza dati di scatto la posizione non viene inclusa").font(.footnote).foregroundStyle(Color.muted)
            } else {
                HStack(spacing: 8) {
                    Chip(title: "Rimuovi posizione", on: !keepLocation) { keepLocation = false }
                    Chip(title: "Includi posizione", on: keepLocation) { keepLocation = true }
                }
                Text(keepLocation ? "Chi riceve la copia può vedere dove l'hai scattata"
                                  : "Tolte dalla copia coordinate e nomi dei luoghi. L'originale le conserva")
                    .font(.caption2).foregroundStyle(keepLocation ? Color.amber : Color.muted)
            }
        }
    }
}
