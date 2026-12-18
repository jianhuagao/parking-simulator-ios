import Foundation
import Observation

/// One attempt at one level: owns the GameEngine, fixed-step accumulator,
/// held-input state, transient effects (crash markers, shake, stage toast)
/// and the success result. Views only read state and set input flags.
@MainActor
@Observable
final class GameSession {
    let level: Level
    /// Sound activation token: this session owns its share of the
    /// shared SoundEngine, so a level swap can't silence the next level.
    let soundOwner = UUID()
    let source: LevelSource
    let vehicle: Vehicle
    let scenario: Scenario

    private(set) var engine: GameEngine
    private(set) var frame: Int = 0 // bumped every tick to redraw the Canvas
    private(set) var paused = false
    private(set) var result: (stars: Int, time: Double, crashes: Int, reversals: Int)?
    private(set) var isNewBest = false
    private(set) var stageToastUntil: Date?
    private(set) var stageHint: String?
    /// Articulation warning toast + jackknife failure state.
    private(set) var foldToastUntil: Date?
    private(set) var jackknifed = false
    private(set) var displayFoldDeg: Int = 0

    // 科目二 exam (source == .exam): judge + published exam state.
    private(set) var examJudge: ExamJudge?
    private(set) var examScore = 100
    private(set) var examPhase: ExamJudge.Phase = .reverseRightIn
    private(set) var examTimeRemaining: Double?
    private(set) var examToast: String?
    private(set) var examToastUntil: Date?
    private(set) var examResult: (score: Int, passed: Bool,
                                   failReason: ExamFailReason?,
                                   deductions: [ExamDeduction])?
    private(set) var examIsNewBest = false
    private(set) var crashMarkers: [CrashMarker] = []
    private(set) var shake: CGSize = .zero

    // Throttled HUD values: updated only when the displayed value changes,
    // so the HUD subtree does not re-render (or re-format strings) at 60 Hz.
    private(set) var displayElapsed: Double = 0 // 0.1 s resolution
    private(set) var displaySpeedKmh: Int = 0
    private(set) var displayCrashes: Int = 0
    private(set) var displaySteer: Double = 0

    /// Follow-camera rotation (radians), eased toward nose-up in tick.
    private(set) var cameraRotation: Double = 0
    /// Follow-camera zoom multiplier (1 = normal, nearViewZoom = near
    /// view), eased in tick so toggling never snaps the scene.
    private(set) var cameraZoom: Double = 1
    /// Near-view magnification: a bit over double, so the car reads
    /// large without losing the bay mouth from the frame.
    static let nearViewZoom = 2.4
    /// Large vehicles are already pulled back; a gentler near zoom
    /// keeps the tail and bay mouth in frame.
    var nearZoom: Double {
        if vehicle.id == "semi" { return 1.35 }
        return vehicle.vehicleClass == .large ? 1.7 : Self.nearViewZoom
    }
    /// Reverse-camera window visibility (0...1), eased in tick toward
    /// reversing && setting on, so the window slides/fades instead of
    /// popping when the brake-reverse pedal is pressed or released.
    private(set) var reverseCameraVisibility: Double = 0

    // Held inputs (set by HUD controls).
    var gasHeld = false
    var brakeHeld = false
    var steerLeftHeld = false
    var steerRightHeld = false
    /// Steering-wheel visual angle in radians (clamped to ±wheelLock).
    /// In wheel mode this maps linearly onto the front-wheel angle.
    var wheelAngle: Double = 0
    var wheelDragging = false

    static let wheelLock: Double = 2.35 // ~135 degrees of wheel travel
    private static let step: Double = 1.0 / 60.0
    /// Button steering winds at the vehicle's own profile rate
    /// (large/articulated slower); it used to always use the car
    /// 60°/s, which made outfits twitchy on button corrections.
    private var buttonSteerRate: Double {
        Dynamics.profile(for: vehicle).steerRate
    }

    private var lastTick: Date?
    private var accumulator: Double = 0
    // Predicted-path cache: recomputed only when pose/steer/direction move.
    private var predictedCache: [[Vec2]] = []
    private var predictedKey: (x: Double, y: Double, theta: Double,
                               steer: Double, forward: Bool,
                               trailerTheta: Double)?
    private var elapsedWall: Double = 0
    private var shakeMagnitude: Double = 0
    @ObservationIgnored private weak var appState: AppState?
    /// Editor playtests do not write best records.
    var recordsEnabled = true
    /// Random maps count one clear per generated map, not per retry.
    private var randomClearCounted = false

    init(level: Level, source: LevelSource, appState: AppState) {
        self.level = level
        self.source = source
        // Vehicle resolves by the level's family: a large map always
        // drives the selected large vehicle, never the car selection.
        let vehicle = appState.vehicle(for: level.mapType)
        self.vehicle = vehicle
        self.appState = appState
        let scenario = ScenarioBuilder.build(level, vehicle: vehicle)
        self.scenario = scenario
        self.engine = GameEngine(scenario: scenario, vehicle: vehicle)
        if source == .exam {
            // Same generator + vehicle as AppState.startExam, so the
            // judge geometry matches the rendered course exactly
            // (ground labels live only in the level scenery).
            examJudge = ExamJudge(course: ExamCourse.generate(
                vehicle: vehicle))
            examTimeRemaining = examJudge?.timeRemaining
        }
        self.cameraRotation = -engine.pose.theta - .pi / 2
        // Start at the target zoom: entering a level is not a transition.
        self.cameraZoom = appState.nearViewEnabled
            && appState.cameraMode == .follow ? nearZoom : 1
    }

    /// Jump the follow camera straight to nose-up (start / restart /
    /// switching back to follow mode) instead of easing across the map.
    func snapCamera() {
        cameraRotation = -engine.pose.theta - .pi / 2
    }

    // MARK: Derived state for HUD / renderer

    var maxSteer: Double { vehicle.maxSteerDeg * .pi / 180 }
    var elapsed: Double { engine.elapsed }
    var crashes: Int { engine.crashes }
    var speedKmh: Double { engine.speed * 3.6 }
    var finished: Bool {
        result != nil || engine.finished || examResult != nil || jackknifed
    }

    var carCentre: Vec2 { engine.bodyCenter }
    var carAngle: Double { engine.pose.theta }

    var braking: Bool { engine.braking }
    var reversing: Bool { engine.speed < -0.05 || (brakeHeld && engine.speed <= 0.05) }

    func snapshot(sensorsEnabled: Bool) -> SceneSnapshot {
        var snap = SceneSnapshot(level: level, scenario: scenario, vehicle: vehicle,
                      carCentre: carCentre, carAngle: engine.pose.theta,
                      braking: braking, reversing: reversing,
                      steer: engine.steer,
                      sensors: engine.sensors, showSensors: sensorsEnabled,
                      predictedPath: finished ? [] : predictedPaths(),
                      targets: examGuideTargets() ?? engine.stageTargets,
                      holdProgress: engine.holdProgress,
                      inTarget: engine.isInTarget,
                      crashMarkers: crashMarkers, time: elapsedWall, shake: shake)
        snap.setTrailer(state: engine.articulatedState)
        snap.predictedTrailerPath = finished ? []
            : engine.predictedTrailerPaths(forward: engine.lastDir >= 0)
        return snap
    }

    /// Exam guide target for the current phase (the engine's own stage
    /// target is a dummy off-map; the judge decides completion).
    private func examGuideTargets() -> [TargetSpec]? {
        guard let judge = examJudge, examResult == nil else { return nil }
        let guide = judge.guide
        let rect = guide.rect
        // Target w runs along the heading, h across it.
        let vertical = abs(sin(guide.heading)) > 0.5
        return [TargetSpec(Target(
            x: rect.centre.x, y: rect.centre.y,
            w: vertical ? rect.height : rect.width,
            h: vertical ? rect.width : rect.height,
            angle: guide.heading, headings: [guide.heading], tol: 10))]
    }

    private func predictedPaths() -> [[Vec2]] {
        let key = (x: engine.pose.x, y: engine.pose.y, theta: engine.pose.theta,
                   steer: engine.steer, forward: engine.lastDir >= 0,
                   trailerTheta: engine.trailerTheta)
        if let old = predictedKey, old == key { return predictedCache }
        predictedKey = key
        predictedCache = engine.predictedWheelPaths(forward: key.forward)
        return predictedCache
    }

    // MARK: Lifecycle

    func setPaused(_ value: Bool) {
        paused = value
        lastTick = nil
        accumulator = 0
        if value { clearInputs() }
        SoundEngine.shared.setActive(!value && !finished, owner: soundOwner)
    }

    func restart() {
        engine.reset()
        examJudge?.reset()
        examScore = 100
        examPhase = .reverseRightIn
        examTimeRemaining = examJudge?.timeRemaining
        examToast = nil
        examToastUntil = nil
        examResult = nil
        examIsNewBest = false
        result = nil
        isNewBest = false
        jackknifed = false
        foldToastUntil = nil
        displayFoldDeg = 0
        crashMarkers = []
        shake = .zero
        shakeMagnitude = 0
        accumulator = 0
        lastTick = nil
        clearInputs()
        wheelAngle = 0
        paused = false
        displayElapsed = 0
        displaySpeedKmh = 0
        displayCrashes = 0
        displaySteer = 0
        reverseCameraVisibility = 0
        predictedKey = nil
        snapCamera()
        SoundEngine.shared.setActive(true, owner: soundOwner)
        frame += 1
    }

    func clearInputs() {
        gasHeld = false
        brakeHeld = false
        steerLeftHeld = false
        steerRightHeld = false
        wheelDragging = false
    }

    // MARK: Fixed-step loop (driven by CADisplayLink, see GameView)

    func tick(now: Date, steeringMode: SteeringMode, sensorsEnabled: Bool) {
        // Paused/finished: no state changes, so no redraws either.
        guard !paused, !finished else { lastTick = nil; return }
        frame += 1
        guard let last = lastTick else { lastTick = now; return }
        let dt = min(0.1, max(0, now.timeIntervalSince(last)))
        lastTick = now
        elapsedWall += dt

        // Steering wheel springs back to centre when released.
        if steeringMode == .wheel, !wheelDragging, wheelAngle != 0 {
            let decay = exp(-dt * 7)
            wheelAngle *= decay
            if abs(wheelAngle) < 0.002 { wheelAngle = 0 }
        }

        accumulator += dt
        var steps = 0
        while accumulator >= Self.step, steps < 6 {
            accumulator -= Self.step
            steps += 1
            let events = engine.step(input: currentInput(mode: steeringMode), dt: Self.step)
            for event in events { handle(event) }
            if let judge = examJudge {
                for event in judge.update(pose: engine.pose, speed: engine.speed,
                                          dt: Self.step) {
                    handleExam(event)
                }
            }
            if finished { break }
        }
        if steps == 6 { accumulator = 0 } // drop backlog after a hitch

        // Age crash markers and decay shake.
        for i in crashMarkers.indices { crashMarkers[i].age += dt }
        crashMarkers.removeAll { $0.age > 1.2 }
        if shakeMagnitude > 0.1 {
            shakeMagnitude *= exp(-dt * 9)
            shake = CGSize(width: Double.random(in: -shakeMagnitude...shakeMagnitude),
                           height: Double.random(in: -shakeMagnitude...shakeMagnitude))
        } else {
            shake = .zero
        }

        // Follow camera: position locks to the car in the view; rotation
        // eases toward nose-up (web updateCamera, dt*8).
        let targetRotation = -engine.pose.theta - .pi / 2
        cameraRotation += Geometry.wrapAngle(targetRotation - cameraRotation)
            * min(1, dt * 8)

        // Near-view zoom eases toward its target (nearViewZoom in
        // follow mode, 1x otherwise); assigned only while actually
        // moving so views observing it are not invalidated at rest.
        let zoomTarget = (appState?.nearViewEnabled == true
                          && appState?.cameraMode == .follow)
            ? nearZoom : 1.0
        if cameraZoom != zoomTarget {
            cameraZoom += (zoomTarget - cameraZoom) * min(1, dt * 5)
            if abs(zoomTarget - cameraZoom) < 0.002 { cameraZoom = zoomTarget }
        }

        // Reverse-camera window eases in/out with the reversing state
        // (and the setting, so toggling it mid-reverse fades too);
        // assigned only while actually moving, like cameraZoom.
        let reverseTarget = (reversing
                             && appState?.reverseCameraEnabled == true)
            ? 1.0 : 0.0
        if reverseCameraVisibility != reverseTarget {
            reverseCameraVisibility += (reverseTarget - reverseCameraVisibility)
                * min(1, dt * 7)
            if abs(reverseTarget - reverseCameraVisibility) < 0.01 {
                reverseCameraVisibility = reverseTarget
            }
        }

        // Throttled HUD values (only assign on change).
        let elapsed10 = (engine.elapsed * 10).rounded() / 10
        if elapsed10 != displayElapsed { displayElapsed = elapsed10 }
        let kmh = Int(abs(engine.speed * 3.6).rounded())
        if kmh != displaySpeedKmh { displaySpeedKmh = kmh }
        if engine.crashes != displayCrashes { displayCrashes = engine.crashes }
        let fold = Int(engine.foldDeg.rounded())
        if fold != displayFoldDeg { displayFoldDeg = fold }
        if abs(engine.steer - displaySteer) > 0.001 { displaySteer = engine.steer }
        if let judge = examJudge {
            if judge.score != examScore { examScore = judge.score }
            if judge.phase != examPhase { examPhase = judge.phase }
            let remaining = judge.timeRemaining.map { ($0 * 10).rounded() / 10 }
            if remaining != examTimeRemaining { examTimeRemaining = remaining }
        }

        updateAudio(sensorsEnabled: sensorsEnabled)
    }

    func expireExamToast() {
        if let until = examToastUntil, until <= Date() {
            examToastUntil = nil
            examToast = nil
        }
    }

    func expireFoldToast() {
        if let until = foldToastUntil, until <= Date() {
            foldToastUntil = nil
        }
    }

    func expireStageToast() {
        if let until = stageToastUntil, until <= Date() {
            stageToastUntil = nil
            stageHint = nil
        }
    }

    private func currentInput(mode: SteeringMode) -> DriveInput {
        switch mode {
        case .wheel:
            let target = (wheelAngle / Self.wheelLock) * maxSteer
            return DriveInput(throttle: gasHeld ? 1 : 0,
                              brake: brakeHeld ? 1 : 0,
                              steerTarget: target,
                              steerDelta: 0)
        case .buttons:
            var delta = 0.0
            if steerLeftHeld { delta -= buttonSteerRate * Self.step }
            if steerRightHeld { delta += buttonSteerRate * Self.step }
            return DriveInput(throttle: gasHeld ? 1 : 0,
                              brake: brakeHeld ? 1 : 0,
                              steerTarget: nil,
                              steerDelta: delta)
        }
    }

    private func handle(_ event: GameEvent) {
        switch event {
        case .crash(let intensity):
            Haptics.shared.crash(intensity: intensity)
            SoundEngine.shared.bump(intensity: intensity)
            crashMarkers.append(CrashMarker(position: engine.lastCrashContacts.first?.point ?? carCentre))
            if crashMarkers.count > 6 { crashMarkers.removeFirst() }
            shakeMagnitude = min(7, 1.5 + intensity * 2.2)
        case .sensorTick(let level):
            Haptics.shared.sensorTick(level: level)
        case .stageComplete(let index):
            Haptics.shared.stageComplete()
            stageHint = scenario.stageHints.indices.contains(index)
                ? scenario.stageHints[index] : nil
            stageToastUntil = Date().addingTimeInterval(2.6)
        case .articulationWarning:
            Haptics.shared.crash(intensity: 1.0)
            foldToastUntil = Date().addingTimeInterval(2.4)
        case .jackknifeFailed:
            jackknifed = true
            clearInputs()
            Haptics.shared.crash(intensity: 2.5)
            SoundEngine.shared.setActive(false, owner: soundOwner)
        case .success(let stars, let time, let crashes):
            result = (stars, time, crashes, engine.reversals)
            clearInputs()
            Haptics.shared.success()
            SoundEngine.shared.success()
            SoundEngine.shared.setActive(false, owner: soundOwner)
            if source == .random {
                if !randomClearCounted {
                    randomClearCounted = true
                    appState?.recordRandomClear()
                }
            } else if let appState, recordsEnabled {
                isNewBest = appState.saveRecord(
                    levelId: level.id, vehicleId: vehicle.id,
                    candidate: BestRecord(time: time, crashes: crashes, stars: stars,
                                          reversals: engine.reversals))
            }
        }
    }

    private func handleExam(_ event: ExamEvent) {
        guard let judge = examJudge else { return }
        switch event {
        case .deduction(let deduction):
            Haptics.shared.crash(intensity: 1.2)
            examToast = String(localized: "exam.deduct.parallelLine")
            examToastUntil = Date().addingTimeInterval(2.2)
        case .phaseComplete:
            Haptics.shared.stageComplete()
            examPhase = judge.phase
        case .failed(let reason, let score):
            finishExam(score: score, passed: false, failReason: reason)
        case .finished(let score, let passed):
            finishExam(score: score, passed: passed, failReason: nil)
        }
    }

    private func finishExam(score: Int, passed: Bool,
                            failReason: ExamFailReason?) {
        guard let judge = examJudge, examResult == nil else { return }
        examResult = (score, passed, failReason, judge.deductions)
        examScore = score
        clearInputs()
        SoundEngine.shared.setActive(false, owner: soundOwner)
        if passed {
            Haptics.shared.success()
            SoundEngine.shared.success()
        } else {
            Haptics.shared.crash(intensity: 2)
        }
        // Best score counts completed exams (pass or below-80 finish);
        // an immediate fail is not a comparable score.
        if failReason == nil {
            examIsNewBest = appState?.recordExamScore(score) ?? false
        }
    }

    private func updateAudio(sensorsEnabled: Bool) {
        let dyn = Dynamics.profile(for: vehicle)
        let maxSpeed = engine.speed >= 0 ? dyn.maxFwd : dyn.maxRev
        var distance = Double.infinity
        if sensorsEnabled, engine.sensors.count >= 6 {
            let front = engine.sensors[0..<3].compactMap { $0 }.min() ?? .infinity
            let rear = engine.sensors[3..<6].compactMap { $0 }.min() ?? .infinity
            distance = engine.speed >= 0 ? front : rear
            if SoundEngine.sensorLevel(min(front, rear)) == 4 {
                distance = min(front, rear)
            }
        }
        SoundEngine.shared.update(
            speedFrac: min(1, abs(engine.speed) / maxSpeed),
            throttle: (gasHeld || brakeHeld) && !braking ? 1 : 0,
            sensorDistance: distance,
            pitchScale: vehicle.vehicleClass == .large ? 0.62 : 1.0)
    }
}
