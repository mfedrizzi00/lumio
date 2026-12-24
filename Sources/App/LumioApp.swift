import SwiftUI

@main
struct LumioApp: App {
    init() {
        // scatti temporanei rimasti da una chiusura improvvisa
        Task.detached(priority: .utility) {
            FusionModel.cleanLeftovers()
            // esportazioni già salvate o condivise, rimaste nella memoria temporanea
            TempFiles.shared.cleanLeftovers()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView().preferredColorScheme(.dark)
        }
    }
}
