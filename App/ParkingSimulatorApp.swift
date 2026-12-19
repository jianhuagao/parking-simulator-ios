import SwiftUI

@main
struct ParkingSimulatorApp: App {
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
        #if DEBUG && targetEnvironment(simulator)
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-showChallenges") {
                appState.path = [.challenges]
                if args.contains("-driveSeed") {
                    appState.cameraMode = .fit
                    appState.startRandomChallenge(seed: ChallengeSeed(
                        vehicle: Vehicles.byId("s60"), tier: .hard, number: 193825))
                }
            }
        }
        #endif
        .alert("storage.title", isPresented: Binding(
            get: { appState.storageError != nil },
            set: { if !$0 { appState.storageError = nil } }
        )) {
            Button("common.ok", role: .cancel) { appState.storageError = nil }
        } message: {
            Text(verbatim: appState.storageError ?? "")
        }
        .alert("menu.random", isPresented: Binding(
            get: { appState.challengeError != nil },
            set: { if !$0 { appState.challengeError = nil } }
        )) {
            Button("common.ok", role: .cancel) { appState.challengeError = nil }
        } message: {
            Text(verbatim: appState.challengeError ?? "")
        }
        .disabled(appState.generatingMap)
        .overlay {
            if appState.generatingMap {
                ZStack {
                    Color.black.opacity(0.38).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView().tint(Theme.accent)
                        Text("random.generating").font(.headline)
                        Button("common.cancel") { appState.cancelRandomChallenge() }
                            .buttonStyle(.glass)
                    }
                    .padding(24)
                    .glassPanel(cornerRadius: 24)
                }
            }
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .parkingLots:
            ChallengeHub(appState: appState, lots: true)
        case .challenges:
            ChallengeHub(appState: appState)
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
            content()
            }
        .navigationTitle(titleKey)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
