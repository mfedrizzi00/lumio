import SwiftUI

@main
struct LumioApp: App {
    init() {
        // scatti temporanei rimasti da una chiusura improvvisa
        Task.detached(priority: .utility) { FusionModel.cleanLeftovers() }
    }

    var body: some Scene {
        WindowGroup {
            ContentView().preferredColorScheme(.dark)
        }
    }
}
