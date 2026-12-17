import Foundation
import Observation

/// One attempt at one level: owns the GameEngine, fixed-step accumulator,
/// held-input state, transient effects (crash markers, shake, stage toast)
/// and the success result. Views only read state and set input flags.
@MainActor
@Observable
final class GameSession {
    let level: Level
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
    private(set) var crashMarkers: [CrashMarker] = []
    private(set) var shake: CGSize = .zero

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
    private static let steerRate: Double = Dynamics.steerRate

    private var lastTick: Date?
    private var accumulator: Double = 0
    private var elapsedWall: Double = 0
    private var shakeMagnitude: Double = 0
    @ObservationIgnored private weak var appState: AppState?
    /// Editor playtests do not write best records.
    var recordsEnabled = true

    init(level: Level, source: LevelSource, appState: AppState) {
        self.level = level
        self.source = source
        self.vehicle = appState.vehicle
        self.appState = appState
        let scenario = ScenarioBuilder.build(level, vehicle: appState.vehicle)
        self.scenario = scenario
        self.engine = GameEngine(scenario: scenario, vehicle: appState.vehicle)
    }

    // MARK: Derived state for HUD / renderer

    var maxSteer: Double { vehicle.maxSteerDeg * .pi / 180 }
    var elapsed: Double { engine.elapsed }
    var crashes: Int { engine.crashes }
    var speedKmh: Double { engine.speed * 3.6 }
    var finished: Bool { result != nil || engine.finished }

    var carCentre: Vec2 { engine.bodyCenter }

    var braking: Bool { engine.braking }
    var reversing: Bool { engine.speed < -0.05 || (brakeHeld && engine.speed <= 0.05) }

    func snapshot(sensorsEnabled: Bool) -> SceneSnapshot {
        SceneSnapshot(level: level, scenario: scenario, vehicle: vehicle,
                      carCentre: carCentre, carAngle: engine.pose.theta,
                      braking: braking, reversing: reversing,
                      sensors: engine.sensors, showSensors: sensorsEnabled,
                      predictedPath: finished ? []
                          : engine.predictedWheelPaths(forward: engine.lastDir >= 0),
                      targets: engine.stageTargets,
                      holdProgress: engine.holdProgress,
                      inTarget: engine.isInTarget,
                      crashMarkers: crashMarkers, time: elapsedWall, shake: shake)
    }

    // MARK: Lifecycle

    func setPaused(_ value: Bool) {
        paused = value
        lastTick = nil
        accumulator = 0
        if value { clearInputs() }
        SoundEngine.shared.setActive(!value && !finished)
    }

    func restart() {
        engine.reset()
        result = nil
        isNewBest = false
        crashMarkers = []
        shake = .zero
        shakeMagnitude = 0
        accumulator = 0
        lastTick = nil
        clearInputs()
        wheelAngle = 0
        paused = false
        SoundEngine.shared.setActive(true)
        frame += 1
    }

    func clearInputs() {
        gasHeld = false
        brakeHeld = false
        steerLeftHeld = false
        steerRightHeld = false
        wheelDragging = false
    }

    // MARK: Fixed-step loop (driven by TimelineView dates)

    func tick(now: Date, steeringMode: SteeringMode, sensorsEnabled: Bool) {
        frame += 1
        guard let last = lastTick else { lastTick = now; return }
        let dt = min(0.1, max(0, now.timeIntervalSince(last)))
        lastTick = now
        guard !paused, !finished else { return }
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

        updateAudio(sensorsEnabled: sensorsEnabled)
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
            if steerLeftHeld { delta -= Self.steerRate * Self.step }
            if steerRightHeld { delta += Self.steerRate * Self.step }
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
        case .success(let stars, let time, let crashes):
            result = (stars, time, crashes, engine.reversals)
            clearInputs()
            Haptics.shared.success()
            SoundEngine.shared.success()
            SoundEngine.shared.setActive(false)
            if let appState, recordsEnabled {
                isNewBest = appState.saveRecord(
                    levelId: level.id, vehicleId: vehicle.id,
                    candidate: BestRecord(time: time, crashes: crashes, stars: stars,
                                          reversals: engine.reversals))
            }
        }
    }

    private func updateAudio(sensorsEnabled: Bool) {
        let maxSpeed = engine.speed >= 0 ? Dynamics.maxFwd : Dynamics.maxRev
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
            sensorDistance: distance)
    }
}
