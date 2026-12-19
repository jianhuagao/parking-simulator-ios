import Foundation

struct GeneratedChallenge: Sendable {
    let level: Level
    let seed: ChallengeSeed
    let score: Int
    let attempt: Int

    /// Keep the source layout unchanged. Check the alternate vehicle against
    /// every stop, not just the one the editor happens to show.
    func fits(_ vehicle: Vehicle) -> Bool {
        for target in level.stages?.flatMap({ $0 }) ?? [level.target] {
            var copy = level
            copy.target = target
            guard vehicle.length <= target.w, vehicle.width <= target.h,
                  LevelCodec.validate(level: copy, vehicle: vehicle).isEmpty else { return false }
        }
        let scenario = ScenarioBuilder.build(level, vehicle: vehicle)
        return !DrivingGeometry(scenario: scenario, vehicle: vehicle).collides(at: scenario.startPose)
    }
}

enum RandomLevelGenerator {
    /// Waive only the stop. Preserve the planned gear and heading.
    static func openBay(_ target: Target) -> Target {
        var bay = target
        if bay.entry == nil {
            bay.entry = .either
            bay.headings = [bay.angle, bay.angle + .pi]
            bay.tol = 180
        }
        bay.requireStop = false
        return bay
    }

    static func generate(_ seed: ChallengeSeed) -> GeneratedChallenge? {
        if seed.isLot { return ParkingLot.generate(seed) }
        let advanced = seed.format == .advanced
        let alternateStreet = advanced && seed.tier == .normal && seed.scene == .parallel
        let attempts = alternateStreet ? 28 : (advanced ? 24 : 12)
        for attempt in 0..<attempts {
            guard !Task.isCancelled else { return nil }
            let route = ChallengeRoute(seed: seed, attempt: attempt)
            var yard = ChallengeYard(route)
            guard let level = yard.build(), !Task.isCancelled else { continue }
            let raw = Int(route.turns * 4) + min(route.reversals, 7) * 4
                + (route.stops.count - 1) * 9 + Int(route.distance / route.vehicle.length)
                + yard.pressure
            // Reserve headroom for the longest multi-stop routes.
            let score = raw <= 60 ? raw : min(100, 60 + (raw - 60) / 2)
            let result = GeneratedChallenge(level: level, seed: seed, score: score, attempt: attempt)
            guard score >= seed.tier.minimumScore, result.fits(route.vehicle),
                  route.replay(level) else { continue }
            if seed.routeTier >= 3, route.stops.count == 1 {
                // Preserve the original P3 shortcut filter even when a
                // shortcut would now be disallowed by the required gear.
                var probe = level
                if advanced {
                    probe.target.entry = .either
                    probe.target.tol = 180
                }
                if ChallengeSearch.trivial(probe, vehicle: route.vehicle, budget: route.distance * 0.68) {
                    continue
                }
            }
            if advanced { return result }
            // Apply the relaxed rule only AFTER selecting the original P2
            // candidate. Otherwise old codes could resolve to a different map.
            var playable = level
            playable.target = openBay(level.target)
            playable.stages = level.stages?.map { $0.map(openBay) }
            return GeneratedChallenge(level: playable, seed: seed, score: score, attempt: attempt)
        }
        return nil
    }
}

/// Reserve the swept area (including mirrors) before building the parking lot.
/// All layout decisions use local coordinates and the seed's own RNG.
private struct ChallengeYard {
    let route: ChallengeRoute
    var rng: ChallengeRNG
    let reserved: [CollisionShape]
    let targets: [Target]
    let bounds: Bounds
    var items: [LevelItem] = []
    var solids: [CollisionShape] = []
    var v: Vehicle { route.vehicle }
    var large: Bool { v.vehicleClass == .large }
    var scene: ChallengeScene { route.seed.scene }
    var gap: Double { route.seed.clearance }
    var half: Double { v.width / (2 * v.spriteBodyFrac) }

    init(_ route: ChallengeRoute) {
        self.route = route
        rng = route.rng
        let stops = route.stops.map { route.target(at: $0) }
        targets = stops
        let v = route.vehicle
        let gap = route.seed.clearance
        let mask = route.sweep.map { body in
            CollisionShape(x: body.x, y: body.y, hw: v.length / 2 + gap,
                           hh: v.width / (2 * v.spriteBodyFrac) + gap, angle: body.angle)
        } + stops.map {
            CollisionShape(x: $0.x, y: $0.y, hw: $0.w / 2, hh: $0.h / 2, angle: $0.angle)
        }
        reserved = mask
        let points = mask.flatMap(Collision.corners)
        let xs = points.map(\.x), ys = points.map(\.y)
        let limits = LevelCodec.mapLimits(v.vehicleClass)
        let pad = v.vehicleClass == .large ? 5.6 : 4.0
        func axis(_ values: [Double], _ lo: Double, _ hi: Double) -> (Double, Double) {
            let a = values.min()!, b = values.max()!
            let size = max(lo, min(hi, ceil(b - a + 2 * pad)))
            return ((a + b - size) / 2, size)
        }
        let (x, w) = axis(xs, limits.minW, limits.maxW)
        let (y, h) = axis(ys, limits.minH, limits.maxH)
        bounds = Bounds(x: x, y: y, w: w, h: h)
    }

    @discardableResult
    mutating func place(_ type: String, _ x: Double, _ y: Double,
                        _ w: Double, _ h: Double, _ angle: Double) -> Bool {
        let r = CollisionShape(x: x, y: y, hw: w / 2 + 0.04,
                               hh: h * (type == "car" ? 0.62 : 0.5) + 0.04, angle: angle)
        guard items.count < 112, Collision.corners(r).allSatisfy({
            $0.x > bounds.x && $0.x < bounds.x + bounds.w &&
            $0.y > bounds.y && $0.y < bounds.y + bounds.h
        }), !solids.contains(where: { Collision.rectsOverlap(r, $0) }),
            !reserved.contains(where: { Collision.rectsOverlap(r, $0) }) else { return false }
        // Keep cosmetic variation out of the layout RNG stream.
        let paint = ["#c1c8d1", "#416585", "#b55146", "#68717d", "#dddbcf", "#537776"]
        let colour = (items.count * 5 + Int(route.seed.number)) % paint.count
        let tint = type == "car" || type == "container" ? paint[colour] : ItemDefs.all[type]?.color
        solids.append(r)
        items.append(LevelItem(id: "p\(items.count)", type: type, x: x - bounds.x, y: y - bounds.y,
                               w: w, h: h, angle: angle, color: tint))
        return true
    }

    /// Tight neighbouring cars flank a stall. For street parking they sit
    /// nose to tail. Leave the entire exit path free for the next stage.
    mutating func neighbours(_ body: CollisionShape, parallel: Bool) {
        let a = body.angle + (parallel ? 0 : .pi / 2)
        let w = large ? 7.6 : rng.value(4.15, 4.8), h = large ? 2.45 : 1.83
        for side in [-1.0, 1.0] {
            let start = parallel ? (v.length + w) / 2 + gap + 0.25 : half + h * 0.62 + gap + 0.08
            let angle = body.angle + rng.pick([0.0, Double.pi])
            for extra in stride(from: 0.0, through: 2.5, by: 0.25) {
                let d = side * (start + extra)
                if place("car", body.x + cos(a) * d, body.y + sin(a) * d, w, h, angle) { break }
            }
        }
    }

    mutating func corridor() {
        let density = route.seed.format == .advanced ? 1.0 - 0.07 * Double(route.seed.tier.rawValue) : 1
        let postSpacing = (large ? 4.2 : 2.85) * density
        let step = Int(postSpacing / 0.2)
        let wall: String
        switch scene {
        case .courtyard, .parallel, .spiral: wall = large ? "platform" : "hedge"
        case .deadEnd, .elbow, .turnabout, .corner: wall = "wall"
        default: wall = "barrier"
        }
        for index in stride(from: step / 2, to: route.sweep.count, by: step) {
            if Task.isCancelled { return }
            let body = route.sweep[index]
            for side in [-1.0, 1.0] {
                let post = scene == .columns || rng.value(0, 1) < 0.22
                let w = post ? 0.56 : postSpacing * 0.85, h = post ? 0.56 : 0.40
                let a = body.angle
                for extra in stride(from: 0.0, through: 2.4, by: 0.30) {
                    let d = side * (half + gap + h / 2 + 0.06 + extra)
                    if place(post ? "post" : wall, body.x - sin(a) * d, body.y + cos(a) * d,
                             w, h, a) { break }
                }
            }
        }
    }

    mutating func rows() {
        let w = large ? 8.0 : 4.55, h = large ? 2.44 : 1.85
        let vertical = rng.pick([false, true])
        let dx = vertical ? h * 1.45 : w + 0.7
        let dy = vertical ? w + 0.7 : h * 1.45
        for x in stride(from: bounds.x + dx / 2, to: bounds.x + bounds.w, by: dx) {
            for y in stride(from: bounds.y + dy / 2, to: bounds.y + bounds.h, by: dy) {
                if Task.isCancelled || items.count >= 112 { return }
                let type = large ? "container" : "car"
                let angle = (vertical ? Double.pi / 2 : 0) + rng.pick([0.0, Double.pi])
                place(type, x, y, w, h, angle)
            }
        }
    }

    /// Sample actual bottlenecks on the witness, in 20 cm clearance bands.
    var pressure: Int {
        for band in 1...6 {
            let margin = Double(band) * 0.2
            for i in stride(from: 0, to: route.sweep.count, by: 3) {
                var box = route.sweep[i]
                box.hw += margin
                box.hh = half + margin
                if solids.contains(where: { Collision.rectsOverlap(box, $0) }) {
                    return (7 - band) * 3
                }
            }
        }
        return 0
    }

    mutating func build() -> Level? {
        let start = route.sweep[0]
        for (i, t) in targets.enumerated() {
            let box = CollisionShape(x: t.x, y: t.y, hw: t.w / 2, hh: t.h / 2, angle: t.angle)
            if i == 0 && hypot(t.x - start.x, t.y - start.y) < v.length * 0.7 { return nil }
            if route.seed.format == .advanced, i > 0 {
                let previous = targets[i - 1]
                if hypot(previous.x - t.x, previous.y - t.y) < v.length * 0.75 { return nil }
            }
            neighbours(box, parallel: scene == .parallel)
        }
        neighbours(start, parallel: false)
        if route.seed.format == .advanced {
            // Try to close both sides of straight passages before placing
            // scenery. Corners remain clear for the front overhang.
            for i in route.strokes.indices where abs(route.strokes[i].steering) < 0.001 {
                let pose = route.poses[i]
                let mid = Kinematics.advance(pose, ds: route.strokes[i].distance / 2, delta: 0, vehicle: v)
                let centre = Kinematics.bodyCenter(mid, vehicle: v)
                let d = half + gap + 0.27
                for side in [-1.0, 1.0] {
                    place("post", centre.x - sin(pose.theta) * side * d,
                          centre.y + cos(pose.theta) * side * d, 0.42, 0.42, pose.theta)
                }
            }
        }
        corridor()
        rows()
        guard items.count >= 4 else { return nil }
        let goals = targets.map { t -> [Target] in
            var placed = t
            placed.x -= bounds.x
            placed.y -= bounds.y
            return [placed]
        }
        let seed = route.seed
        return Level(id: "random-" + seed.code, name: seed.code, description: "",
                     par: min(20, route.reversals + 5 - seed.routeTier),
                     bounds: Bounds(x: 0, y: 0, w: bounds.w, h: bounds.h),
                     start: StartPose(x: -bounds.x, y: -bounds.y, angle: start.angle),
                     target: goals[0][0], items: items, custom: true,
                     group: "random", stages: goals, mapType: v.vehicleClass)
    }
}
