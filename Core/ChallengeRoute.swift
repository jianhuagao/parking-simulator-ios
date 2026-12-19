import Foundation

/// One wheel setting, full pedal, coast to rest. Both the path construction
/// and the independent GameEngine replay use these integer input durations.
struct ChallengeStroke: Sendable {
    let distance: Double
    let steering: Double
    let powered: Int
    let coasting: Int
    let winding: Int
    var gear: Int { distance > 0 ? 1 : -1 }
    static let dt = 1.0 / 60

    init(vehicle: Vehicle, length: Double, yaw: Double, gear: Int) {
        let profile = Dynamics.profile(for: vehicle)
        let cap = gear > 0 ? profile.maxFwd : profile.maxRev
        let dv = profile.coast * Self.dt
        var v = 0.0, travel = 0.0, frames = 0
        // First frame count whose full acceleration + coast covers the
        // requested length. Round UP to keep the steering angle attainable.
        repeat {
            v = min(cap, v + profile.accel * Self.dt)
            travel += v * Self.dt
            frames += 1
            let n = floor(v / dv)
            if travel + (v * n - dv * n * (n + 1) / 2) * Self.dt >= length { break }
        } while frames < 2400
        powered = frames
        frames = 0
        while v > 0 {
            v = max(0, v - dv)
            travel += v * Self.dt
            frames += 1
        }
        coasting = frames
        let ds = Double(gear) * travel
        distance = ds
        steering = atan(yaw * vehicle.wheelbase / ds)
        winding = Int(ceil(2 * vehicle.maxSteer / (profile.steerRate * Self.dt))) + 1
    }

    func replay(on engine: GameEngine) -> Bool {
        let rest = DriveInput(steerTarget: steering)
        let drive = DriveInput(throttle: gear == 1 ? 1 : 0, brake: gear == -1 ? 1 : 0,
                               steerTarget: steering)
        for frame in 0..<(winding + powered + coasting) {
            if engine.finished { break }
            let pressed = frame >= winding && frame < winding + powered
            engine.step(input: pressed ? drive : rest, dt: Self.dt, sensorsEnabled: false)
            if engine.crashes > 0 || Task.isCancelled { return false }
        }
        return true
    }
}

struct ChallengeRoute: Sendable {
    let vehicle: Vehicle
    let seed: ChallengeSeed
    private(set) var strokes: [ChallengeStroke] = []
    private(set) var stops: [Int] = []
    private(set) var poses: [Pose]
    private(set) var sweep: [CollisionShape] = []
    private(set) var turns = 0.0
    private(set) var rng: ChallengeRNG
    private let sign: Double
    private let radius: Double
    private var v: Vehicle { vehicle }
    private var tier: Int { seed.routeTier }
    private var final: Pose { poses[poses.count - 1] }

    init(seed: ChallengeSeed, attempt: Int) {
        self.seed = seed
        vehicle = seed.vehicle
        var random = ChallengeRNG(state: UInt64(seed.number) ^ (UInt64(attempt) << 36))
        sign = (seed.number / 12) & 1 == 0 ? 1 : -1
        radius = vehicle.wheelbase / tan(vehicle.maxSteer) * random.value(1.05, 1.23)
        // Try the long axis of the map both ways for oversized vehicles.
        let quarterTurn = seed.format == .advanced && attempt >= 12 && attempt.isMultiple(of: 2)
        let angle = ((seed.number / 24) & 1 == 0 ? 0.0 : Double.pi) + (quarterTurn ? Double.pi / 2 : 0)
        poses = [Kinematics.centerToRear(x: 0, y: 0, angle: angle, vehicle: vehicle)]
        rng = random
        sweep.append(CarBody.rect(pose: final, vehicle: vehicle))
        compose(mirrorExit: seed.format == .advanced && attempt >= 12, alternateStreet: attempt >= 24)
        stops.append(strokes.count)
    }

    private mutating func add(length: Double, yaw: Double, gear: Int) {
        let leg = ChallengeStroke(vehicle: v, length: length, yaw: yaw, gear: gear)
        let start = final
        let count = Int(ceil(abs(leg.distance) / 0.20))
        for i in 1...count {
            let pose = Kinematics.advance(start, ds: leg.distance * Double(i) / Double(count),
                                           delta: leg.steering, vehicle: v)
            sweep.append(CarBody.rect(pose: pose, vehicle: v))
            if i == count { poses.append(pose) }
        }
        turns += abs(yaw)
        strokes.append(leg)
    }

    private mutating func straight(_ lengths: Double, _ gear: Int = 1) {
        add(length: lengths * v.length, yaw: 0, gear: gear)
    }

    private mutating func bend(_ degrees: Double, _ gear: Int = 1) {
        let yaw = degrees * sign * Geometry.deg2rad
        add(length: abs(yaw) * radius, yaw: yaw, gear: gear)
    }

    private mutating func shift(_ angle: Double, _ gear: Int = 1) {
        bend(angle, gear)
        straight(rng.value(0.18, 0.46), gear)
        bend(-angle, gear)
    }

    /// Turn in a confined hammerhead. Alternating drive and steering
    /// directions keeps the yaw continuous while the nose swings twice.
    private mutating func pivot(_ degrees: Double, parts: Int) {
        let arc = degrees / Double(parts)
        for i in 0..<parts { bend(arc, i.isMultiple(of: 2) ? 1 : -1) }
    }

    private mutating func reverseBay(_ angle: Double) {
        straight(rng.value(0.96, 1.36))
        bend(angle, -1)
        straight(rng.value(0.63, 0.90), -1)
    }

    private mutating func compose(mirrorExit: Bool, alternateStreet: Bool) {
        let scene = seed.scene
        let offset = rng.value(seed.format == .advanced ? 35 : 29, 44)
        let longRun = rng.value(1.15, 1.85)
        let hand = ((seed.number / 48) & 1 == 0) != mirrorExit ? 1.0 : -1.0
        // Start by reversing out of a skewed stall, or turn out of a
        // blocked row. A harder departure changes the entire approach.
        if tier >= 4 {
            straight(rng.value(0.45, 0.83), -1)
            bend(55 * hand, -1)
            pivot(75 * hand, parts: tier == 5 ? 5 : 3)
            straight(0.85)
            if tier == 5 { stops.append(strokes.count) }
        } else if (tier == 3 && (hand < 0 || seed.format == .advanced)) || scene == .escape {
            straight(0.70, -1)
            bend(-64, -1)
            straight(0.65)
        } else {
            straight(rng.value(0.74, 1.25))
        }

        switch scene {
        case .courtyard:
            shift(offset)
            straight(longRun)
            reverseBay(-90)
        case .columns:
            bend(90)
            straight(longRun)
            reverseBay(90)
        case .deadEnd:
            straight(0.75)
            bend(-90, -1)
            straight(longRun, -1)
            shift(24, -1)
            straight(0.68, -1)
        case .parallel:
            if tier >= 2 {
                // The normal P3 departure turns −64°. A +65° turn can
                // put the bay back on the spawn axis, admitting a shortcut.
                // Only after all original candidates fail, turn the other way.
                bend(alternateStreet ? -65 : 65)
                straight(0.8)
            }
            straight(1.9)
            shift(-rng.value(36, 46), -1)
        case .diagonal:
            if tier >= 3 { shift(-offset) }
            straight(1.15)
            let angle = rng.pick([45.0, 60.0])
            if hand > 0 { bend(angle); straight(1.12) }
            else { reverseBay(180 - angle) }
        case .corner:
            straight(longRun)
            pivot(90, parts: tier > 2 ? 3 : 1)
            straight(1.18)
        case .elbow:
            bend(90)
            straight(longRun)
            bend(-90)
            straight(1.2)
        case .chicane:
            shift(offset)
            straight(0.58)
            shift(-offset)
            straight(longRun)
        case .spiral:
            bend(90)
            straight(1.15)
            bend(90)
            straight(1.45)
            bend(72)
            straight(0.85)
        case .turnabout:
            straight(longRun)
            pivot(180, parts: tier < 3 ? 3 : 5)
            straight(0.98)
            shift(tier >= 3 ? 32 : 42)
            straight(1.12)
        case .escape:
            pivot(96, parts: 3)
            straight(longRun)
            shift(-offset)
            straight(1.3)
        case .relay:
            straight(1.35)
            reverseBay(-90)
            stops.append(strokes.count)
            straight(0.88)
            bend(90)
            straight(longRun)
        }

        if tier >= 3 && [.elbow, .chicane, .escape, .turnabout, .spiral].contains(scene) {
            reverseBay(hand * 90)
        }
        // A second distinct stop in expert yards. The player must still
        // find a way out after reaching the first parking space.
        if tier >= 4 && scene != .relay {
            stops.append(strokes.count)
            let direction = -strokes[strokes.count - 1].gear
            straight(0.82, direction)
            bend(-hand * 85, direction)
            straight(1.05, direction)
        }
        if seed.format == .advanced, seed.tier == .extreme {
            // Clear the third box in the opposite gear, thread an offset
            // corridor, then change direction again for the fourth bay.
            stops.append(strokes.count)
            let exit = -strokes[strokes.count - 1].gear
            straight(0.90, exit)
            let side = rng.pick([-1.0, 1.0])
            bend(48 * side, exit)
            straight(0.95, exit)
            bend(-48 * side, exit)
            straight(0.70, exit)
            bend(82 * side, -exit)
            straight(0.83, -exit)
        }
    }

    var distance: Double { strokes.reduce(0) { $0 + abs($1.distance) } }
    var reversals: Int {
        zip(strokes, strokes.dropFirst()).filter { $0.gear != $1.gear }.count
    }

    func target(at index: Int) -> Target {
        let pose = poses[index]
        let center = Kinematics.bodyCenter(pose, vehicle: vehicle)
        let margin = seed.clearance
        var target = Target(x: center.x, y: center.y, w: v.length + margin * 2 + 0.36,
                            h: v.width + margin * 1.45 + 0.12, angle: pose.theta,
                            headings: [pose.theta], tol: seed.tier.tolerance, requireStop: true)
        target.entry = strokes[index - 1].gear > 0 ? .forward : .reverse
        return seed.format == .advanced ? RandomLevelGenerator.openBay(target) : target
    }

    /// Run actual button-equivalent pedals and rate-limited wheel commands
    /// from the real spawn. No teleporting between stages or collision bypass.
    func replay(_ level: Level) -> Bool {
        let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: v), vehicle: v)
        for (i, leg) in strokes.enumerated() {
            if !leg.replay(on: engine) { return false }
            if stops.contains(i + 1) {
                for _ in 0..<62 { engine.step(input: .none, dt: ChallengeStroke.dt, sensorsEnabled: false) }
            }
        }
        return engine.finished && engine.crashes == 0 && engine.stageIndex + 1 == stops.count
    }
}
