import SwiftUI

/// Xcode needs an app for a UI test to belong to. This one only shows a line of text; the agent never opens it.
@main
struct TouchAgentHost: App {
    var body: some Scene {
        WindowGroup {
            Text("DeviceLab Touch Agent").padding()
        }
    }
}
