import SwiftUI

enum Screen: Equatable {
    case home, camera, coach, editor, gallery
}

struct ContentView: View {
    @State private var screen = Screen.home

    var body: some View {
        ZStack {
            Color.ink.ignoresSafeArea()
            Group {
                switch screen {
                case .home:
                    HomeView { go($0) }
                case .camera:
                    CameraScreen(startGuided: false) { go(.home) }
                case .coach:
                    CameraScreen(startGuided: true) { go(.home) }
                case .editor:
                    EditorView { go(.home) }
                case .gallery:
                    GalleryView { go(.home) }
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
        }
    }

    private func go(_ target: Screen) {
        withAnimation(.lumio) { screen = target }
    }
}
