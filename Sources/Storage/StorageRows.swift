import SwiftUI

// Quanto occupa LUMIO, che cosa finisce nel backup dell'iPhone e che cosa si può liberare senza perdere nulla
struct StorageRows: View {
    private struct Sizes: Sendable {
        var studio = 0, video = 0, previews = 0, thumbs = 0, temporary = 0, waiting = 0
    }

    @State private var sizes: Sizes?
    @State private var idle: [StudioProject] = []       // progetti mai modificati
    @State private var askFree = false
    @State private var busy = false
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = sizes {
                row("Progetti dello Studio, con gli originali", s.studio)
                row("Montaggi video", s.video)
                if s.waiting > 0 { row("In attesa di Foto", s.waiting) }
                row("Copie ridotte", s.previews)
                row("Miniature", s.thumbs)
                if s.temporary > 0 { row("Esportazioni di passaggio", s.temporary) }
            } else {
                ProgressView().tint(Color.gold)
            }
            Chip(title: "Svuota le miniature") {
                ShotStore.clearThumbnails()
                measure()
            }
            if !idle.isEmpty {
                Chip(title: busy ? "Controllo gli originali…" : "Libera i progetti mai modificati (\(InfoFormat.size(idleBytes)))") { askFree = true }.disabled(busy)
            }
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.gold) }
            Text("Nel backup dell'iPhone entrano progetti, montaggi, preset, archivio della Libreria e scatti in attesa. Restano fuori copie ridotte, miniature ed esportazioni: si rifanno da sole. Le foto in Foto seguono il backup di Foto")
                .font(.caption2).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { measure() }
        .confirmationDialog("Liberare i progetti mai modificati?", isPresented: $askFree, titleVisibility: .visible) {
            Button("Controlla e libera", role: .destructive) { free() }
        } message: {
            Text("Contengono solo una copia della foto. LUMIO ne toglie una soltanto dopo aver verificato, byte per byte, che lo stesso originale è in Foto su questo iPhone. Gli altri restano")
        }
    }

    private var idleBytes: Int { idle.reduce(0) { $0 + $1.bytes } }

    private func row(_ title: String, _ bytes: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(bytes == 0 ? "–" : InfoFormat.size(bytes)).monospacedDigit().foregroundStyle(Color.muted)
        }
        .font(.footnote)
    }

    private func measure() {
        Task {
            let (made, untouched) = await Task.detached(priority: .utility) { () -> (Sizes, [StudioProject]) in
                var s = Sizes()
                s.studio = AppFolders.bytes(StudioModel.store.folder)
                s.video = AppFolders.bytes(VideoFiles.store.folder)
                s.previews = AppFolders.bytes(ShotStore.folder)
                s.thumbs = AppFolders.bytes(ShotStore.thumbs)
                s.waiting = AppFolders.bytes(PhotoVault.shared.folder)
                s.temporary = TempFiles.Kind.allCases.reduce(0) { $0 + AppFolders.bytes(TempFiles.shared.root.appendingPathComponent($1.rawValue)) }
                return (s, StudioModel.store.untouched())
            }.value
            sizes = made
            idle = untouched
        }
    }

    private func free() {
        busy = true
        note = ""
        let list = idle
        Task {
            var freed = 0, kept = 0
            for p in list {
                if await Self.release(p) { freed += p.bytes } else { kept += 1 }
            }
            busy = false
            note = (freed > 0 ? "Liberati \(InfoFormat.size(freed))" : "Nulla da liberare")
                + (kept > 0 ? ". \(kept) tenuti: l'originale non è in Foto su questo iPhone" : "")
            measure()
        }
    }

    // Toglie la copia solo se in Foto c'è lo stesso identico file
    private static func release(_ p: StudioProject) async -> Bool {
        let assets = Library.store.all.filter { $0.project == p.id }.compactMap(\.asset)
        for id in assets {
            guard let data = await PhotoOriginals.loadIfAllowed(assetID: id, network: false) else { continue }
            let done = await Task.detached { () -> Bool in
                // riletto adesso: nel frattempo potrebbe essere stato modificato
                guard data.count == p.bytes, Fingerprint.of(data) == p.fingerprint, let now = StudioModel.store.load(p.id),
                      !now.isEdited, (now.versions ?? []).isEmpty else { return false }
                StudioModel.store.delete(p)
                Library.forget(project: p.id)
                return true
            }.value
            if done { return true }
        }
        return false
    }
}
