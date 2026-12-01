import SwiftUI

@main
struct SorghumCaptureApp: App {
    init() {
        Theme.configureNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            CaptureScreen()
                // Dark-only, SF Pro Rounded everywhere: see `Theme`.
                .preferredColorScheme(.dark)
                .fontDesign(.rounded)
        }
    }
}
