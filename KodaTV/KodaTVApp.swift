import AVFoundation
import KodaCore
import SwiftUI

@main
struct KodaTVApp: App {
    @State private var model = TVModel()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        TVFont.register()
    }

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(model.accent.color)
                .font(.tv(.body))
        }
    }
}
