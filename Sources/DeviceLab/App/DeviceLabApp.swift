import SwiftUI
import UIKit

@main
struct DeviceLabApp: App {
    @StateObject private var app = AppState()
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.claude)
                .environmentObject(app.tests)
                .environmentObject(ScreenRecorder.shared)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .tint(Theme.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { app.saveNow() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        TabView(selection: $app.selectedTab) {
            DashboardView()
                .tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }
                .tag(AppTab.dashboard)
            DevicesView()
                .tabItem { Label("Devices", systemImage: "iphone.gen2") }
                .tag(AppTab.devices)
            ClaudeView()
                .tabItem { Label("Claude", systemImage: "sparkles") }
                .tag(AppTab.claude)
            TestsView()
                .tabItem { Label("Tests", systemImage: "checklist") }
                .tag(AppTab.tests)
            PrivacyView()
                .tabItem { Label("Privacy", systemImage: "lock.shield") }
                .tag(AppTab.privacy)
        }
        // Off-screen web views live here so they keep rendering for tests.
        .background(alignment: .topLeading) {
            ParkingLotView()
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .top) {
            if let text = app.banner {
                Text(text)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 6)
                    .onTapGesture { app.banner = nil }
                    .task { try? await Task.sleep(nanoseconds: 4_000_000_000); app.banner = nil }
            }
        }
    }
}
