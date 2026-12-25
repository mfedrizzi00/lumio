import SwiftUI
import UniformTypeIdentifiers

// «Gara»: scegli la cartella, avvia, condividi il risultato
struct GaraView: View {
    @StateObject private var runner = GaraRunner()
    @State private var picking = false
    @State private var report: SharedFiles?
    @State private var saved = GaraRunner.saved
    @State private var opening = false
    @State private var problem = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 14) {
            ScreenHeader(title: "Gara", onBack: leave) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    explanation
                    state
                    if runner.stage == .ready, let f = runner.finale, f.photos + f.missing > 0 { finale(f) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
                .padding(.horizontal, 16)
            }
            buttons.padding(.horizontal, 16).padding(.bottom, 12)
        }
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { runner.open(url) }
        }
        .sheet(item: $report) { ShareFiles(urls: $0.urls) }
        .confirmationDialog("Aprire le foto sigillate?", isPresented: $opening, titleVisibility: .visible) {
            Button("Apri e corri la finale") { runner.startFinal() }
            Button("Non ancora", role: .cancel) {}
        } message: { Text("Si fa una volta sola: dopo, queste foto non possono più dare un giudizio imparziale.") }
        .onDisappear { runner.leave() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { runner.stop("Interrotta: LUMIO è andata in secondo piano.") } }
        .onChange(of: runner.stage) { _, _ in saved = GaraRunner.saved }
    }

    private func leave() {
        runner.leave()
        dismiss()
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Chi riconosce meglio, sulle tue foto").font(.system(size: 18))
            Text("Scegli la cartella con le foto, il file lumio-annotazioni.json e la cartella Modelli. LUMIO guarda tutto qui, sul telefono: non copia le foto e non le invia. Il risultato contiene solo nomi di file e numeri.")
                .font(.system(size: 13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var state: some View {
        switch runner.stage {
        case .empty: EmptyView()
        case .opening:
            HStack(spacing: 10) {
                ProgressView().tint(.amber)
                Text("Leggo la cartella…").font(.system(size: 14))
            }
        case .ready, .done:
            VStack(alignment: .leading, spacing: 6) {
                if runner.stage == .done { Text("Prova finita").eyebrow(.gold) }
                ForEach(runner.facts, id: \.self) { Text($0).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true) }
                if runner.stage == .ready { choice.padding(.top, 10) }
            }
        case .running:
            VStack(alignment: .leading, spacing: 10) {
                Text(runner.step).font(.system(size: 14)).monospacedDigit()
                ProgressView(value: min(1, max(0, runner.progress))).tint(.amber)
                Text("Lascia LUMIO aperta. Lo schermo resta acceso da solo.").font(.system(size: 12)).foregroundStyle(Color.muted)
            }
        case .failed(let why): Text(why).font(.system(size: 14)).foregroundStyle(Color.amber).fixedSize(horizontal: false, vertical: true)
        }
        if !problem.isEmpty { Text(problem).font(.system(size: 13)).foregroundStyle(Color.amber) }
    }

    // Uno per volta va benissimo: i risultati si aggiungono allo stesso file
    private var choice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chi corre").eyebrow()
            ForEach(runner.contenders) { c in
                let on = runner.chosen.contains(c.name)
                Button {
                    Haptics.tap()
                    if on { runner.chosen.remove(c.name) } else { runner.chosen.insert(c.name) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.gold : Color.muted)
                        Text(c.name).font(.system(size: 15))
                        Spacer()
                        if runner.done.contains(c.name) { Text("già provato").font(.system(size: 12)).foregroundStyle(Color.muted) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func finale(_ f: GaraRunner.Finale) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("La finale").eyebrow(.gold)
            Text("\(f.photos + f.missing) foto sigillate, mai guardate finora. Corrono \(GaraList.finalists.joined(separator: ", ")) e Apple Vision.")
                .font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            if f.missing > 0 { note("Mancano \(f.missing) foto sigillate in questa cartella: serve quella completa.") }
            if !f.absent.isEmpty { note("Manca nella cartella Modelli: \(f.absent.joined(separator: ", ")).") }
            if let day = f.opened { note(f.left.isEmpty ? "Già fatta. Sigillo aperto il \(day.prefix(10))." : "Sigillo aperto il \(day.prefix(10)). Restano: \(f.left.map(\.name).joined(separator: ", ")).") }
            HStack(spacing: 10) {
                if f.ready, !f.left.isEmpty { GoldButton(title: f.opened == nil ? "Apri la finale" : "Finisci la finale") { if f.opened == nil { opening = true } else { runner.startFinal() } } }
                if GaraRunner.finalSaved { Chip(title: "Condividi la finale") { share(GaraRunner.finalFile) } }
            }
        }
        .padding(.top, 10)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Color.amber).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 10) {
            if runner.stage == .running {
                Chip(title: "STOP", on: true) { runner.stop() }
            } else {
                if runner.stage == .ready, !runner.chosen.isEmpty { GoldButton(title: "Avvia") { runner.start() } }
                if runner.stage != .ready, runner.stage != .opening, runner.canGoAgain { GoldButton(title: "Continua la gara") { runner.again() } }
                Chip(title: runner.stage == .empty ? "Scegli la cartella" : "Altra cartella") { picking = true }
                if saved { Chip(title: "Condividi") { share(GaraRunner.file) } }
            }
        }
    }

    private func share(_ file: URL) {
        do {
            let copy = try TempFiles.shared.folder(.share).appendingPathComponent(file.lastPathComponent)
            try FileManager.default.copyItem(at: file, to: copy)
            problem = ""
            report = SharedFiles(urls: [copy])
        } catch { problem = "Risultato non condiviso: \(error.localizedDescription)" }
    }
}
