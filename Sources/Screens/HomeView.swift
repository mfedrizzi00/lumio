import SwiftUI

struct HomeView: View {
    let open: (Screen) -> Void
    @State private var photo: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(red: 0.32, green: 0.18, blue: 0.11), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            // lo sfondo è il tuo ultimo scatto
            Color.clear
                .overlay {
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                            .overlay(LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.85)],
                                                    startPoint: .top, endPoint: .bottom))
                    }
                }
                .clipped()
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Spacer()
                Brand()
                Spacer()
                card("camera", "Fotocamera", "Scatto professionale", .camera)
                card("sparkles", "AI Coach", "Consigli e impostazioni", .coach)
                card("slider.horizontal.3", "Editor", "Sviluppa le tue foto", .editor)
                card("photo.on.rectangle", "Galleria", "I tuoi scatti", .gallery)
            }
            .padding()
        }
        .foregroundStyle(.white)
        .onAppear { photo = ShotStore.load().first.flatMap { ShotStore.image($0) } }
    }

    private func card(_ icon: String, _ title: String, _ text: String, _ target: Screen) -> some View {
        Button { open(target) } label: {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.gold).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(18)
            .glassButton(RoundedRectangle(cornerRadius: 24))
        }
    }
}
