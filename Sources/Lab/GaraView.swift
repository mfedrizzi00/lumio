import SwiftUI
import UniformTypeIdentifiers

// «Gara»: scegli la cartella, avvia, condividi il risultato
struct GaraView: View {
    @StateObject private var runner = GaraRunner()
    @State private var picking = false
    @State private var report: SharedFiles?
    @State private var saved = GaraRunner.saved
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
            Text("Apple Vision sulle tue foto").font(.system(size: 18))
            Text("Scegli la cartella con le foto e il file lumio-annotazioni.json. LUMIO le guarda qui, sul telefono: non le copia e non le invia. Il risultato contiene solo nomi di file e numeri.")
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
                ForEach(runner.facts, id: \.self) { Text($0).font(.system(size: 14)) }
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

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 10) {
            if runner.stage == .running {
                Chip(title: "STOP", on: true) { runner.stop() }
            } else {
                if runner.stage == .ready { GoldButton(title: "Avvia") { runner.start() } }
                Chip(title: runner.stage == .empty ? "Scegli la cartella" : "Altra cartella") { picking = true }
                if saved { Chip(title: "Condividi l'ultimo risultato") { share() } }
            }
        }
    }

    private func share() {
        do {
            let copy = try TempFiles.shared.folder(.share).appendingPathComponent("lumio-gara.json")
            try FileManager.default.copyItem(at: GaraRunner.file, to: copy)
            problem = ""
            report = SharedFiles(urls: [copy])
        } catch { problem = "Risultato non condiviso: \(error.localizedDescription)" }
    }
}
