import SwiftUI

@main
struct ParkingSimulatorApp: App {
    // Vends the editor's landscape-only orientation mask (Orientation.swift).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootView(appState: appState)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @Bindable var appState: AppState

    var body: some View {
        NavigationStack(path: $appState.path) {
            MainMenuView(appState: appState)
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                }
        }
        .tint(Theme.accent)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .garage:
            GarageView(appState: appState)
        case .levels:
            LevelSelectView(appState: appState)
        case .customLevels:
            CustomLevelsView(appState: appState)
        case .settings:
            SettingsView(appState: appState)
        case .editor(let launch):
            EditorView(launch: launch, appState: appState)
                .id(launch)
        case .game(let source, let levelId):
            if let level = appState.level(source: source, id: levelId) {
                GameView(level: level, source: source, appState: appState)
                    .id(route) // fresh session per level (next-level swap included)
            } else {
                ContentUnavailableView("error.levelMissing",
                                       systemImage: "exclamationmark.triangle")
            }
        }
    }
}

/// Shared chrome for menu screens: asphalt backdrop + dark toolbar.
struct MenuScreen<Content: View>: View {
    var titleKey: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            AsphaltBackground()
            // Background is full-bleed; interactive content stays
            // inside the safe area (Dynamic Island side in landscape).
            content()
                .safeAreaPadding(.horizontal)
        }
        .navigationTitle(titleKey)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
