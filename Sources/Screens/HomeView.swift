import SwiftUI

struct HomeView: View {
    let open: (Screen) -> Void
    // sempre la stessa: fa parte dell'app, non viene dalla Libreria
    private static let cover = UIImage(named: "HomeFotocamera.jpg")

    init(open: @escaping (Screen) -> Void) {
        self.open = open
    }

    var body: some View {
        VStack(spacing: 20) {
            Brand().padding(.top, 36)
            cameraCard
            HStack(spacing: 0) {
                tile("sparkles", "AI Coach", .coach)
                divider
                tile("slider.horizontal.3", "Studio", .editor)
                divider
                tile("square.3.layers.3d", "Fusion", .fusion)
                divider
                tile("square.grid.2x2", "Libreria", .gallery)
            }
            .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
    }

    // Copertina fissa della fotocamera
    private var cameraCard: some View {
        Button {
            Haptics.tap()
            open(.camera)
        } label: {
            Color.graphite
                .overlay {
                    if let cover = Self.cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 90, weight: .ultraLight))
                            .foregroundStyle(Color.gold.opacity(0.35))
                    }
                }
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.85)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .lastTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Scatta").eyebrow(.gold)
                            Text("Fotocamera").font(.system(size: 30, weight: .light))
                        }
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 20, weight: .light))
                    }
                    .padding(22)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.large))
                .overlay(RoundedRectangle(cornerRadius: Radius.large).strokeBorder(Color.hairline))
        }
        .buttonStyle(PressStyle())
    }

    private var divider: some View {
        Rectangle().fill(Color.hairline).frame(width: 1, height: 36)
    }

    private func tile(_ symbol: String, _ title: String, _ target: Screen) -> some View {
        Button {
            Haptics.tap()
            open(target)
        } label: {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 22, weight: .light))
                    .foregroundStyle(Color.gold)
                    .frame(height: 26)
                Text(title).font(.system(size: 13))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
