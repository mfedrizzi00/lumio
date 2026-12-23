import AVFoundation
import SwiftUI

enum AVPermission {
    static func camera() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    @MainActor static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

// Scatto automatico LUMIO: si inquadra, si preme una volta, la sequenza la fa l'app
struct AutoCaptureView: View {
    @Binding var kind: FusionKind
    @ObservedObject var model: AutoCaptureModel
    let done: (SequenceResult, WorkSession) -> Void
    @State private var touch: UnitPoint?

    var body: some View {
        VStack(spacing: 12) {
            finder
            if model.running {
                progress
            } else {
                ScrollView { options.padding(.horizontal, 16) }
                VStack(spacing: 8) {
                    GoldButton(title: "Analizza e scatta") {
                        touch = nil
                        model.start(kind, done: done)
                    }
                    .disabled(!canStart).opacity(canStart ? 1 : 0.35)
                    Text("Tieni il telefono fermo, meglio se appoggiato. In Foto andrà solo la foto finale")
                        .font(.caption2).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16).padding(.bottom, 10)
            }
        }
    }

    private var canStart: Bool { model.ready && model.available(kind) }

    // MARK: mirino

    private var finder: some View {
        CameraPreview(session: model.camera.session, onTap: { point, place in
            guard model.ready, !model.running else { return }
            Haptics.tick()
            touch = place
            model.tap(point)
        }, onPinch: { _, _ in })
        .aspectRatio(3.0 / 4, contentMode: .fit)
        .overlay {
            GeometryReader { geo in
                if let touch {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.gold, lineWidth: 1).frame(width: 64, height: 64)
                        .position(x: touch.x * geo.size.width, y: touch.y * geo.size.height)
                }
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) { steady.padding(10) }
        .overlay { if !model.ready && model.message.isEmpty { ProgressView().tint(Color.gold) } }
        .clipShape(RoundedRectangle(cornerRadius: Radius.medium))
        .padding(.horizontal, 16)
    }

    private var steady: some View {
        HStack(spacing: 6) {
            Circle().fill(model.steadiness == .moving ? Color.amber : Color.gold).frame(width: 7, height: 7)
            Text(model.steadiness.rawValue).font(.system(size: 12))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(0.55), in: Capsule())
        .accessibilityLabel("Stabilità: " + model.steadiness.rawValue)
    }

    // MARK: durante la sequenza

    private var progress: some View {
        let s = model.status
        return VStack(spacing: 14) {
            Text(s.step.isEmpty ? "Preparo la fotocamera…" : s.step).font(.system(size: 18, weight: .light))
            if s.total > 0 {
                ProgressView(value: Double(min(s.done, s.total)), total: Double(s.total)).tint(Color.gold).frame(maxWidth: 280)
                Text("\(s.done) di \(s.total)").font(.system(size: 15).monospacedDigit()).foregroundStyle(Color.gold)
            } else {
                ProgressView().tint(Color.gold)
            }
            HStack(spacing: 24) {
                fact("Fuoco", s.focus.isEmpty ? "—" : s.focus)
                fact("Telefono", model.steadiness.rawValue)
            }
            Spacer(minLength: 0)
            Button("Annulla") { model.cancel() }.foregroundStyle(Color.gold).frame(minWidth: 120, minHeight: 44)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8).padding(.bottom, 10)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(title).eyebrow()
            Text(value).font(.footnote.monospacedDigit())
        }
        .frame(minWidth: 110)
    }

    // MARK: scelte

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(Color.amber) }
            row { ForEach(FusionKind.allCases, id: \.self) { k in Chip(title: k.rawValue, on: kind == k) { kind = k } } }
            let note = model.limitNote(kind)
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.amber) }
            Text("Obiettivo").eyebrow()
            row {
                ForEach(model.lenses, id: \.self) { l in
                    Chip(title: l.rawValue, on: model.lens == l) {
                        touch = nil
                        Task { await model.open(l) }
                    }
                }
            }
            if kind == .focus { focusOptions } else { hdrOptions }
            if model.formats.count > 1 {
                Text("Formato degli scatti").eyebrow()
                row { ForEach(model.formats, id: \.self) { f in Chip(title: f.rawValue, on: model.format == f) { model.format = f } } }
            }
        }
        .padding(.bottom, 6)
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content() } }
    }

    @ViewBuilder private var focusOptions: some View {
        // senza posizioni precise non c'è niente da scegliere
        if model.limits.exactFocus {
            row {
                Chip(title: "Automatico", on: !model.focus.manual) { model.focus.manual = false }
                Chip(title: "Manuale", on: model.focus.manual) { model.focus.manual = true }
            }
            if model.focus.manual {
                slider("Da", $model.focus.near)
                slider("A", $model.focus.far)
                Text("Muovi i cursori: il mirino mostra quel punto di fuoco. 0 è vicino, 100 è lontano").font(.caption2).foregroundStyle(Color.muted)
            } else {
                Text("Profondità nitida").eyebrow()
                row { ForEach(FocusSettings.Depth.allCases, id: \.self) { d in Chip(title: d.rawValue, on: model.focus.depth == d) { model.focus.depth = d } } }
                if model.focus.depth != .all {
                    Text("Attorno al punto a fuoco: tocca il soggetto nel mirino").font(.caption2).foregroundStyle(Color.muted)
                }
            }
            Text("Scatti").eyebrow()
            row {
                if !model.focus.manual { Chip(title: "Decide LUMIO", on: model.focus.count == nil) { model.focus.count = nil } }
                ForEach([5, 8, 12, 16, 20], id: \.self) { n in
                    Chip(title: "\(n)", on: (model.focus.count ?? (model.focus.manual ? 8 : 0)) == n) { model.focus.count = n }
                }
            }
            .onChange(of: model.focus.manual) { _, on in if on && model.focus.count == nil { model.focus.count = 8 } }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.footnote).frame(width: 24, alignment: .leading)
            Slider(value: value, in: 0...1).onChange(of: value.wrappedValue) { _, v in model.show(focus: v) }
            Text("\(Int((value.wrappedValue * 100).rounded()))").font(.footnote.monospacedDigit()).foregroundStyle(Color.gold).frame(width: 32, alignment: .trailing)
        }
    }

    @ViewBuilder private var hdrOptions: some View {
        // senza tempi manuali la sequenza è quella fissa di iOS
        if model.limits.customExposure {
            row {
                Chip(title: "Automatico", on: !model.hdr.manual) { model.hdr.manual = false }
                Chip(title: "Manuale", on: model.hdr.manual) { model.hdr.manual = true }
            }
            if model.hdr.manual {
                Text("Scatti").eyebrow()
                row { ForEach([3, 5, 7], id: \.self) { n in Chip(title: "\(n)", on: model.hdr.count == n) { model.hdr.count = n } } }
                Text("Distanza").eyebrow()
                row { ForEach([1.0, 1.5, 2.0], id: \.self) { v in Chip(title: String(format: "%.1f EV", v), on: model.hdr.step == v) { model.hdr.step = v } } }
            } else {
                Text("LUMIO misura luci e ombre e decide quanti scatti servono").font(.caption2).foregroundStyle(Color.muted)
            }
        }
    }
}
