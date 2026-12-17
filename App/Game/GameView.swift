import SwiftUI

struct GameView: View {
    let level: Level
    let source: LevelSource
    @Bindable var appState: AppState
    /// Editor playtest: quit returns to the editor, no records are saved.
    var onExit: (() -> Void)? = nil
    @State private var session: GameSession
    @State private var showHint = true
    @State private var showSettings = false
    @State private var starsShown = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(level: Level, source: LevelSource, appState: AppState,
         onExit: (() -> Void)? = nil) {
        self.level = level
        self.source = source
        self.appState = appState
        self.onExit = onExit
        let session = GameSession(level: level, source: source, appState: appState)
        session.recordsEnabled = onExit == nil
        _session = State(initialValue: session)
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                scene(landscape: landscape, size: geo.size)
                hud(landscape: landscape)
                if showHint, !session.finished { hintBanner }
                if let until = session.stageToastUntil, until > Date(), !session.finished {
                    stageToast
                }
                if session.paused { pauseOverlay }
                if let result = session.result { resultOverlay(result) }
            }
        }
        .ignoresSafeArea()
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(true)
        .sheet(isPresented: $showSettings) {
            SettingsView(appState: appState, embedded: true)
        }
        .task {
            Haptics.shared.enabled = appState.hapticsEnabled
            Haptics.shared.prepare()
            SoundEngine.shared.setEnabled(appState.soundEnabled)
            SoundEngine.shared.setActive(true)
            try? await Task.sleep(for: .seconds(4.5))
            withAnimation(.easeOut(duration: 0.4)) { showHint = false }
        }
        .onDisappear {
            session.clearInputs()
            SoundEngine.shared.setActive(false)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, !session.finished, !session.paused {
                session.setPaused(true)
            }
        }
        .onChange(of: session.result?.stars) { _, stars in
            guard let stars else { starsShown = 0; return }
            Task { @MainActor in
                for i in 1...max(1, stars) {
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 60 : 380))
                    withAnimation(.spring(duration: 0.45, bounce: 0.45)) {
                        starsShown = min(i, stars)
                    }
                    Haptics.shared.uiTap()
                }
            }
        }
    }

    // MARK: Scene + fixed-step loop

    private func scene(landscape: Bool, size: CGSize) -> some View {
        // Reserve HUD space so the whole level stays visible and untouchable
        // controls never cover the car: top bar always, side columns in
        // landscape, bottom control band in portrait. Rotation only changes
        // the viewport — the session (and attempt) is untouched.
        let viewport: CGRect
        if landscape {
            viewport = CGRect(x: 178, y: 58, width: max(120, size.width - 374),
                              height: max(120, size.height - 70))
        } else {
            viewport = CGRect(x: 6, y: 118, width: max(120, size.width - 12),
                              height: max(160, size.height - 118 - 196))
        }
        return TimelineView(.animation(minimumInterval: 1.0 / 60.0,
                                       paused: session.paused || session.finished)) { timeline in
            Canvas(opaque: true) { context, canvasSize in
                // Canvas renderer is nonisolated; drawing happens on the
                // main thread, so assume MainActor isolation explicitly.
                var snapshot = MainActor.assumeIsolated {
                    _ = session.frame // redraw every tick
                    return session.snapshot(sensorsEnabled: appState.sensorsEnabled)
                }
                if reduceMotion { snapshot.shake = .zero }
                SceneRenderer.draw(context: context, size: canvasSize,
                                   snapshot: snapshot, viewport: viewport)
            }
            .onChange(of: timeline.date) { _, date in
                session.tick(now: date, steeringMode: appState.steeringMode,
                             sensorsEnabled: appState.sensorsEnabled)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: HUD

    private func hud(landscape: Bool) -> some View {
        _ = session.frame // refresh HUD values every tick
        return VStack(spacing: 0) {
            topBar
            Spacer()
            HStack(alignment: .bottom, spacing: 16) {
                steeringControl(landscape: landscape)
                Spacer()
                pedals
            }
            .padding(.horizontal, landscape ? 18 : 14)
            .padding(.bottom, landscape ? 14 : 26)
        }
        .padding(.top, landscape ? 10 : 52)
    }

    private var topBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    Haptics.shared.uiTap()
                    session.setPaused(true)
                } label: {
                    Image(systemName: "pause.fill")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("a11y.pause")

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: level.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(verbatim: session.vehicle.label)
                        .font(.caption)
                        .opacity(0.75)
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.paint)

                Spacer(minLength: 8)

                hudStat(systemImage: "timer", value: Format.time(session.elapsed),
                        label: "a11y.time")
                hudStat(systemImage: "car.side.fill",
                        value: String(session.crashes), label: "a11y.crashes")
                hudStat(systemImage: "gauge.with.dots.needle.67percent",
                        value: String(format: "%.0f", abs(session.speedKmh)),
                        label: "a11y.speed")

                Button {
                    Haptics.shared.uiTap()
                    session.restart()
                    starsShown = 0
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("a11y.restart")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassPanel(cornerRadius: 24)
            .padding(.horizontal, 12)
        }
    }

    private func hudStat(systemImage: String, value: String,
                         label: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage).font(.subheadline)
            Text(verbatim: value)
                .font(.headline.monospacedDigit())
        }
        .foregroundStyle(Theme.paint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    @ViewBuilder
    private func steeringControl(landscape: Bool) -> some View {
        VStack(spacing: 8) {
            switch appState.steeringMode {
            case .wheel:
                SteeringWheel(session: session, diameter: landscape ? 142 : 132)
            case .buttons:
                SteerButtons(session: session, buttonSize: landscape ? 72 : 68)
            }
            SteerIndicator(steer: session.engine.steer, maxSteer: session.maxSteer)
                .frame(width: 132)
        }
    }

    private var pedals: some View {
        HStack(alignment: .bottom, spacing: 12) {
            PedalButton(titleKey: "game.brakeReverse", systemImage: "arrow.down.to.line",
                        tint: Theme.danger, accessibilityLabel: "a11y.brakeReverse") {
                session.brakeHeld = $0
            }
            PedalButton(titleKey: "game.gas", systemImage: "arrow.up.to.line",
                        tint: Theme.go, accessibilityLabel: "a11y.gas") {
                session.gasHeld = $0
            }
        }
    }

    // MARK: Banners and overlays

    private var hintBanner: some View {
        VStack {
            Spacer().frame(height: 118)
            HStack(spacing: 10) {
                Image(systemName: "flag.checkered")
                    .foregroundStyle(Theme.accent)
                Text(verbatim: level.description.isEmpty ? level.name : level.description)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.paint)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassPanel(cornerRadius: 18)
            .padding(.horizontal, 24)
            .onTapGesture { withAnimation { showHint = false } }
            Spacer()
        }
        .transition(.opacity)
    }

    private var stageToast: some View {
        VStack {
            Spacer().frame(height: 118)
            Label(session.stageHint ?? String(localized: "game.stageComplete"),
                  systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(Theme.paint)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassPanel(cornerRadius: 18, tint: Theme.go)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
        .allowsHitTesting(false)
    }

    private var pauseOverlay: some View {
        overlayCard {
            Text("game.paused")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Theme.paint)
            overlayButton("game.resume", systemImage: "play.fill", prominent: true) {
                session.setPaused(false)
            }
            overlayButton("game.restart", systemImage: "arrow.counterclockwise") {
                session.restart()
                starsShown = 0
            }
            overlayButton("menu.settings", systemImage: "gearshape.fill") {
                showSettings = true
            }
            overlayButton(onExit == nil ? "game.quit" : "editor.backToEditor",
                          systemImage: onExit == nil ? "house.fill" : "hammer.fill") {
                quitToMenu()
            }
        }
    }

    private func resultOverlay(_ result: (stars: Int, time: Double, crashes: Int, reversals: Int)) -> some View {
        overlayCard {
            Text("game.success")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Theme.paint)
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: i < starsShown ? "star.fill" : "star")
                        .font(.system(size: i == 1 ? 58 : 46))
                        .foregroundStyle(i < starsShown ? Theme.accent
                                                         : Theme.paint.opacity(0.30))
                        .scaleEffect(i < starsShown ? 1 : 0.8)
                        .offset(y: i == 1 ? -8 : 0)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: String(localized: "a11y.stars"), result.stars))

            if session.isNewBest {
                Label("game.newBest", systemImage: "trophy.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
            }

            HStack(spacing: 26) {
                resultStat(label: "game.time", value: Format.time(result.time))
                resultStat(label: "game.crashes", value: String(result.crashes))
                resultStat(label: "game.reversals", value: String(result.reversals))
                resultStat(label: "game.par", value: String(level.par))
            }

            if source == .builtin, let next = appState.nextBuiltin(after: level.id) {
                overlayButton("game.next", systemImage: "forward.fill", prominent: true) {
                    appState.path[appState.path.count - 1] = .game(source: .builtin, levelId: next.id)
                }
            }
            overlayButton("game.retry", systemImage: "arrow.counterclockwise",
                          prominent: source != .builtin || appState.nextBuiltin(after: level.id) == nil) {
                session.restart()
                starsShown = 0
            }
            overlayButton(onExit == nil ? "game.backToMenu" : "editor.backToEditor",
                          systemImage: onExit == nil ? "house.fill" : "hammer.fill") {
                quitToMenu()
            }
        }
    }

    private func resultStat(label: LocalizedStringKey, value: String) -> some View {
        VStack(spacing: 3) {
            Text(verbatim: value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.paint)
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.paintDim)
        }
    }

    private func overlayCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 16) { content() }
                .padding(28)
                .frame(maxWidth: 380)
                .glassPanel(cornerRadius: 30)
                .padding(.horizontal, 24)
        }
        .transition(.opacity)
    }

    private func overlayButton(_ titleKey: LocalizedStringKey, systemImage: String,
                               prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.uiTap()
            action()
        } label: {
            Label(titleKey, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(prominent ? Theme.asphaltDeep : Theme.paint)
                .background {
                    if prominent {
                        RoundedRectangle(cornerRadius: 16).fill(Theme.accent)
                    }
                }
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 16, interactive: true, tint: prominent ? Theme.accent : nil)
    }

    private func quitToMenu() {
        session.clearInputs()
        SoundEngine.shared.setActive(false)
        if let onExit {
            onExit()
        } else {
            appState.path = []
        }
    }
}
