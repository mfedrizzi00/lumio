import SwiftUI

enum Screen: Equatable {
    case home, camera, assist, learn, shoot, lab, editor, gallery, fusion, video
}

struct ContentView: View {
    @State private var screen = Screen.camera      // l'app si apre sulla fotocamera
    @State private var back = Screen.home           // dove si torna chiudendo la Libreria
    @State private var editing: StudioEntry?      // foto da aprire nello Studio, dalla Galleria o da Focus Fusion
    @State private var origin = Screen.home // dove si torna chiudendo lo Studio
    @State private var lesson: Lesson?           // prova di una lezione da fare in «Impara e migliora»
    @State private var montage: String?          // video della Libreria da montare in Video Studio
    @ObservedObject private var library = PresetLibrary.shared

    var body: some View {
        ZStack {
            Color.ink.ignoresSafeArea()
            Group {
                switch screen {
                case .home:
                    HomeView { go($0) }
                case .camera:
                    CameraScreen { target in
                        if target == .gallery { back = .camera }
                        go(target)
                    }
                case .assist:
                    AssistView(onBack: { go(.home) }, onLab: { go(.lab) }) { mode, chosen in
                        lesson = chosen
                        go(mode == .learn ? .learn : .shoot)
                    }
                case .learn:
                    AssistCameraScreen(mode: .learn, lesson: lesson) { target in
                        if target == .gallery { back = .learn }
                        go(target)
                    }
                case .shoot:
                    AssistCameraScreen(mode: .shoot) { target in
                        if target == .gallery { back = .shoot }
                        go(target)
                    }
                case .lab:
                    LabView { go(.assist) }
                case .editor:
                    EditorView(entry: editing) {
                        editing = nil
                        go(origin)
                        origin = .home
                    }
                case .gallery:
                    LibraryView(onClose: {
                        go(back)
                        back = .home
                    }, onEdit: { entry in
                        editing = entry
                        origin = .gallery
                        go(.editor)
                    }, onVideo: { asset in
                        montage = asset
                        go(.video)
                    })
                case .video:
                    VideoStudioView(asset: montage) {
                        // chi arriva dalla Libreria ci torna
                        let from: Screen = montage == nil ? .home : .gallery
                        montage = nil
                        go(from)
                    }
                case .fusion:
                    FusionView(onClose: { go(.home) }, onEdit: { data in
                        editing = StudioEntry(data: data, onlyCopy: true)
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
