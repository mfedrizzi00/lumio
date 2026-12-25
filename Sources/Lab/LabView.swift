import AVFoundation
import SwiftUI

// «Misure»: l'elenco delle prove, l'interruttore e il rapporto
struct LabView: View {
    let onBack: () -> Void
    @AppStorage("misure") private var on = false
    @State private var open: LabTest?
    @State private var done: Set<Int> = []
    @State private var report: SharedFiles?
    @State private var reading: LabText?
    @State private var erasing = false
    @State private var race = false
    @State private var problem = ""

    var body: some View {
        VStack(spacing: 14) {
            ScreenHeader(title: "Misure", onBack: onBack) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $on) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Registra le misure").font(.system(size: 16))
                            Text("Solo su questo iPhone. Spento, non registra nulla.").font(.system(size: 12)).foregroundStyle(Color.muted)
                        }
                    }
                    .tint(.amber)
                    .padding(18)
                    .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
                    ForEach(LabTest.all) { row($0) }
                    results
                    raceRow
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
        }
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
        .onAppear {
            LabLog.shared.enabled = on
            refresh()
        }
        .onChange(of: on) { _, new in LabLog.shared.enabled = new }
        .fullScreenCover(item: $open, onDismiss: refresh) { LabRunView(test: $0) }
        .fullScreenCover(isPresented: $race) { GaraView() }
        .sheet(item: $report) { ShareFiles(urls: $0.urls) }
        .sheet(item: $reading) { LabTextView(text: $0.text) }
        .confirmationDialog("Cancellare tutte le misure?", isPresented: $erasing, titleVisibility: .visible) {
            Button("Cancella", role: .destructive) {
                LabLog.shared.clear()
                refresh()
            }
        }
    }

    private func row(_ test: LabTest) -> some View {
        Button {
            Haptics.tap()
            open = test
        } label: {
            HStack(spacing: 14) {
                Text("\(test.id)").font(.system(size: 20, weight: .light)).foregroundStyle(Color.gold).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(test.title).font(.system(size: 16))
                    Text(done.contains(test.id) ? "Fatta" : "Circa \(test.minutes) minuti").font(.system(size: 12)).foregroundStyle(done.contains(test.id) ? Color.gold : Color.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 18).frame(minHeight: 64)
            .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!on)
        .opacity(on ? 1 : 0.4)
    }

    // la gara lavora solo quando la avvii e salva solo il suo risultato: non dipende dall'interruttore
    private var raceRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Gara").eyebrow()
            Button {
                Haptics.tap()
                race = true
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Riconoscimento sulle tue foto").font(.system(size: 16))
                        Text("Apple Vision e i modelli AI da confrontare").font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Color.muted)
                }
                .padding(.horizontal, 18).frame(minHeight: 64)
                .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.top, 10)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rapporto").eyebrow()
            HStack(spacing: 10) {
                GoldButton(title: "Condividi") { share() }
                Chip(title: "Leggi") { reading = LabText(text: Self.text()) }
                Chip(title: "Cancella") { erasing = true }
            }
            .disabled(done.isEmpty)
            .opacity(done.isEmpty ? 0.4 : 1)
            Text(problem.isEmpty ? "Contiene numeri e risposte, nessuna foto e nessuna posizione." : problem)
                .font(.system(size: 12)).foregroundStyle(problem.isEmpty ? Color.muted : Color.amber)
        }
        .padding(.top, 10)
    }

    private func refresh() {
        done = Set(LabLog.shared.all().map { $0.test })
        problem = LabLog.shared.full ? "Archivio pieno: condividi il rapporto, poi cancella le misure." : ""
    }

    static func text() -> String {
        let when = DateFormatter()
        when.locale = Locale(identifier: "it_IT")
        when.dateStyle = .long
        when.timeStyle = .short
        return LabReport.full(LabLog.shared.all(), device: LabProbe.model, system: LabProbe.version, app: LabProbe.app, made: when.string(from: Date()))
    }

    // il rapporto da leggere e i valori grezzi. Li mandi tu a chi vuoi: LUMIO non invia niente
    private func share() {
        do {
            let folder = try TempFiles.shared.folder(.share), text = folder.appendingPathComponent("lumio-misure.txt"), raw = folder.appendingPathComponent("lumio-misure.jsonl")
            try Self.text().write(to: text, atomically: true, encoding: .utf8)
            _ = LabLog.shared.all()             // aspetta le ultime scritture
            try FileManager.default.copyItem(at: LabLog.shared.file, to: raw)
            report = SharedFiles(urls: [text, raw])
        } catch { problem = "Rapporto non creato: \(error.localizedDescription)" }
    }
}

struct LabText: Identifiable {
    let id = UUID()
    let text: String
}

struct LabTextView: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
    }
}
