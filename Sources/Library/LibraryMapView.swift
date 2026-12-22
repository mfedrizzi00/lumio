import CoreLocation
import MapKit
import SwiftUI

// Dove sono state scattate le foto. Le coordinate si leggono e si raggruppano sul telefono.
// La cartografia è di Apple: si apre solo dopo averlo detto
struct LibraryMapView: View {
    @ObservedObject var model: LibraryModel
    let onOpen: (String, [String]) -> Void
    @AppStorage("mapAccepted") private var accepted = false
    @ObservedObject private var locator = Locator.shared
    @State private var camera = MapCameraPosition.automatic
    @State private var box: GeoBox?
    @State private var clusters: [MapCluster] = []
    @State private var places: [MapCluster] = []
    @State private var group: MapCluster?
    @State private var text = ""
    @State private var note = ""
    @State private var searching = false
    @State private var placed = false

    var body: some View {
        if !accepted {
            intro
        } else if model.points.isEmpty {
            VStack(spacing: 0) {
                EmptyState(symbol: "mappin.slash", text: "Nessuna foto con la posizione" + (model.query.isEmpty ? "" : " in questa ricerca")
                           + ".\nLe foto senza coordinate non vengono messe a caso")
                if !model.query.isEmpty { Chip(title: "Mostra tutte") { model.query = LibraryQuery() }.padding(.bottom, 12) }
                if !locator.enabled { GoldButton(title: "Scrivi il luogo nelle nuove foto") { locator.set(true) }.padding(.bottom, 40) }
            }
        } else {
            map
        }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "map").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(Color.gold)
            Text("Mappa delle foto").font(.system(size: 22, weight: .light))
            Text("Le coordinate delle tue foto restano sul telefono.\n\nIl disegno della mappa arriva dai server di Apple, che ricevono la zona che stai guardando. Se cerchi una località, ricevono il testo che scrivi.")
                .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.horizontal, 32)
            GoldButton(title: "Apri la mappa") { accepted = true }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var map: some View {
        Map(position: $camera) {
            ForEach(clusters) { c in
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude), anchor: .bottom) {
                    Button {
                        Haptics.tap()
                        if c.items.count == 1 { onOpen(c.id, [c.id]) } else { group = c }
                    } label: { PhotoPin(cluster: c) }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { change in
            let r = change.region
            func wrap(_ v: Double) -> Double { v > 180 ? v - 360 : v < -180 ? v + 360 : v }
            let wide = r.span.longitudeDelta >= 350
            box = GeoBox(south: r.center.latitude - r.span.latitudeDelta * 0.6, west: wide ? -180 : wrap(r.center.longitude - r.span.longitudeDelta * 0.6),
                         north: r.center.latitude + r.span.latitudeDelta * 0.6, east: wide ? 180 : wrap(r.center.longitude + r.span.longitudeDelta * 0.6))
            Task { await regroup() }
        }
        .overlay(alignment: .top) { searchBar }
        .overlay(alignment: .bottom) { placeStrip }
        .task(id: model.points) {
            places = await Task.detached { [points = model.points] in PhotoMap.places(points) }.value
            // la prima volta si inquadra tutto; poi comanda l'utente
            if !placed, let f = PhotoMap.frame(model.points) {
                placed = true
                show(f)
            }
            await regroup()
        }
        .sheet(item: $group) { c in
            GroupSheet(model: model, cluster: c) { id in
                group = nil
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    onOpen(id, c.items)
                }
            }
        }
    }

    private func regroup() async {
        guard let box else { return }
        let points = model.points
        let new = await Task.detached(priority: .userInitiated) { PhotoMap.clusters(points, in: box, level: PhotoMap.level(box)) }.value
        // al massimo 80 miniature insieme: le altre compaiono ingrandendo
        if self.box == box { clusters = Array(new.prefix(80)) }
    }

    private func show(_ b: GeoBox) {
        withAnimation(.lumio) {
            camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (b.south + b.north) / 2, longitude: (b.west + b.east) / 2),
                                                span: MKCoordinateSpan(latitudeDelta: max(b.north - b.south, 0.002), longitudeDelta: max(b.east - b.west, 0.002))))
        }
    }

    // MARK: ricerca di una località

    private var searchBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Color.muted)
                TextField("Cerca una località", text: $text).submitLabel(.search).autocorrectionDisabled().onSubmit { Task { await find() } }
                if searching { ProgressView().tint(Color.gold) }
                if model.query.area != nil {
                    Button("Togli zona") {
                        model.query.area = nil
                        model.query.areaName = nil
                        note = ""
                    }
                    .font(.footnote).foregroundStyle(Color.gold)
                }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .glass(cornerRadius: 22)
            if !note.isEmpty { Text(note).font(.caption2).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.7), in: Capsule()) }
        }
        .padding(12)
    }

    // Prima i nomi già scritti nelle foto, sul telefono; poi, se servono, le mappe di Apple con il solo testo
    private func find() async {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !searching else { return }
        searching = true
        defer { searching = false }
        let word = LibrarySearch.fold(wanted)
        let known = await Task.detached { Library.store.all.filter { $0.place.map { LibrarySearch.fold($0).contains(word) } ?? false }.compactMap(MapPoint.init) }.value
        if let f = PhotoMap.frame(known) {
            note = "\(known.count) foto con questo nome"
            return show(f)
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = wanted
        guard let answer = try? await MKLocalSearch(request: request).start(), let first = answer.mapItems.first else {
            note = "Località non trovata"
            return
        }
        // il riquadro del primo risultato: gli altri possono stare dall'altra parte del mondo
        let r = (first.placemark.region as? CLCircularRegion).map { MKCoordinateRegion(center: $0.center, latitudinalMeters: max($0.radius * 2, 1500), longitudinalMeters: max($0.radius * 2, 1500)) }
            ?? MKCoordinateRegion(center: first.placemark.coordinate, latitudinalMeters: 5000, longitudinalMeters: 5000)
        let area = GeoBox(south: r.center.latitude - r.span.latitudeDelta / 2, west: r.center.longitude - r.span.longitudeDelta / 2,
                          north: r.center.latitude + r.span.latitudeDelta / 2, east: r.center.longitude + r.span.longitudeDelta / 2)
        show(area)
        let name = first.name ?? wanted
        let inside = model.points.filter { area.contains($0.latitude, $0.longitude) }.count
        note = inside == 0 ? "\(name): nessuna tua foto qui" : "\(name): \(inside) foto"
        if inside > 0 {
            model.query.area = area
            model.query.areaName = name
        }
    }

    // MARK: posti

    private var placeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(places.prefix(40)) { p in
                    Button {
                        Haptics.tap()
                        show(GeoBox(south: p.latitude - 0.006, west: p.longitude - 0.006, north: p.latitude + 0.006, east: p.longitude + 0.006))
                    } label: { PlaceChip(cluster: p) }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 10)
    }
}

private struct PlaceChip: View {
    let cluster: MapCluster
    var body: some View {
        // il nome c'è solo se l'ha dato l'utente o se è scritto nella foto
        let name = cluster.items.lazy.compactMap { Library.store.record($0)?.place }.first
        HStack(spacing: 8) {
            Text(name ?? String(format: "%.3f, %.3f", cluster.latitude, cluster.longitude)).font(.system(size: 12))
            Text("\(cluster.items.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.gold)
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(.black.opacity(0.7), in: Capsule())
    }
}

private struct PhotoPin: View {
    let cluster: MapCluster
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 3) {
            Color.graphite.frame(width: 56, height: 56)
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.gold, lineWidth: 1.5))
                .overlay(alignment: .topTrailing) {
                    if cluster.items.count > 1 {
                        Text("\(cluster.items.count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.gold, in: Capsule()).offset(x: 8, y: -8)
                    }
                }
            Text(ExifDate.text(cluster.newest).prefix(10)).font(.system(size: 9)).foregroundStyle(.white)
                .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.65), in: Capsule())
        }
        .task(id: cluster.id) { if let r = Library.store.record(cluster.id) { image = await ShotStore.thumbnail(r) } }
        .accessibilityLabel("\(cluster.items.count) foto, \(ExifDate.text(cluster.newest))")
    }
}

// Le foto di un punto, con le date
private struct GroupSheet: View {
    @ObservedObject var model: LibraryModel
    let cluster: MapCluster
    let onOpen: (String) -> Void
    @State private var naming = false
    @State private var name = ""
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        let records = cluster.items.compactMap { Library.store.record($0) }
        ScrollView {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(records.lazy.compactMap(\.place).first ?? "\(records.count) foto").font(.system(size: 18, weight: .light))
                    Text("\(ExifDate.text(cluster.oldest).prefix(10)) – \(ExifDate.text(cluster.newest).prefix(10))").font(.caption2).foregroundStyle(Color.muted)
                }
                Spacer()
                Chip(title: "Dai un nome") {
                    name = records.lazy.compactMap(\.place).first ?? ""
                    naming = true
                }
            }
            .padding(16)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(records) { r in
                    RecordCell(record: r).contentShape(Rectangle()).onTapGesture { onOpen(r.id) }
                }
            }
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .alert("Nome del luogo", isPresented: $naming) {
            TextField("Per esempio: Vigna di sopra", text: $name)
            Button("Salva") { model.place(records, name) }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Vale per \(records.count) foto. Resta nella Libreria") }
    }
}
