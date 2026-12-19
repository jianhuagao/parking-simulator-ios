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

    let engine: GameEngine
    let hasCanopy: Bool
    private(set) var cameraFrame = 0
    private var radarWasEnabled = true
    private(set) var frame: Int = 0 // bumped every tick to redraw the Canvas
    private(set) var paused = false
    private(set) var result: (stars: Int, time: Double, crashes: Int, reversals: Int)?
    private(set) var isNewBest = false
    private(set) var stageToastUntil: Date?
    private(set) var stageHint: String?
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
        vehicle.vehicleClass == .large ? 1.7 : Self.nearViewZoom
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
    private static let step = SimulationClock.step
    /// Button steering winds at the vehicle's own profile rate
    /// (large vehicles slower than the car's 60°/s).
    private var buttonSteerRate: Double {
        Dynamics.profile(for: vehicle).steerRate
    }

    @ObservationIgnored private var clock = SimulationClock()
    // Predicted-path cache: recomputed only when pose/steer/direction move.
    @ObservationIgnored private var predictedCache: [[Vec2]] = []
    @ObservationIgnored private var predictedKey: (x: Double, y: Double, theta: Double,
                               steer: Double, forward: Bool)?
    @ObservationIgnored private var elapsedWall: Double = 0
    @ObservationIgnored private var shakeMagnitude: Double = 0
    @ObservationIgnored private weak var appState: AppState?
    /// Editor playtests do not write best records.
    var recordsEnabled = true
    private(set) var parkingScore: ParkingScore?
    private var lotCamera: CameraMode?
    var cameraMode: CameraMode {
        get { lotCamera ?? appState?.cameraMode ?? .follow }
        set {
            if lotCamera != nil { lotCamera = newValue }
            else { appState?.cameraMode = newValue }
        }
    }
    var leftMirror: CGPoint?
    var rightMirror: CGPoint?
    let unaided: Bool
    private(set) var stageNumber = 0

    init(level: Level, source: LevelSource, appState: AppState) {
        self.level = level
        self.hasCanopy = level.items.contains { $0.type == "tree" }
            || level.scenery?.contains { $0.layer == "top" } == true
        self.source = source
        // Vehicle resolves by the level's family: a large map always
        // drives the selected large vehicle, never the car selection.
        unaided = source == .random && appState.challenge.unaided
        let vehicle = (source == .random ? appState.challengeVehicle : nil)
            ?? appState.vehicle(for: level.mapType)
        self.vehicle = vehicle
        self.appState = appState
        let scenario = ScenarioBuilder.build(level, vehicle: vehicle)
        self.scenario = scenario
        self.engine = GameEngine(scenario: scenario, vehicle: vehicle)
        if source == .random && level.group == "parkingLot" { lotCamera = .fit }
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
            && cameraMode == .follow ? nearZoom : 1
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
        result != nil || engine.finished || examResult != nil
    }

    var carCentre: Vec2 { engine.bodyCenter }
    var carAngle: Double { engine.pose.theta }

    var braking: Bool { engine.braking }
    var reversing: Bool {
        engine.speed < -0.05 || (brakeHeld && !gasHeld && engine.speed <= 0.05)
    }

    func snapshot(sensorsEnabled: Bool, auxiliary: Bool = false) -> SceneSnapshot {
        SceneSnapshot(level: level, scenario: scenario, vehicle: vehicle,
                      carCentre: carCentre, carAngle: engine.pose.theta,
                      braking: braking, reversing: reversing,
                      steer: engine.steer,
                      sensors: engine.sensors, showSensors: sensorsEnabled && !unaided, showGuides: !unaided,
                      predictedPath: auxiliary || unaided || finished ? [] : predictedPaths(),
                      targets: examGuideTargets() ?? engine.stageTargets,
                      holdProgress: engine.holdProgress,
                      inTarget: engine.isInTarget,
                      crashMarkers: auxiliary ? [] : crashMarkers,
                      time: auxiliary ? 0 : elapsedWall, shake: auxiliary ? .zero : shake)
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
                   steer: engine.steer, forward: engine.lastDir >= 0)
        if let old = predictedKey, old == key { return predictedCache }
        predictedKey = key
        predictedCache = engine.predictedWheelPaths(forward: key.forward)
        return predictedCache
    }

    // MARK: Lifecycle

    func setPaused(_ value: Bool) {
        paused = value
        clock = SimulationClock()
        if value { clearInputs() }
        SoundEngine.shared.setActive(!value && !finished, owner: soundOwner)
    }

    func restart() {
        parkingScore = nil
        leftMirror = nil
        rightMirror = nil
        if source == .random { appState?.challenge.abandon() }
        stageNumber = 0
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
        crashMarkers = []
        shake = .zero
        shakeMagnitude = 0
        clock = SimulationClock()
        stageToastUntil = nil
        stageHint = nil
        elapsedWall = 0
        cameraFrame += 1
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

    func tick(now: Double, steeringMode: SteeringMode, sensorsEnabled requested: Bool) {
        let sensorsEnabled = requested && !unaided
        guard !paused, !finished else { return }
        let count = clock.advance(to: now)
        guard count > 0 else { return }
        let previousPose = engine.pose
        let previousSteer = engine.steer
        let previousStage = engine.stageIndex
        let previousPhase = examPhase
        var steps = 0
        for _ in 0..<count {
            steps += 1
            // Apply spring return per physics step, including catch-up frames.
            if steeringMode == .wheel, !wheelDragging, wheelAngle != 0 {
                wheelAngle *= exp(-Self.step * 7)
                if abs(wheelAngle) < 0.002 { wheelAngle = 0 }
            }
            let events = engine.step(input: currentInput(mode: steeringMode),
                                     dt: Self.step, sensorsEnabled: sensorsEnabled)
            for event in events { handle(event) }
            if let judge = examJudge {
                for event in judge.update(pose: engine.pose, speed: engine.speed,
                                          dt: Self.step) {
                    handleExam(event)
                }
            }
            if finished { break }
        }
        let dt = Double(steps) * Self.step
        elapsedWall += dt
        frame += 1
        // Mirrors don't use the animated parking lines or impact effects.
        if radarWasEnabled != sensorsEnabled || previousPose != engine.pose || previousSteer != engine.steer
            || previousStage != engine.stageIndex || previousPhase != (examJudge?.phase ?? previousPhase) {
            radarWasEnabled = sensorsEnabled
            cameraFrame += 1
        }

        // Age crash markers and decay shake.
        for i in crashMarkers.indices { crashMarkers[i].age += dt }
        crashMarkers.removeAll { $0.age > 1.2 }
        if shakeMagnitude > 0.1 {
            shakeMagnitude *= exp(-dt * 9)
            shake = CGSize(width: Double.random(in: -shakeMagnitude...shakeMagnitude),
                           height: Double.random(in: -shakeMagnitude...shakeMagnitude))
        } else if shake != .zero {
            shake = .zero
        }

        // Follow camera: position locks to the car in the view; rotation
        // eases toward nose-up (web updateCamera, dt*8).
        let targetRotation = -engine.pose.theta - .pi / 2
        let rotationDelta = Geometry.wrapAngle(targetRotation - cameraRotation)
        if abs(rotationDelta) > 0.00001 {
            cameraRotation += rotationDelta * (1 - exp(-dt * 8))
        }

        // Near-view zoom eases toward its target (nearViewZoom in
        // follow mode, 1x otherwise); assigned only while actually
        // moving so views observing it are not invalidated at rest.
        let zoomTarget = (appState?.nearViewEnabled == true
                          && cameraMode == .follow)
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
        if abs(engine.steer - displaySteer) > 0.001 { displaySteer = engine.steer }
        if let judge = examJudge {
            if judge.score != examScore { examScore = judge.score }
            if judge.phase != examPhase { examPhase = judge.phase }
            let remaining = judge.timeRemaining.map { ($0 * 10).rounded() / 10 }
            if remaining != examTimeRemaining { examTimeRemaining = remaining }
        }

        if !finished { updateAudio(sensorsEnabled: sensorsEnabled) }
    }

    func expireExamToast() {
        if let until = examToastUntil, until <= Date() {
            examToastUntil = nil
            examToast = nil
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
            stageNumber = index
            Haptics.shared.stageComplete()
            stageHint = scenario.stageHints.indices.contains(index)
                ? scenario.stageHints[index] : nil
            stageToastUntil = Date().addingTimeInterval(2.6)
        case .success(let stars, let time, let crashes):
            result = (stars, time, crashes, engine.reversals)
            clearInputs()
            Haptics.shared.success()
            SoundEngine.shared.success()
            SoundEngine.shared.setActive(false, owner: soundOwner)
            if source == .random {
                parkingScore = ParkingScore.result(for: engine)
                var record = BestRecord(time: time, crashes: crashes, stars: stars,
                                        reversals: engine.reversals)
                record.parkingPoints = parkingScore?.points
                isNewBest = appState?.recordRandomClear(level: level, driver: vehicle,
                                                        result: record) ?? false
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
        case .deduction:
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
        SoundEngine.shared.update(
            speedFrac: min(1, abs(engine.speed) / maxSpeed),
            throttle: (gasHeld != brakeHeld) && !braking ? 1 : 0,
            warningLevel: sensorsEnabled ? engine.warningLevel : 0,
            pitchScale: vehicle.vehicleClass == .large ? 0.62 : 1.0)
    }
}
