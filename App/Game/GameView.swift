import SwiftUI
import QuartzCore

struct GameView: View {
    let level: Level
    let source: LevelSource
    @Bindable var appState: AppState
    /// Editor playtest: quit returns to the editor, no records are saved.
    var onExit: (() -> Void)? = nil
    @State private var session: GameSession
    @State private var loop = GameLoopDriver()
    @State private var showHint = true
    @State private var topExpanded = false
    /// Invisible-car challenge toggle. Per-entry state: default
    /// visible, never persisted, resets on entering a level.
    @State private var carHidden = false
    @State private var showSettings = false
    @State private var starsShown = 0
    @State private var insets = EdgeInsets()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(level: Level, source: LevelSource, appState: AppState,
         onExit: (() -> Void)? = nil) {
        self.level = level
        self.source = source
        self.appState = appState
        self.onExit = onExit
        let session = GameSession(level: level, source: source, appState: appState)
        session.recordsEnabled = onExit == nil && source != .random && source != .exam
        _session = State(initialValue: session)
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-dualCamera") {
            _carHidden = State(initialValue: true)
            session.brakeHeld = true
        }
        #endif
    }

    private func cameraLayout(size: CGSize, landscape: Bool) -> ChallengeOverview? {
        guard carHidden || (source == .random && session.cameraMode == .fit) else { return nil }
        return ChallengeOverview(size: size, insets: insets, landscape: landscape,
                                mirrors: appState.sideMirrorsEnabled, camera: appState.reverseCameraEnabled,
                                hidden: carHidden, fit: session.cameraMode == .fit,
                                banner: source == .exam ? 158 : (source == .random ? 96 : 66))
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let overview = cameraLayout(size: geo.size, landscape: landscape)
            // Pin the root to the GeometryReader size, top-leading.
            // A child wider than the screen (the portrait control row
            // was ~395pt on a 375pt phone) otherwise inflates the
            // ZStack, centring the scene rightwards with a black band
            // on the left and cropping the pedals on the right.
            ZStack(alignment: .topLeading) {
                GameSceneView(session: session, appState: appState,
                              size: geo.size, landscape: landscape,
                              reduceMotion: reduceMotion,
                              carHidden: carHidden, overview: overview)
                // Reverse camera under the HUD and the near-view wheel:
                // the expanded top panel and controls always draw (and
                // touch) over it.
                ReverseCameraView(session: session, appState: appState,
                                  landscape: landscape, size: geo.size,
                                  insets: insets, exam: source == .exam, overview: overview)
                // Only the two mirror frames accept drags.
                SideMirrorsView(session: session, appState: appState,
                                landscape: landscape, size: geo.size,
                                insets: insets, overview: overview)
                    .animation(.spring(duration: 0.35, bounce: 0.2),
                               value: appState.sideMirrorsEnabled)
                // Near view: wheel indicator on the windshield instead
                // of the top-right corner (follow camera only).
                if !carHidden, appState.nearViewEnabled,
                   session.cameraMode == .follow {
                    NearSteeringWheelIndicator(
                        session: session,
                        steeringMode: appState.steeringMode,
                        indicatorMode: appState.wheelIndicatorMode,
                        size: geo.size, reduceMotion: reduceMotion)
                }
                GameHUDView(session: session, appState: appState, level: level,
                            landscape: landscape, size: geo.size, insets: insets,
                            onPause: { session.setPaused(true) },
                            onRestart: {
                                session.restart()
                                starsShown = 0
                            },
                            topExpanded: $topExpanded,
                            carHidden: $carHidden)
                if showHint, !session.finished, !carHidden { hintBanner }
                if session.stageToastUntil != nil, !session.finished, !carHidden {
                    stageToast
                }
                if source == .random, carHidden || (!showHint && session.stageToastUntil == nil),
                   !session.finished, !session.paused, !topExpanded,
                   session.scenario.stageHints.indices.contains(session.stageNumber) {
                    VStack {
                        ChallengeStatus(session: session, follow: session.cameraMode == .follow)
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.black.opacity(0.70), in: .capsule)
                            .padding(.top, insets.top + 64)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                }
                if source == .exam, !session.finished {
                    examBar
                        .padding(.horizontal, carHidden && landscape ? geo.size.width * 0.27 : 0)
                }
                if session.examToastUntil != nil, !session.finished {
                    examToast
                }
                if session.paused {
                    pauseOverlay(landscape: landscape, size: geo.size)
                }
                if let result = session.result {
                    resultOverlay(result, landscape: landscape, size: geo.size)
                }
                if let examResult = session.examResult {
                    examResultOverlay(examResult, landscape: landscape,
                                      size: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height,
                   alignment: .topLeading)
            .clipped()
            .onAppear { insets = WindowMetrics.safeAreaInsets }
            .onChange(of: geo.size) { _, _ in
                insets = WindowMetrics.safeAreaInsets
            }
        }
        .ignoresSafeArea()
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(true)
        .sheet(isPresented: $showSettings) {
            SettingsView(appState: appState, embedded: true, sessionCamera: $session.cameraMode)
        }
        .onAppear {
            // Independent display-link loop: ticking no longer depends on
            // view redraws, so holding one pedal (no state churn) still
            // drives the car and the HUD stays live.
            loop.onTick = { [session, appState] date in
                session.tick(now: date, steeringMode: appState.steeringMode,
                             sensorsEnabled: appState.sensorsEnabled)
            }
            if !session.paused && !session.finished { loop.start() }
        }
        .onChange(of: session.paused || session.finished) { _, idle in
            if idle { loop.stop() }
            else if loop.onTick != nil { loop.start() }
        }
        .task {
            Haptics.shared.enabled = appState.hapticsEnabled
            Haptics.shared.prepare()
            SoundEngine.shared.setEnabled(appState.soundEnabled)
            SoundEngine.shared.setActive(!session.paused && !session.finished,
                                         owner: session.soundOwner)
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { showHint = false }
        }
        .onDisappear {
            loop.stop()
            loop.onTick = nil
            session.clearInputs()
            SoundEngine.shared.setActive(false, owner: session.soundOwner)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, !session.finished, !session.paused {
                session.setPaused(true)
            }
        }
        .task(id: session.examToastUntil) {
            guard session.examToastUntil != nil else { return }
            try? await Task.sleep(for: .seconds(2.3))
            if !Task.isCancelled { session.expireExamToast() }
        }
        .task(id: session.stageToastUntil) {
            guard session.stageToastUntil != nil else { return }
            try? await Task.sleep(for: .seconds(2.7))
            if !Task.isCancelled { session.expireStageToast() }
        }
        .task(id: session.result?.stars) {
            starsShown = 0
            guard let stars = session.result?.stars, stars > 0 else { return }
            if reduceMotion { starsShown = stars; return }
            for i in 1...stars {
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.45, bounce: 0.45)) { starsShown = i }
                Haptics.shared.uiTap()
            }
        }
    }

    // MARK: Banners and overlays

    private var hintBanner: some View {
        VStack {
            Spacer().frame(height: insets.top + (source == .exam ? 150 : 84)
                           + (topExpanded ? 132 : 0))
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
            .onTapGesture {
                Haptics.shared.buttonTap()
                withAnimation { showHint = false }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: topExpanded)
        .transition(.opacity)
    }

    private var stageToast: some View {
        VStack {
            Spacer().frame(height: insets.top + 84)
            Label(session.stageHint ?? String(localized: "game.stageComplete"),
                  systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(Theme.paint)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassPanel(cornerRadius: 18, tint: Theme.go)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.move(edge: .top).combined(with: .opacity))
        .allowsHitTesting(false)
    }

    // MARK: 科目二 exam HUD / toast / result

    private var examItemKey: LocalizedStringKey {
        switch session.examPhase.item {
        case .reverseBay: return "exam.item.reverseBay"
        case .parallel: return "exam.item.parallel"
        case .curve: return "exam.item.curve"
        case .rightAngle: return "exam.item.rightAngle"
        }
    }

    private var examPhaseKey: LocalizedStringKey {
        switch session.examPhase {
        case .reverseRightIn: return "exam.phase.reverseRightIn"
        case .exitToControl: return "exam.phase.exitToControl"
        case .reverseLeftIn: return "exam.phase.reverseLeftIn"
        case .exitBay: return "exam.phase.exitBay"
        case .parallelIn: return "exam.phase.parallelIn"
        case .parallelOut: return "exam.phase.parallelOut"
        case .curve: return "exam.phase.curve"
        case .rightAngle: return "exam.phase.rightAngle"
        }
    }

    /// Persistent exam bar: current item + phase requirement, live
    /// score, and remaining time on timed items.
    private var examBar: some View {
        VStack {
            // Expanded top-left panel pushes the exam card down
            // (spring, same curve as the panel) instead of sliding
            // underneath it; collapsing lets it float back up.
            Spacer().frame(height: insets.top + 84
                           + (topExpanded ? 132 : 0))
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(examItemKey)
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                    Text(examPhaseKey)
                        .font(.caption)
                        .foregroundStyle(Theme.paint)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: String(format: String(localized: "exam.finalScore"),
                                          session.examScore))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(session.examScore >= 80
                                         ? Theme.go : Theme.danger)
                    if let remaining = session.examTimeRemaining {
                        Label(Format.time(remaining), systemImage: "timer")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(remaining < 30
                                             ? Theme.danger : Theme.paintDim)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassPanel(cornerRadius: 18)
            .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: topExpanded)
        .allowsHitTesting(false)
    }

    private var examToast: some View {
        VStack {
            Spacer().frame(height: insets.top + 170
                           + (topExpanded ? 132 : 0))
            Label(session.examToast ?? "", systemImage: "minus.circle.fill")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassPanel(cornerRadius: 18, tint: Theme.danger)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.move(edge: .top).combined(with: .opacity))
        .allowsHitTesting(false)
    }

    private func examResultOverlay(
        _ result: (score: Int, passed: Bool, failReason: ExamFailReason?,
                   deductions: [ExamDeduction]),
        landscape: Bool, size: CGSize) -> some View {
        overlayCard(landscape: landscape, size: size) {
            if landscape {
                HStack(alignment: .center, spacing: 28) {
                    examResultSummary(result, compact: true)
                    VStack(spacing: 12) { examResultButtons(compact: true) }
                        .frame(width: 240)
                }
            } else {
                VStack(spacing: 14) {
                    examResultSummary(result, compact: false)
                    examResultButtons(compact: false)
                }
            }
        }
    }

    @ViewBuilder
    private func examResultSummary(
        _ result: (score: Int, passed: Bool, failReason: ExamFailReason?,
                   deductions: [ExamDeduction]),
        compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            Image(systemName: result.passed
                  ? "checkmark.seal.fill" : "xmark.seal.fill")
                .font(.system(size: compact ? 40 : 52))
                .foregroundStyle(result.passed ? Theme.go : Theme.danger)
            Text(result.passed ? "exam.pass" : "exam.fail")
                .font(compact ? .title.weight(.bold) : .largeTitle.weight(.bold))
                .foregroundStyle(Theme.paint)
            Text(verbatim: String(format: String(localized: "exam.finalScore"),
                                  result.score))
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.accent)
            if let reason = result.failReason {
                Text(examFailKey(reason))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.center)
            }
            if session.examIsNewBest {
                Label("game.newBest", systemImage: "trophy.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
            } else if appState.examBestScore > 0 {
                Text(verbatim: String(format: String(localized: "exam.best"),
                                      appState.examBestScore))
                    .font(.subheadline)
                    .foregroundStyle(Theme.paintDim)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("exam.deductions")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.paintDim)
                if result.deductions.isEmpty {
                    Text("exam.noDeductions")
                        .font(.subheadline)
                        .foregroundStyle(Theme.paint)
                } else {
                    ForEach(Array(result.deductions.enumerated()), id: \.offset) { _, d in
                        HStack(spacing: 8) {
                            Text(examItemKey(for: d.item))
                                .foregroundStyle(Theme.paintDim)
                            Text("exam.deduct.parallelLine")
                                .foregroundStyle(Theme.paint)
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
    }

    private func examItemKey(for item: ExamItem) -> LocalizedStringKey {
        switch item {
        case .reverseBay: return "exam.item.reverseBay"
        case .parallel: return "exam.item.parallel"
        case .curve: return "exam.item.curve"
        case .rightAngle: return "exam.item.rightAngle"
        }
    }

    private func examFailKey(_ reason: ExamFailReason) -> LocalizedStringKey {
        switch reason {
        case .reverseBayOutOfLines: return "exam.fail.reverseBayOutOfLines"
        case .reverseBayNotIn: return "exam.fail.reverseBayNotIn"
        case .parallelOutOfLines: return "exam.fail.parallelOutOfLines"
        case .curveLine: return "exam.fail.curveLine"
        case .rightAngleLine: return "exam.fail.rightAngleLine"
        case .wrongRoute: return "exam.fail.wrongRoute"
        case .reverseBayTimeout: return "exam.fail.reverseBayTimeout"
        case .parallelTimeout: return "exam.fail.parallelTimeout"
        }
    }

    @ViewBuilder
    private func examResultButtons(compact: Bool) -> some View {
        overlayButton("exam.retake", systemImage: "arrow.counterclockwise",
                      prominent: true, compact: compact) {
            session.restart()
            starsShown = 0
        }
        overlayButton("game.backToMenu", systemImage: "house.fill",
                      compact: compact) {
            quitToMenu()
        }
    }

    private func pauseOverlay(landscape: Bool, size: CGSize) -> some View {
        overlayCard(landscape: landscape, size: size) {
            if landscape {
                HStack(alignment: .center, spacing: 28) {
                    Text("game.paused")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Theme.paint)
                    VStack(spacing: 12) { pauseButtons(compact: true) }
                        .frame(width: 240)
                }
            } else {
                VStack(spacing: 14) {
                    Text("game.paused")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Theme.paint)
                    pauseButtons(compact: false)
                }
            }
        }
    }

    @ViewBuilder
    private func pauseButtons(compact: Bool) -> some View {
        overlayButton("game.resume", systemImage: "play.fill",
                      prominent: true, compact: compact) {
            session.setPaused(false)
        }
        overlayButton("game.restart", systemImage: "arrow.counterclockwise",
                      compact: compact) {
            session.restart()
            starsShown = 0
        }
        if source == .random {
            seedTools
            overlayButton("game.newRandomMap", systemImage: "dice.fill",
                          compact: compact) {
                appState.nextChallenge()
            }
        }
        overlayButton("menu.settings", systemImage: "gearshape.fill",
                      compact: compact) {
            showSettings = true
        }
        overlayButton(source == .random ? (level.group == "parkingLot" ? "lot.back" : "challenge.back") : (onExit == nil ? "game.quit" : "editor.backToEditor"),
                      systemImage: onExit == nil ? "house.fill" : "hammer.fill",
                      compact: compact) {
            quitToMenu()
        }
    }

    private func resultOverlay(_ result: (stars: Int, time: Double, crashes: Int, reversals: Int),
                               landscape: Bool, size: CGSize) -> some View {
        overlayCard(landscape: landscape, size: size) {
            if landscape {
                HStack(alignment: .center, spacing: 28) {
                    resultSummary(result, compact: true)
                    VStack(spacing: 12) { resultButtons(compact: true) }
                        .frame(width: 240)
                }
            } else {
                VStack(spacing: 14) {
                    resultSummary(result, compact: false)
                    resultButtons(compact: false)
                }
            }
        }
    }

    @ViewBuilder
    private func resultSummary(_ result: (stars: Int, time: Double, crashes: Int, reversals: Int),
                               compact: Bool) -> some View {
        VStack(spacing: compact ? 10 : 16) {
            Text("game.success")
                .font(compact ? .title.weight(.bold) : .largeTitle.weight(.bold))
                .foregroundStyle(Theme.paint)
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: i < starsShown ? "star.fill" : "star")
                        .font(.system(size: (i == 1 ? 58 : 46) * (compact ? 0.78 : 1)))
                        .foregroundStyle(i < starsShown ? Theme.accent
                                                         : Theme.paint.opacity(0.30))
                        .scaleEffect(i < starsShown ? 1 : 0.8)
                        .offset(y: i == 1 ? -8 : 0)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: String(localized: "a11y.stars"), result.stars))

            if let score = session.parkingScore {
                LotResult(score: score)
            } else if source == .random {
                Label(String(format: String(localized: "game.randomClears"),
                             appState.randomClears),
                      systemImage: "dice.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
            }

            if session.unaided && result.stars == 3 {
                Label("challenge.gold", systemImage: "medal.fill")
                    .font(.headline).foregroundStyle(Theme.accent)
            }
            if session.isNewBest {
                Label("game.newBest", systemImage: "trophy.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
            }

            if session.vehicle.id == "lil6", source != .random {
                Text("game.lil6")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(LinearGradient(
                        colors: [.pink, .orange, .yellow, .green, .cyan, .purple],
                        startPoint: .leading, endPoint: .trailing))
            }

            HStack(spacing: 26) {
                resultStat(label: "game.time", value: Format.time(result.time))
                resultStat(label: "game.crashes", value: String(result.crashes))
                resultStat(label: "game.reversals", value: String(result.reversals))
                resultStat(label: "game.par", value: String(level.par))
            }
        }
    }

    @ViewBuilder
    private func resultButtons(compact: Bool) -> some View {
        if source == .random {
            seedTools
            overlayButton("game.newRandomMap", systemImage: "dice.fill",
                          prominent: true, compact: compact) {
                appState.nextChallenge()
            }
        }
        if source == .builtin, let next = appState.nextBuiltin(after: level.id) {
            overlayButton("game.next", systemImage: "forward.fill",
                          prominent: true, compact: compact) {
                appState.path[appState.path.count - 1] = .game(source: .builtin, levelId: next.id)
            }
        }
        overlayButton("game.retry", systemImage: "arrow.counterclockwise",
                      prominent: source != .builtin || appState.nextBuiltin(after: level.id) == nil,
                      compact: compact) {
            session.restart()
            starsShown = 0
        }
        overlayButton(source == .random ? (level.group == "parkingLot" ? "lot.back" : "challenge.back") : (onExit == nil ? "game.backToMenu" : "editor.backToEditor"),
                      systemImage: onExit == nil ? "house.fill" : "hammer.fill",
                      compact: compact) {
            quitToMenu()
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

    private func overlayCard<Content: View>(landscape: Bool, size: CGSize,
                                            @ViewBuilder content: @escaping () -> Content) -> some View {
        // Content-sized card, capped at 80% of screen height and kept
        // inside the safe area with margins on every side (the old
        // ScrollView stretched to near-full-screen with blank space
        // under the buttons and its top under the status bar).
        let maxCardHeight = min(size.height * 0.8,
                                size.height - insets.top - insets.bottom - 32)
        let maxCardWidth = min(landscape ? 640 : 380,
                               size.width - insets.leading - insets.trailing - 40)
        return ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            OverlayCardContent(maxHeight: max(200, maxCardHeight)) {
                content()
                    .padding(landscape ? 22 : 24)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: max(280, maxCardWidth))
            .glassPanel(cornerRadius: 30)
            .padding(.top, insets.top + 16)
            .padding(.bottom, insets.bottom + 16)
            .padding(.leading, insets.leading + 20)
            .padding(.trailing, insets.trailing + 20)
        }
        .frame(width: size.width, height: size.height)
        .transition(.opacity)
    }

    private func overlayButton(_ titleKey: LocalizedStringKey, systemImage: String,
                               prominent: Bool = false, compact: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            Label(titleKey, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: compact ? 46 : 52)
                .contentShape(.rect)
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

    @ViewBuilder
    private var seedTools: some View {
        if let seed = appState.activeSeed {
            VStack(spacing: 3) {
                Text(verbatim: seed.code).font(.system(.subheadline, design: .monospaced).bold())
                if seed.isLot {
                    Text(verbatim: seed.title).font(.caption).foregroundStyle(Theme.paintDim)
                    Button {
                        appState.startRandomChallenge(seed: seed.counterpart, replacing: true)
                    } label: {
                        Label(seed.switchModeTitle, systemImage: "arrow.triangle.2.circlepath")
                    }.font(.footnote.bold())
                } else {
                    Text(String(format: String(localized: "challenge.score"), appState.challengeScore,
                                appState.challenge.streak))
                        .font(.caption).foregroundStyle(Theme.paintDim)
                }
                HStack {
                    SeedActions(seed: seed, appState: appState)
                    Button {
                        appState.challenge.abandon()
                        let hub: Route = seed.isLot ? .parkingLots : .challenges
                        appState.path = [hub, .editor(.copy(source: .random, levelId: level.id))]
                    } label: {
                        Label("challenge.edit", systemImage: "hammer").font(.caption.bold())
                    }
                }
            }
        }
    }

    private func quitToMenu() {
        session.clearInputs()
        SoundEngine.shared.setActive(false, owner: session.soundOwner)
        if let onExit {
            onExit()
        } else if source == .random {
            appState.challenge.abandon()
            appState.path = [level.group == "parkingLot" ? .parkingLots : .challenges]
        } else {
            appState.path = []
        }
    }
}

private struct LotResult: View {
    let score: ParkingScore

    private var clearance: LocalizedStringKey {
        if score.bonus == 100 { return "lot.clear" }
        return score.bonus > 0 ? "lot.tight" : "lot.blocked"
    }

    var body: some View {
        VStack(spacing: 5) {
            Text(verbatim: ChallengeText.points(score.points))
                .font(.title.bold()).foregroundStyle(Theme.accent)
            Text(String(format: String(localized: "lot.breakdown"), score.base, score.bonus, score.penalty))
                .font(.caption).foregroundStyle(Theme.paintDim)
            HStack(spacing: 6) {
                Text(String(format: String(localized: "lot.door"), score.doorCM))
                Text(clearance).bold().foregroundStyle(score.bonus == 100 ? Theme.go : Theme.accent)
            }.font(.footnote)
        }
    }
}

/// Isolate the live bearing from the parent and the touch controls.
private struct ChallengeStatus: View {
    let session: GameSession
    let follow: Bool

    var body: some View {
        let _ = session.cameraFrame
        HStack(spacing: 7) {
            if follow, let goal = session.engine.stageTargets.min(by: {
                let p = session.carCentre
                return hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y)
            }) {
                let dx = goal.x - session.carCentre.x
                let dy = goal.y - session.carCentre.y
                let metres = hypot(dx, dy)
                if session.level.group == "parkingLot", let label = goal.label {
                    Text(verbatim: (goal.entry == .reverse ? "R " : "D ") + label).bold().monospacedDigit()
                }
                if metres > session.vehicle.length {
                    Image(systemName: "arrow.right")
                        .rotationEffect(.radians(atan2(dy, dx) + session.cameraRotation))
                    Text(verbatim: "\(Int(metres.rounded())) m").monospacedDigit()
                }
            }
            if let hints = session.level.stageHints, hints.indices.contains(session.stageNumber) {
                Text(verbatim: hints[session.stageNumber])
            }
        }
        .foregroundStyle(Theme.accent)
    }
}

/// Scroll container that sizes to its content up to a cap, instead of
/// stretching to fill the proposal (which made result/pause cards
/// near-full-screen with blank space).
private struct OverlayCardContent<Content: View>: View {
    var maxHeight: CGFloat
    @ViewBuilder var content: () -> Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView(.vertical) {
            content()
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { contentHeight = geo.size.height }
                            .onChange(of: geo.size.height) { _, h in
                                contentHeight = h
                            }
                    }
                )
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: contentHeight > 0
               ? min(contentHeight, maxHeight) : nil)
        .frame(maxHeight: maxHeight)
    }
}

// MARK: - Display-link loop

/// CADisplayLink driver: ticks the session at display rate regardless of
/// SwiftUI redraws (the old TimelineView coupling stalled single-finger
/// input and froze the HUD).
@MainActor
final class GameLoopDriver: NSObject {
    var onTick: ((Double) -> Void)?
    private var link: CADisplayLink?

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        onTick?(link.timestamp)
    }
}

// MARK: - Scene (cached static layers + dynamic canvas)

private struct GameSceneView: View {
    @Bindable var session: GameSession
    @Bindable var appState: AppState
    var size: CGSize
    var landscape: Bool
    var reduceMotion: Bool
    var carHidden: Bool
    var overview: ChallengeOverview?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        _ = session.frame // redraw every tick
        var snapshot = session.snapshot(sensorsEnabled: appState.sensorsEnabled)
        // Read here so toggling night mode in pause settings applies
        // the moment the sheet closes (this body re-runs on change).
        snapshot.night = appState.nightModeEnabled
        // Follow/near camera gets distance-falloff darkness; fit
        // keeps the uniform dim so the whole map stays readable.
        snapshot.nightFalloff = session.cameraMode == .follow
        snapshot.carHidden = carHidden
        if reduceMotion { snapshot.shake = .zero }
        let camera = makeCamera(snapshot: snapshot)
        let bg = Theme.color(hex: session.level.background)
            ?? Color(red: 0.28, green: 0.30, blue: 0.33)
        return ZStack {
            Theme.asphaltDeep
            bg.opacity(0.55)
            staticLayer(snapshot: snapshot, camera: camera, canopy: false)
            Canvas { context, _ in
                SceneRenderer.drawDynamic(context: context, snapshot: snapshot,
                                          camera: camera)
            }
            .frame(width: size.width, height: size.height)
            if session.hasCanopy {
                staticLayer(snapshot: snapshot, camera: camera, canopy: true)
            }
            if snapshot.night {
                // Darkness + light pools over everything (canopy too);
                // guides are redrawn inside drawNight. The static
                // raster underneath is the daytime one, untouched.
                Canvas { context, canvasSize in
                    SceneRenderer.drawNight(context: context, size: canvasSize,
                                            snapshot: snapshot, camera: camera)
                }
                .frame(width: size.width, height: size.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    private func makeCamera(snapshot: SceneSnapshot) -> SceneCamera {
        switch session.cameraMode {
        case .follow:
            // Web follow camera: locked to the car, nose-up, car below
            // centre so more road ahead is visible.
            return SceneCamera(
                centre: snapshot.carCentre,
                // Near view magnifies this (cameraZoom eases
                // 1<->2.4 in tick; fit mode never applies it).
                ppm: SceneCamera.followPPM(size: size, vehicle: session.vehicle) * session.cameraZoom,
                rotation: session.cameraRotation,
                screenCentre: CGPoint(x: size.width / 2,
                                      y: size.height / 2 + size.height * 0.12))
        case .fit:
            // Whole level between the controls; the collapsed top bar
            // only needs a slim strip now.
            let viewport: CGRect
            if let overview {
                viewport = overview.viewport
            } else if landscape {
                viewport = CGRect(x: 170, y: 6,
                                  width: max(120, size.width - 340),
                                  height: max(120, size.height - 12))
            } else {
                viewport = CGRect(x: 6, y: 64,
                                  width: max(120, size.width - 12),
                                  height: max(160, size.height - 64 - 190))
            }
            let b = session.level.bounds
            let margin = 0.55
            let ppm = min(Double(viewport.width) / (b.w + 2 * margin),
                          Double(viewport.height) / (b.h + 2 * margin))
            return SceneCamera(
                centre: Vec2(x: b.x + b.w / 2, y: b.y + b.h / 2), ppm: ppm,
                screenCentre: CGPoint(x: viewport.midX, y: viewport.midY))
        }
    }

    /// Static content rendered once (drawingGroup raster) and then only
    /// scaled/rotated/translated with the camera — no per-frame redraw
    /// of ground, speckles, walls or parked cars.
    private func staticLayer(snapshot: SceneSnapshot, camera: SceneCamera,
                             canopy: Bool) -> some View {
        let b = session.level.bounds
        let m = SceneRenderer.staticMargin
        let worldW = b.w + 2 * m
        let worldH = b.h + 2 * m
        // drawingGroup works in points; limit the actual pixel allocation
        // on 2x/3x displays, especially for a 140 m yard plus its canopy.
        let pixelCap = max(worldW, worldH) > 80 ? 4096.0 : 3072.0
        let ppm0 = min(32.0, pixelCap / (Double(displayScale) * max(worldW, worldH)))
        let key = ObjectIdentifier(session)
        // Canvas centre is the bounds centre; place it so the camera
        // transform maps world → screen exactly like the dynamic layer.
        let dx = (b.x + b.w / 2 - camera.centre.x) * camera.ppm
        let dy = (b.y + b.h / 2 - camera.centre.y) * camera.ppm
        let cosR = cos(camera.rotation)
        let sinR = sin(camera.rotation)
        let position = CGPoint(
            x: camera.screenCentre.x + snapshot.shake.width
                + CGFloat(dx * cosR - dy * sinR),
            y: camera.screenCentre.y + snapshot.shake.height
                + CGFloat(dx * sinR + dy * cosR))
        // Pin layout to the screen size, then offset from screen centre.
        // (.position() here measured from the ZStack's own bounds, which
        // the oversized static canvas itself had inflated — in portrait
        // that shifted the whole scene right with a black band on the
        // left. Frame+offset keeps the transform in screen coordinates,
        // identical to the dynamic Canvas, for both layers/modes.)
        return StaticSceneCanvas(key: key, level: session.level,
                                 scenario: session.scenario, ppm: ppm0,
                                 canopy: canopy,
                                 canvasSize: CGSize(width: worldW * ppm0,
                                                    height: worldH * ppm0))
            .equatable()
            .frame(width: size.width, height: size.height)
            .scaleEffect(CGFloat(camera.ppm / ppm0))
            .rotationEffect(.radians(camera.rotation))
            .offset(x: position.x - size.width / 2,
                    y: position.y - size.height / 2)
    }
}

/// Equatable so SwiftUI skips re-rendering the static canvas while the
/// camera transform (applied outside) changes every frame.
private struct StaticSceneCanvas: View, Equatable {
    var key: ObjectIdentifier
    var level: Level
    var scenario: Scenario
    var ppm: Double
    var canopy: Bool
    var canvasSize: CGSize

    nonisolated static func == (lhs: StaticSceneCanvas, rhs: StaticSceneCanvas) -> Bool {
        lhs.key == rhs.key && lhs.canopy == rhs.canopy && lhs.ppm == rhs.ppm
            && lhs.canvasSize == rhs.canvasSize
    }

    var body: some View {
        Canvas(opaque: !canopy) { context, size in
            let snapshot = SceneSnapshot(
                level: level, scenario: scenario,
                vehicle: Vehicles.byId(Vehicles.defaultId),
                carCentre: Vec2(x: 0, y: 0), carAngle: 0)
            SceneRenderer.drawStatic(context: context, size: size,
                                     snapshot: snapshot, ppm: ppm,
                                     canopy: canopy)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .drawingGroup(opaque: !canopy)
    }
}

// MARK: - HUD (collapsible top bar + camera toggle + driving controls)

private struct GameHUDView: View {
    @Bindable var session: GameSession
    @Bindable var appState: AppState
    var level: Level
    var landscape: Bool
    var size: CGSize
    var insets: EdgeInsets
    var onPause: () -> Void
    var onRestart: () -> Void
    @Binding var topExpanded: Bool
    @Binding var carHidden: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                topCluster
                Spacer(minLength: 0)
                // Top-right: wheel indicator only. Hidden when the
                // top panel is expanded in portrait (panel + cluster
                // overflow the width; landscape has room, so it
                // stays). Also hides in near view, where it moves
                // onto the car's windshield.
                if (landscape || !topExpanded) && controlWidth >= 292 {
                    if carHidden || !(appState.nearViewEnabled
                         && session.cameraMode == .follow) {
                        SteeringWheelIndicator(
                            session: session,
                            steeringMode: appState.steeringMode,
                            indicatorMode: appState.wheelIndicatorMode)
                            .transition(.opacity)
                    }
                }
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 6) {
                steeringControl
                Spacer(minLength: 4)
                pedals
            }
            .padding(.bottom, max(landscape ? 14 : 26, insets.bottom + 10))
        }
        // Safe-area aware: landscape side insets keep controls clear
        // of the Dynamic Island; portrait top inset clears it too.
        // Width pinned to the screen so fixed control sizes can never
        // inflate the root ZStack (the old black-band bug).
        .padding(.leading, insets.leading + (landscape ? 18 : 12))
        .padding(.trailing, insets.trailing + (landscape ? 18 : 12))
        .padding(.top, insets.top + (landscape ? 10 : 12))
        .frame(width: size.width, height: size.height,
               alignment: .topLeading)
    }

    // Collapsed: expand + camera + near-view + side-mirror +
    // invisible-car toggles.
    // Expanded: level/vehicle, live stats, pause/restart.
    private var nearViewActive: Bool {
        session.cameraMode == .follow && appState.nearViewEnabled
    }

    private var topCluster: some View {
        HStack(alignment: .top, spacing: controlWidth < 342 ? 2 : 7) {
            if topExpanded {
                expandedPanel
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                roundButton(systemImage: "chevron.down",
                            label: "a11y.expandTopBar") {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        topExpanded = true
                    }
                }
                .transition(.opacity)
            }
            // Hidden while expanded: panel + toggles overflow
            // portrait width and shove the bottom controls sideways.
            if !topExpanded {
                roundButton(systemImage: session.cameraMode == .follow
                                ? "scope" : "arrow.up.left.and.arrow.down.right",
                            label: "a11y.cameraMode") {
                    session.cameraMode = session.cameraMode == .follow ? .fit : .follow
                    if session.cameraMode == .follow { session.snapCamera() }
                }
                .transition(.opacity)
                // Near-view toggle, right of the camera toggle; same
                // hide-while-expanded rule as the camera toggle.
                roundButton(systemImage: nearViewActive
                                ? "minus.magnifyingglass"
                                : "plus.magnifyingglass",
                            label: "a11y.nearViewToggle",
                            active: nearViewActive) {
                    if session.cameraMode == .fit {
                        session.cameraMode = .follow
                        session.snapCamera()
                        appState.nearViewEnabled = true
                    } else {
                        appState.nearViewEnabled.toggle()
                    }
                }
                .accessibilityValue(nearViewActive
                    ? Text("a11y.on") : Text("a11y.off"))
                .transition(.opacity)
                // Side-mirror toggle, right of the near-view toggle; same
                // hide-while-expanded rule as the other toggles.
                roundButton(systemImage: "rectangle.split.2x1.fill",
                            label: "a11y.sideMirrorsToggle",
                            active: appState.sideMirrorsEnabled) {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        appState.sideMirrorsEnabled.toggle()
                    }
                }
                .accessibilityValue(appState.sideMirrorsEnabled
                    ? Text("a11y.on") : Text("a11y.off"))
                .transition(.opacity)
                // Invisible-car toggle, right of the side-mirror toggle;
                // hidden mode adds the windshield without changing settings.
                roundButton(systemImage: carHidden ? "eye.slash.fill" : "eye",
                            label: "a11y.carHiddenToggle",
                            active: carHidden) {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        carHidden.toggle()
                    }
                }
                .accessibilityValue(carHidden
                    ? Text("a11y.on") : Text("a11y.off"))
                .transition(.opacity)
            }
        }
    }

    private var expandedPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: level.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(verbatim: session.vehicle.label)
                        .font(.caption)
                        .opacity(0.75)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.shared.buttonTap()
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        topExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.headline)
                        .frame(width: 36, height: 36)
                        .contentShape(.circle)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("a11y.collapseTopBar")
            }
            HStack(spacing: 18) {
                hudStat(systemImage: "timer",
                        value: Format.time(session.displayElapsed),
                        label: "a11y.time")
                hudStat(systemImage: "car.side.fill",
                        value: String(session.displayCrashes), label: "a11y.crashes")
                hudStat(systemImage: "gauge.with.dots.needle.67percent",
                        value: String(session.displaySpeedKmh),
                        label: "a11y.speed")
            }
            HStack(spacing: 10) {
                panelButton(titleKey: "game.pause", systemImage: "pause.fill") {
                    onPause()
                }
                panelButton(titleKey: "game.restart",
                            systemImage: "arrow.counterclockwise") {
                    onRestart()
                }
            }
        }
        .foregroundStyle(Theme.paint)
        .padding(14)
        .frame(width: 276)
        .glassPanel(cornerRadius: 24)
    }

    private func roundButton(systemImage: String, label: LocalizedStringKey,
                             active: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            // 38pt visual disc inside a 44pt touch target (same
            // pattern as the editor top bar; .glass button style
            // would inflate the disc back up).
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(active ? Theme.accent : Theme.paint)
                .frame(width: 38, height: 38)
                .background {
                    // Active state (near view on): accent disc behind
                    // the glyph so on/off reads at a glance.
                    if active {
                        Circle().fill(Theme.accent.opacity(0.28))
                    }
                }
                .glassPanel(cornerRadius: 19)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func panelButton(titleKey: LocalizedStringKey, systemImage: String,
                             action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            Label(titleKey, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.glass)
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

    // Reserve space for both thumbs, including the extra touch margins
    // on button steering. Split View can be narrower than a small phone.
    private var controlWidth: CGFloat {
        size.width - insets.leading - insets.trailing - (landscape ? 36 : 24)
    }

    private var pedalWidth: CGFloat {
        min(landscape ? 76 : 68, max(44, (controlWidth - 48) / 4))
    }

    private var steeringWidth: CGFloat {
        max(88, controlWidth - 2 * pedalWidth - 26)
    }

    @ViewBuilder
    private var steeringControl: some View {
        // Buttons mode: tighter gap to the indicator bar offsets the
        // taller touch frame, keeping the column clear of the side
        // mirror window in landscape. Wheel mode unchanged.
        VStack(spacing: appState.steeringMode == .buttons ? 4 : 8) {
            switch appState.steeringMode {
            case .wheel:
                SteeringWheel(session: session, diameter: min(steeringWidth, landscape ? 142 : 132))
            case .buttons:
                SteerButtons(session: session, buttonSize: min((steeringWidth - 22) / 2, landscape ? 78 : 68))
            }
            // Subview reads displaySteer itself so angle changes redraw
            // only the bar (+ top-right wheel), not the whole HUD body.
            SteerIndicatorBar(session: session)
                .frame(width: min(steeringWidth, landscape ? 142 : 124))
        }
    }

    private var pedals: some View {
        HStack(alignment: .bottom, spacing: 10) {
            PedalButton(titleKey: "game.brakeReverse", systemImage: "arrow.down.to.line",
                        tint: Theme.danger, accessibilityLabel: "a11y.brakeReverse",
                        width: pedalWidth) {
                session.brakeHeld = $0
            }
            PedalButton(titleKey: "game.gas", systemImage: "arrow.up.to.line",
                        tint: Theme.go, accessibilityLabel: "a11y.gas",
                        width: pedalWidth) {
                session.gasHeld = $0
            }
        }
    }
}

/// Wrapper so `displaySteer` is read in this leaf view, keeping
/// per-frame steering updates out of the HUD body's observation set.
private struct SteerIndicatorBar: View {
    var session: GameSession

    var body: some View {
        SteerIndicator(steer: session.displaySteer, maxSteer: session.maxSteer)
    }
}

/// Near-view steering-wheel indicator sitting at the driver's seat
/// (left-hand drive, just behind the windshield), where the real
/// wheel is. Leaf view: it reads `session.frame` (and
/// the camera state) itself, so per-frame position updates redraw only
/// this wheel, never the HUD. It is not in the top bar, so the portrait
/// expanded-panel hiding rule does not apply to it.
private struct NearSteeringWheelIndicator: View {
    var session: GameSession
    var steeringMode: SteeringMode
    var indicatorMode: WheelIndicatorMode
    var size: CGSize
    var reduceMotion: Bool

    var body: some View {
        _ = session.frame // redraw every tick: the car/camera move
        // Same follow-camera transform as GameSceneView.makeCamera:
        // car centre lands below screen centre, nose-up rotation.
        let ppm = SceneCamera.followPPM(size: size, vehicle: session.vehicle) * session.cameraZoom
        let shake = reduceMotion ? CGSize.zero : session.shake
        let centre = CGPoint(x: size.width / 2 + shake.width,
                             y: size.height / 2 + size.height * 0.12
                                + shake.height)
        // Driver's seat (left-hand drive): just behind the windshield,
        // offset to the car's left — not the body centre. The wheel
        // stays fully inside the body outline: its left edge sits a
        // couple of points inside the car's left flank.
        let heading = session.carAngle + session.cameraRotation
        let carWidthPx = CGFloat(session.vehicle.width * ppm)
        // ~44% of the car's on-screen width, clamped readable/sane
        // and never wider than the body itself.
        let diameter = min(96, min(carWidthPx - 4,
                                   max(30, carWidthPx * 0.44)))
        let forward = session.vehicle.length * 0.17 * ppm
        let leftOffset = max(0, carWidthPx / 2 - diameter / 2 - 2)
        // Screen heading vector + left normal (y-down coords).
        let hx = cos(heading), hy = sin(heading)
        let lx = sin(heading), ly = -cos(heading)
        let point = CGPoint(
            x: centre.x + CGFloat(hx * forward) + CGFloat(lx) * leftOffset,
            y: centre.y + CGFloat(hy * forward) + CGFloat(ly) * leftOffset)
        return SteeringWheelIndicator(
            session: session, steeringMode: steeringMode,
            indicatorMode: indicatorMode, diameter: diameter,
            // Align the wheel's top marker with the car's nose.
            baseRotation: heading + .pi / 2)
            .position(point)
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
    }
}
