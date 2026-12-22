import SwiftUI

enum Screen: Equatable {
    case home, camera, coach, editor, gallery
}

struct ContentView: View {
    @State private var screen = Screen.home
    @State private var editing: Data?      // foto da aprire nello Studio, dalla Galleria
    @ObservedObject private var library = PresetLibrary.shared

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
                    EditorView(data: editing) {
                        let back: Screen = editing == nil ? .home : .gallery
                        editing = nil
                        go(back)
                    }
                case .gallery:
                    GalleryView(onClose: { go(.home) }, onEdit: { data in
                        editing = data
                        go(.editor)
                    })
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
        }
        // un file .lumiopreset ricevuto da qualcuno e aperto con LUMIO
        .onOpenURL { library.receive($0) }
        .modifier(PresetImport(active: !library.editorOpen))
    }

    private func go(_ target: Screen) {
        withAnimation(.lumio) { screen = target }
    }
}
