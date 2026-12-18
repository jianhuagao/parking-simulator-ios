import Foundation

/// One frame of driver input.
/// - throttle/brake: 0...1 pedals. Throttle drives forward, brake drives
///   reverse; pressing the pedal opposite the motion brakes hard, both
///   pedals together cancel, neither coasts (web game.js, generalised
///   proportionally — 1.0 reproduces the web binary pedals exactly).
/// - steerDelta: direct steer change this frame (rad, + = right), e.g.
///   from held buttons (Dynamics.steerRate * dt). Takes precedence.
/// - steerTarget: desired front-wheel angle (rad), e.g. drag wheel;
///   approached at Dynamics.steerRate. Nil + zero delta = self-centring
///   in proportion to distance driven (web behaviour).
public struct DriveInput: Equatable, Sendable {
    public var throttle: Double
    public var brake: Double
    public var steerTarget: Double?
    public var steerDelta: Double
    public init(throttle: Double = 0, brake: Double = 0,
                steerTarget: Double? = nil, steerDelta: Double = 0) {
        self.throttle = throttle; self.brake = brake
        self.steerTarget = steerTarget; self.steerDelta = steerDelta
    }
    public static let none = DriveInput()
}

public enum GameEvent: Equatable, Sendable {
    /// New crash (not repeated while blocked against the same obstacle);
    /// intensity = impact speed m/s.
    case crash(intensity: Double)
    /// Parking-sensor beep tick at sensor level 1...4 (web audio periods
    /// 0.6/0.32/0.15 s; level 4 = continuous, emitted once on entry).
    case sensorTick(level: Int)
    /// Advanced to stage `index` (0-based) of a multi-stage level.
    case stageComplete(index: Int)
    case success(stars: Int, time: Double, crashes: Int)
    /// Articulation crossed the warning fold (55°); re-arms below 50°.
    case articulationWarning(foldDeg: Double)
    /// Jackknifed past 75°: attempt failed, restart to retry.
    case jackknifeFailed(foldDeg: Double)
}

/// Fixed-timestep simulation core (web game.js step/checkTargets/
/// computeSensors). Call step(input:dt:) at 60 Hz (dt = 1/60).
public final class GameEngine {
    public let scenario: Scenario
    public let vehicle: Vehicle

    public private(set) var pose: Pose
    /// Trailer heading (articulated outfits; = pose.theta otherwise).
    public private(set) var trailerTheta: Double
    /// Jackknife failure latch (fold > 75°): simulation stops.
    public private(set) var jackknifeFailed = false
    private var articulationWarned = false
    public private(set) var speed: Double = 0 // m/s, + forward (web v)
    public private(set) var steer: Double = 0 // front-wheel angle, rad
    public private(set) var crashes: Int = 0
    public private(set) var reversals: Int = 0
    public private(set) var elapsed: Double = 0
    public private(set) var finished: Bool = false
    public private(set) var braking: Bool = false
    public private(set) var lastDir: Double = 1
    public private(set) var stageIndex: Int = 0
    /// Hold progress 0...1 toward completing the current stage.
    public private(set) var holdProgress: Double = 0
    /// [frontL, frontC, frontR, rearL, rearC, rearR] distances in metres,
    /// nil = nothing within sensor range.
    public private(set) var sensors: [Double?] = Array(repeating: nil, count: 6)
    /// Contact points of the most recent crash (for markers/scars in UI).
    public private(set) var lastCrashContacts: [(obstacleIndex: Int, point: Vec2)] = []

    private var blockedDir: Double = 0
    private var distSinceBlock: Double = 0
    private var moveDir: Double = 0
    private var hold: Double = 0
    private var sensorClock: Double = 0
    private var nextBeep: Double = 0
    private var continuousBeep = false
    private var wheelZones: [[Int]] = []
    private var wheelPrev: [Vec2]?

    public static let holdTime = 1.0
    public static let lil6HoldTime = 3.0
    public static let stopSpeed = 0.05
    public static let sensorRange = 1.5
    public static let predictDist = 1.5
    /// Large vehicles: sensors reach further (longer overhangs) and
    /// the predicted tyre paths run longer, or the guide ends before
    /// the tail has even started to swing.
    public var sensorRange: Double { vehicle.vehicleClass == .large ? 2.5 : Self.sensorRange }
    public var predictDist: Double {
        if vehicle.id == "semi" { return 7.0 }
        if vehicle.isArticulated { return 3.0 }
        return vehicle.vehicleClass == .large ? 4.5 : Self.predictDist
    }
    /// Current articulation fold in degrees (0 for rigid vehicles).
    public var foldDeg: Double {
        vehicle.isArticulated
            ? abs(Articulated.foldAngle(articulatedState)) * Geometry.rad2deg
            : 0
    }
    public var articulatedState: ArticulatedState {
        ArticulatedState(pose: pose, trailerTheta: trailerTheta)
    }
    public var dynamics: Dynamics.Profile { Dynamics.profile(for: vehicle) }

    public init(scenario: Scenario, vehicle: Vehicle) {
        self.scenario = scenario
        self.vehicle = vehicle
        self.pose = scenario.startPose
        self.trailerTheta = scenario.startPose.theta
        self.wheelZones = Kinematics.wheelPositions(pose, vehicle: vehicle)
            .map { zonesAt($0) }
        self.sensors = computeSensors()
    }

    public var stageTargets: [TargetSpec] {
        scenario.stages.indices.contains(stageIndex) ? scenario.stages[stageIndex] : []
    }
    public var bodyCenter: Vec2 { Kinematics.bodyCenter(pose, vehicle: vehicle) }
    public var sensorFront: [Double?] { Array(sensors[0..<3]) }
    public var sensorRear: [Double?] { Array(sensors[3..<6]) }

    /// Body-centre path predicted 1.5 m in the last driven direction.
    public var predictedPath: [Vec2] {
        let dist = lastDir >= 0 ? predictDist : -predictDist
        let n = max(1, Int((abs(dist) / 0.1).rounded()))
        return (0...n).map { i in
            let q = Kinematics.advance(pose, ds: dist * Double(i) / Double(n),
                                       delta: steer, vehicle: vehicle)
            return Kinematics.bodyCenter(q, vehicle: vehicle)
        }
    }
    /// Tyre paths ([FL,FR,RL,RR] per step) predicted 1.5 m forward/reverse.
    public func predictedWheelPaths(forward: Bool) -> [[Vec2]] {
        Kinematics.predictPath(pose, delta: steer,
                               dist: forward ? predictDist : -predictDist,
                               vehicle: vehicle)
    }

    /// Trailer swept guide paths ([tailL, tailR, axleL, axleR] per
    /// step); empty for rigid vehicles.
    public func predictedTrailerPaths(forward: Bool) -> [[Vec2]] {
        Articulated.predictTrailerPath(
            articulatedState, delta: steer,
            dist: forward ? predictDist : -predictDist, vehicle: vehicle)
    }

    public func reset() {
        pose = scenario.startPose
        trailerTheta = scenario.startPose.theta
        jackknifeFailed = false
        articulationWarned = false
        steer = 0; speed = 0; braking = false; lastDir = 1
        crashes = 0; reversals = 0; moveDir = 0; elapsed = 0
        finished = false; blockedDir = 0; distSinceBlock = 0
        stageIndex = 0; hold = 0; holdProgress = 0
        lastCrashContacts = []
        sensorClock = 0; nextBeep = 0; continuousBeep = false
        wheelZones = Kinematics.wheelPositions(pose, vehicle: vehicle).map { zonesAt($0) }
        wheelPrev = nil
        sensors = computeSensors()
    }

    // MARK: simulation

    @discardableResult
    public func step(input: DriveInput, dt: Double) -> [GameEvent] {
        guard !finished, !jackknifeFailed, dt > 0 else { return [] }
        var events: [GameEvent] = []
        elapsed += dt
        sensorClock += dt

        // Steering.
        if input.steerDelta != 0 {
            steer += input.steerDelta
        } else if let rawTarget = input.steerTarget {
            // Centre dead-zone (~1.2° of front-wheel angle): a wheel
            // resting a hair off centre must read as straight, or an
            // outfit reversing "straight" quietly folds.
            let target = abs(rawTarget) < 1.2 * Geometry.deg2rad ? 0 : rawTarget
            let maxDelta = dynamics.steerRate * dt
            steer += max(-maxDelta, min(maxDelta, target - steer))
        } else {
            let d = Dynamics.autoCenterPerMetre * abs(speed) * dt
            if abs(steer) <= d { steer = 0 } else { steer -= (steer > 0 ? d : -d) }
        }
        steer = max(-vehicle.maxSteer, min(vehicle.maxSteer, steer))

        // Speed.
        braking = false
        let throttle = max(0, min(1, input.throttle))
        let brakePedal = max(0, min(1, input.brake))
        let fwd = throttle > 0 && brakePedal == 0
        let rev = brakePedal > 0 && throttle == 0
        if fwd {
            if speed < -0.01 {
                speed = min(0, speed + dynamics.brake * throttle * dt)
                braking = true
            } else {
                speed = min(dynamics.maxFwd, speed + dynamics.accel * throttle * dt)
            }
        } else if rev {
            if speed > 0.01 {
                speed = max(0, speed - dynamics.brake * brakePedal * dt)
                braking = true
            } else {
                speed = max(-dynamics.maxRev, speed - dynamics.accel * brakePedal * dt)
            }
        } else {
            let d = dynamics.coast * dt
            speed = abs(speed) <= d ? 0 : speed - (speed > 0 ? d : -d)
        }
        if speed != 0 { lastDir = speed > 0 ? 1 : -1 }

        // Integrate + collide.
        if speed != 0 {
            let ds = speed * dt
            let startState = articulatedState
            func stateAt(_ fraction: Double) -> ArticulatedState {
                Articulated.advance(startState, ds: ds * fraction,
                                    delta: steer, vehicle: vehicle)
            }
            func hitsAt(_ state: ArticulatedState) -> [Obstacle] {
                let bodies = [CarBody.shape(pose: state.pose, vehicle: vehicle)]
                    + (vehicle.isArticulated
                       ? [Articulated.trailerShape(state, vehicle: vehicle)]
                       : [])
                return scenario.obstacles.filter { obstacle in
                    bodies.contains {
                        Collision.shapesOverlap($0, obstacle.collisionShape)
                    }
                }
            }
            let nextState = stateAt(1)
            let hits = hitsAt(nextState)
            if !hits.isEmpty {
                // Advance to (just before) the contact point: binary-search
                // the largest collision-free fraction of this frame's travel
                // (8 iterations, sub-millimetre gap at full speed).
                var lo = 0.0, hi = 1.0
                for _ in 0..<8 {
                    let mid = (lo + hi) / 2
                    if !hitsAt(stateAt(mid)).isEmpty {
                        hi = mid
                    } else { lo = mid }
                }
                if lo > 0 {
                    let md = ds > 0 ? 1.0 : -1.0
                    if moveDir != 0 && md != moveDir { reversals += 1 }
                    moveDir = md
                    let advanced = stateAt(lo)
                    pose = advanced.pose
                    trailerTheta = advanced.trailerTheta
                }
                let contactState = Articulated.advance(
                    articulatedState, ds: ds * (hi - lo),
                    delta: steer, vehicle: vehicle)
                let body = CarBody.shape(pose: contactState.pose, vehicle: vehicle)
                let trailerBody = vehicle.isArticulated
                    ? Articulated.trailerShape(contactState, vehicle: vehicle)
                    : body
                lastCrashContacts = hits.map { obstacle in
                    // Contact on whichever body actually touched.
                    let hitBody = Collision.shapesOverlap(
                        trailerBody, obstacle.collisionShape)
                        && !Collision.shapesOverlap(body, obstacle.collisionShape)
                        ? trailerBody : body
                    return (obstacleIndex: obstacle.index,
                            point: Collision.contactPoint(
                                hitBody, obstacle.collisionShape))
                }
                let dir = speed > 0 ? 1.0 : -1.0
                if blockedDir != dir {
                    crashes += 1
                    events.append(.crash(intensity: abs(speed)))
                }
                blockedDir = dir
                distSinceBlock = 0
                speed = 0
            } else {
                pose = nextState.pose
                trailerTheta = nextState.trailerTheta
                let md = ds > 0 ? 1.0 : -1.0
                if moveDir != 0 && md != moveDir { reversals += 1 }
                moveDir = md
                if blockedDir != 0 {
                    if md != blockedDir { blockedDir = 0 }
                    else {
                        distSinceBlock += abs(ds)
                        if distSinceBlock > 0.5 { blockedDir = 0 }
                    }
                }
                checkCurbs()
            }
        }

        // Jackknife: warn past 55° (re-arm below 50°), fail past 75°.
        if vehicle.isArticulated {
            let fold = foldDeg
            if fold > Articulated.failFoldDeg {
                jackknifeFailed = true
                speed = 0
                events.append(.jackknifeFailed(foldDeg: fold))
                sensors = computeSensors()
                return events
            }
            if fold > Articulated.warnFoldDeg, !articulationWarned {
                articulationWarned = true
                events.append(.articulationWarning(foldDeg: fold))
            } else if fold < Articulated.warnFoldDeg - 5 {
                articulationWarned = false
            }
        }
        sensors = computeSensors()
        if let tick = sensorTickEvent() { events.append(tick) }
        events.append(contentsOf: checkTargets(dt: dt))
        return events
    }

    // MARK: curbs

    private func zonesAt(_ w: Vec2) -> [Int] {
        scenario.curbZones.enumerated().compactMap { i, z in
            Collision.pointInRect(w.x, w.y, z.collisionShape) ? i : nil
        }
    }

    /// Wheels that climbed a curb/island this step (web onCurb hook):
    /// indices into [FL, FR, RL, RR]. Updated by step; read after step.
    public private(set) var lastCurbClimbs: [Int] = []

    private func checkCurbs() {
        let prev = wheelPrev ?? Kinematics.wheelPositions(pose, vehicle: vehicle)
        let cur = Kinematics.wheelPositions(pose, vehicle: vehicle)
        var climbed: [Int] = []
        for wi in cur.indices {
            let now = zonesAt(cur[wi])
            let before = wheelZones[wi]
            let didClimb = now.contains { zi in
                if before.contains(zi) { return false }
                let z = scenario.curbZones[zi]
                if z.type == "island" { return true }
                return (prev[wi].y - z.y) * (z.up ?? 1) < 0
            }
            if didClimb { climbed.append(wi) }
            wheelZones[wi] = now
        }
        lastCurbClimbs = climbed
        wheelPrev = cur
    }

    // MARK: targets

    private func checkTargets(dt: Double) -> [GameEvent] {
        // Articulated outfits are judged by the trailer body: its
        // tail/sides in the bay, tractor free to stick out / fold.
        let judged = judgedBody()
        let body = judged.rect
        var bestIndex = -1, bestOk = false
        for (i, spec) in stageTargets.enumerated() {
            guard targetInside(body: body, theta: judged.theta, spec: spec, vehicleLength: vehicle.judgedLength) else { continue }
            let tol = spec.tol * Geometry.deg2rad
            let headingOk = spec.headings.contains {
                abs(Geometry.wrapAngle(judged.theta - $0)) <= tol
            }
            let stopped = spec.requireStop == false || abs(speed) < Self.stopSpeed
            let ok = headingOk && stopped
            if bestIndex < 0 || (ok && !bestOk) {
                bestIndex = i; bestOk = ok
            }
        }
        // lil6: resting against any line of the target frame also counts,
        // with a longer hold. Applies to every stage's target frame
        // (bay lines and EXIT frames alike).
        var eggOk = false
        if vehicle.id == "lil6", abs(speed) < Self.stopSpeed {
            eggOk = stageTargets.contains { touchesTargetFrame($0) }
        }
        let spec = bestIndex >= 0 ? stageTargets[bestIndex] : nil
        var holdNeeded = (spec?.requireStop == false) ? 0.0 : Self.holdTime
        if eggOk && !bestOk { holdNeeded = Self.lil6HoldTime }
        if bestOk || eggOk { hold += dt } else { hold = 0 }
        bestOk = bestOk || eggOk
        holdProgress = holdNeeded > 0 ? min(1, hold / holdNeeded) : (bestOk ? 1 : 0)
        guard bestOk, hold >= holdNeeded else { return [] }
        if stageIndex < scenario.stages.count - 1 {
            stageIndex += 1
            hold = 0; holdProgress = 0
            return [.stageComplete(index: stageIndex)]
        }
        finished = true
        speed = 0
        let stars = Scoring.stars(crashes: crashes, reversals: reversals,
                                  par: scenario.level.par)
        return [.success(stars: stars, time: elapsed, crashes: crashes)]
    }

    /// Is the car currently inside any current-stage target (any heading)?
    /// Body judged against targets (trailer for articulated).
    func judgedBody() -> (rect: CollisionShape, theta: Double) {
        vehicle.isArticulated
            ? (Articulated.trailerRect(articulatedState, vehicle: vehicle),
               trailerTheta)
            : (CarBody.rect(pose: pose, vehicle: vehicle), pose.theta)
    }

    public var isInTarget: Bool {
        let judged = judgedBody()
        if stageTargets.contains(where: { targetInside(body: judged.rect, theta: judged.theta, spec: $0, vehicleLength: vehicle.judgedLength) }) {
            return true
        }
        return vehicle.id == "lil6" && stageTargets.contains { touchesTargetFrame($0) }
    }

    /// Does the precise body silhouette touch any edge line of the target
    /// frame (within the painted line's width)?
    private func touchesTargetFrame(_ spec: TargetSpec) -> Bool {
        let bodyPts = Collision.shapePoints(CarBody.shape(pose: pose, vehicle: vehicle))
        let frame = Collision.corners(spec.rect)
        let tol = 0.03
        func segDist(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
        }
        for i in frame.indices {
            let a = frame[i], b = frame[(i + 1) % frame.count]
            for j in bodyPts.indices {
                let p = bodyPts[j], q = bodyPts[(j + 1) % bodyPts.count]
                if segDist(p, a, b) <= tol || segDist(a, p, q) <= tol { return true }
                // Proper crossing of the two segments.
                func cross(_ o: Vec2, _ u: Vec2, _ v: Vec2) -> Double {
                    (u.x - o.x) * (v.y - o.y) - (u.y - o.y) * (v.x - o.x)
                }
                let d1 = cross(a, b, p), d2 = cross(a, b, q)
                let d3 = cross(p, q, a), d4 = cross(p, q, b)
                if ((d1 > 0) != (d2 > 0)) && ((d3 > 0) != (d4 > 0)) { return true }
            }
        }
        return false
    }

    // MARK: sensors

    /// Parking sensor step for a distance (web render.js sensorLevel):
    /// 0 out of range, 1 slow (1.0–1.5), 2 medium (0.6–1.0),
    /// 3 fast (0.3–0.6), 4 continuous (<0.3).
    public static func sensorLevel(_ d: Double?) -> Int {
        guard let d, d < sensorRange else { return 0 }
        return d < 0.3 ? 4 : d < 0.6 ? 3 : d < 1.0 ? 2 : 1
    }

    private func sensorTickEvent() -> GameEvent? {
        let front = sensorFront.compactMap { $0 }.min() ?? .infinity
        let rear = sensorRear.compactMap { $0 }.min() ?? .infinity
        var d = lastDir >= 0 ? front : rear
        if Self.sensorLevel(min(front, rear)) == 4 { d = min(front, rear) }
        let level = Self.sensorLevel(d)
        if level == 0 {
            nextBeep = 0; continuousBeep = false
            return nil
        }
        if level == 4 {
            if continuousBeep { return nil }
            continuousBeep = true; nextBeep = 0
            return .sensorTick(level: 4)
        }
        continuousBeep = false
        let periods = [0.0, 0.6, 0.32, 0.15]
        if nextBeep == 0 || nextBeep < sensorClock - 0.2 {
            nextBeep = sensorClock + 0.02
        }
        if sensorClock >= nextBeep {
            nextBeep = sensorClock + periods[level]
            return .sensorTick(level: level)
        }
        return nil
    }

    // Sensor rays in body-local coordinates (x forward, y right), web sensorRays.
    private func sensorRays(length: Double? = nil, width: Double? = nil)
        -> (front: [[(Double, Double, Double)]],
            rear: [[(Double, Double, Double)]]) {
        let hl = (length ?? vehicle.length) / 2
        let hw = (width ?? vehicle.width) / 2
        let d = Geometry.deg2rad
        func zone(_ ox: Double, _ oy: Double, _ angles: [Double])
            -> [(Double, Double, Double)] { angles.map { (ox, oy, $0 * d) } }
        let front = [
            zone(hl - 0.15, -hw + 0.15, [-55, -30, -8]),
            zone(hl, 0, [-6, 0, 6]) + [(hl, -0.45, 0), (hl, 0.45, 0)],
            zone(hl - 0.15, hw - 0.15, [8, 30, 55]),
        ]
        let rear = front.map { z in z.map { (-$0.0, $0.1, Double.pi - $0.2) } }
        return (front, rear)
    }

    public func computeSensors() -> [Double?] {
        let body = CarBody.rect(pose: pose, vehicle: vehicle)
        let c = cos(body.angle), s = sin(body.angle)
        // Rear sensors live on the trailer tail for articulated
        // outfits (that is the end that hits things in reverse).
        let rearBody = vehicle.isArticulated
            ? Articulated.trailerRect(articulatedState, vehicle: vehicle)
            : body
        let rc = cos(rearBody.angle), rs = sin(rearBody.angle)
        // Custom levels have a visible perimeter wall; built-ins keep the
        // original sensor behaviour (bounds invisible to sensors).
        let near = scenario.obstacles.filter {
            ($0.type != "bound" || scenario.custom)
                && (hypot($0.x - body.x, $0.y - body.y) < hypot($0.hw, $0.hh) + 5
                    || hypot($0.x - rearBody.x, $0.y - rearBody.y)
                        < hypot($0.hw, $0.hh) + 5)
        }
        func zone(_ rays: [(Double, Double, Double)],
                  origin: CollisionShape, oc: Double, os: Double) -> Double? {
            var best = Double.infinity
            for (lx, ly, a) in rays {
                let ox = origin.x + lx * oc - ly * os
                let oy = origin.y + lx * os + ly * oc
                let dx = cos(origin.angle + a), dy = sin(origin.angle + a)
                for o in near {
                    best = min(best, Collision.rayShape(
                        ox: ox, oy: oy, dx: dx, dy: dy,
                        o.collisionShape, maxT: sensorRange))
                }
            }
            return best < sensorRange ? best : nil
        }
        let r = sensorRays()
        // Rear ray geometry follows the judged (trailer) body size.
        let rearRays = sensorRays(length: vehicle.judgedLength,
                                  width: vehicle.judgedWidth).rear
        _ = r.rear
        return r.front.map { zone($0, origin: body, oc: c, os: s) }
            + rearRays.map { zone($0, origin: rearBody, oc: rc, os: rs) }
    }
}
