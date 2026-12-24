import SwiftUI

struct HomeView: View {
    let open: (Screen) -> Void
    // sempre la stessa: fa parte dell'app, non viene dalla Libreria
    private static let cover = UIImage(named: "HomeFotocamera.jpg")

    init(open: @escaping (Screen) -> Void) {
        self.open = open
    }

    var body: some View {
        VStack(spacing: 14) {
            Brand().padding(.top, 32).padding(.bottom, 6)
            cameraCard
            assistCard
            HStack(spacing: 0) {
                tile("slider.horizontal.3", "Studio", .editor)
                divider
                tile("square.3.layers.3d", "Fusion", .fusion)
                divider
                tile("film", "Video Studio", .video)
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

    // Tutto l'aiuto dell'IA sta qui: imparare o farsi guidare fino allo scatto
    private var assistCard: some View {
        Button {
            Haptics.tap()
            open(.assist)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 21, weight: .light)).foregroundStyle(Color.gold)
                    .frame(width: 46, height: 46)
                    .background(Color.gold.opacity(0.10), in: Circle())
                    .overlay(Circle().strokeBorder(Color.gold.opacity(0.35), lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    Text("LUMIO Assist").font(.system(size: 18, weight: .light))
                    Text("Il tuo assistente fotografico").font(.system(size: 12)).foregroundStyle(Color.muted)
                }
                Spacer()
                Image(systemName: "arrow.right").font(.system(size: 17, weight: .light)).foregroundStyle(Color.gold)
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
            .overlay(RoundedRectangle(cornerRadius: Radius.medium).strokeBorder(Color.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("LUMIO Assist, il tuo assistente fotografico")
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
                Text(title).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
