import SwiftUI

@main
struct VisionProApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView("Vision-Pro", systemImage: "lock.shield",
                                   description: Text("Protocole v1 · Hors connexion"))
                .preferredColorScheme(.dark)
        }
    }
}
