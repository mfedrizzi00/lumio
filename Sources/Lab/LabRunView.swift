import AVFoundation
import SwiftUI

// Una prova: prima la scheda con le sei risposte, poi l'esecuzione, poi il risultato
struct LabRunView: View {
    let test: LabTest
    @StateObject private var runner = LabRunner()
    @State private var category = LabCategory.people
    @State private var endurance = LabRunner.Endurance.camera
    @State private var lens = Lens.wide
    @State private var tally: [LabCategory: Int] = [:]
    @State private var found: LabFound?
    @State private var chosen: LabChosen?
    @State private var named: LabNamed?
    @State private var result = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: "\(test.id). \(test.title)", onBack: leave) { EmptyView() }
            switch runner.stage {
            case .idle: sheet
            case .running: if test.id == 5 { recognition } else { running }
            case .asking: question
            case .done: finished("Prova finita")
            case .failed(let why): finished(why)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
        .onAppear(perform: count)
        .onDisappear { runner.stop() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { runner.stop("app in secondo piano") } }
        .onChange(of: runner.stage) { _, stage in if stage == .done { summary() } }
    }

    private func leave() {
        runner.stop()
        dismiss()
    }

    // MARK: la scheda

    private var sheet: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(test.card, id: \.0) { title, text in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).eyebrow(.gold)
                            Text(text).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if test.id == 6 {
                        HStack(spacing: 10) { ForEach(LabRunner.Endurance.allCases, id: \.self) { k in Chip(title: k.rawValue, on: endurance == k) { endurance = k } } }
                    }
                    if !runner.note.isEmpty { Text("Interrotta: \(runner.note)").font(.system(size: 13)).foregroundStyle(Color.amber) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
            }
            big("Avvia") { runner.start(test, endurance: endurance) }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    // MARK: in corso

    @ViewBuilder private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.medium).fill(Color.graphite)
            if let session = runner.session {
                CameraPreview(session: session, onTap: { _, _ in }, onPinch: { _, _ in }).id(ObjectIdentifier(session))
            } else {
                Text("Fotocamera spenta: il telefono sta calcolando").font(.system(size: 13)).foregroundStyle(Color.muted)
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Radius.medium))
    }

    private var running: some View {
        VStack(spacing: 14) {
            picture
            Text(runner.step).font(.system(size: 14)).monospacedDigit()
            ProgressView(value: min(1, max(0, runner.progress))).tint(.amber)
            Spacer(minLength: 0)
            big("STOP", color: .amber) { runner.stop() }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    // MARK: il suono

    private var question: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("Alla fine ho fatto due scatti.\nQuanti suoni di scatto hai sentito?").font(.system(size: 18, weight: .light)).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Chip(title: "Nessuno") { runner.heard(0) }
                Chip(title: "Uno") { runner.heard(1) }
                Chip(title: "Due") { runner.heard(2) }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    // MARK: riconoscimento

    private var recognition: some View {
        VStack(spacing: 12) {
            if let seen = runner.seen { LabSeenView(seen: seen) } else { picture }
            if runner.seen != nil { answers } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LabCategory.allCases, id: \.self) { c in
                            Chip(title: "\(c.rawValue) \(tally[c] ?? 0)/\(LabCategory.wanted)", on: category == c) { category = c }
                        }
                    }
                }
                Text(category.hint).font(.system(size: 13)).foregroundStyle(Color.muted)
                HStack(spacing: 8) {
                    ForEach([Lens.ultra, .wide, .tele], id: \.self) { l in
                        Chip(title: l == .ultra ? "0,5×" : l == .wide ? "1×" : "Tele", on: lens == l) {
                            lens = l
                            runner.switchLens(l)
                        }
                    }
                }
                Spacer(minLength: 0)
                big(runner.looking ? "Guardo…" : "Prova") { runner.look() }.disabled(runner.looking || runner.session == nil)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            ask("Il soggetto giusto è dentro un riquadro?", LabFound.allCases, found) { found = $0 }
            ask("È quello arancione?", LabChosen.allCases, chosen) { chosen = $0 }
            if let name = runner.seen?.name {
                ask("Il nome «\(name)» è giusto?", [LabNamed.right, .wrong], named) { named = $0 }
            } else {
                Text("LUMIO non ha dato nessun nome").font(.system(size: 13)).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Chip(title: "Scarta") { reset(); runner.discard() }
                big("Registra", action: record).disabled(!ready).opacity(ready ? 1 : 0.4)
            }
        }
    }

    private var ready: Bool { found != nil && chosen != nil && (named != nil || runner.seen?.name == nil) }

    private func record() {
        guard let found, let chosen else { return }
        runner.answer(LabTrial(category: category, found: found, chosen: chosen, named: named ?? .none), lens: lens)
        tally[category, default: 0] += 1
        reset()
    }

    private func reset() {
        found = nil
        chosen = nil
        named = nil
    }

    private func ask<T: RawRepresentable & Hashable>(_ text: String, _ all: [T], _ now: T?, _ pick: @escaping (T) -> Void) -> some View where T.RawValue == String {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.system(size: 14))
            HStack(spacing: 8) { ForEach(all, id: \.self) { a in Chip(title: a.rawValue, on: now == a) { pick(a) } } }
        }
    }

    private func count() {
        guard test.id == 5 else { return }
        tally = LabLog.shared.all().compactMap { LabTrial($0) }.reduce(into: [:]) { $0[$1.category, default: 0] += 1 }
    }

    // MARK: fine

    private func finished(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 20, weight: .light))
            ScrollView {
                Text(result.isEmpty ? "Il motivo è nel rapporto. Puoi riprovare." : result)
                    .font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            big("Chiudi") { dismiss() }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func summary() { result = LabReport.section(test, LabLog.shared.all()).joined(separator: "\n") }

    private func big(_ title: String, color: Color = .gold, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(color, in: RoundedRectangle(cornerRadius: Radius.medium))
        }
        .buttonStyle(PressStyle())
    }
}

// Il fotogramma analizzato con i riquadri: champagne ciò che ha trovato, arancione ciò che sceglierebbe
struct LabSeenView: View {
    let seen: LabSeen

    var body: some View {
        Image(decorative: seen.image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ForEach(Array(seen.elements.enumerated()), id: \.offset) { _, e in frame(e.box, in: geo.size, .gold, 1.5) }
                    if let c = seen.chosen { frame(c, in: geo.size, .amber, 3) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.medium))
            .frame(maxHeight: 380)
            .accessibilityLabel("Trovati \(seen.elements.count) elementi")
    }

    private func frame(_ b: Box, in size: CGSize, _ color: Color, _ line: CGFloat) -> some View {
        Rectangle().strokeBorder(color, lineWidth: line)
            .frame(width: max(2, b.width * size.width), height: max(2, b.height * size.height))
            .position(x: b.midX * size.width, y: b.midY * size.height)
    }
}
