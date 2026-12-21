import SwiftUI

enum Screen: Equatable {
    case home, camera, coach, editor, gallery
}

struct ContentView: View {
    @State private var screen = Screen.home

    var body: some View {
        switch screen {
        case .home:
            HomeView { screen = $0 }
        case .camera:
            CameraScreen(startGuided: false) { screen = .home }
        case .coach:
            CameraScreen(startGuided: true) { screen = .home }
        case .editor:
            EditorView { screen = .home }
        case .gallery:
            GalleryView { screen = .home }
        }
    }
}
