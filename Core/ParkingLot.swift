import Foundation

/// The low three seed bits select a site. Keep this order stable for
/// F1 (all spaces open) and L1 (one assigned space on the same lot).
enum ParkingSite: Int, CaseIterable, Sendable {
    case residential, mall, hospital, street, village, office, garage, freight

    static let values = [100, 200, 350, 500, 800]
    var count: Int { [4, 5, 4, 4, 3, 5, 3, 5][rawValue] }
    var asphalt: String {
        ["#525955", "#424855", "#485660", "#44494D", "#726B5D", "#404952",
         "#606467", "#514F4D"][rawValue]
    }

    func angle(index: Int) -> Double {
        switch self {
        case .street: return 0
        case .residential, .village: return index.isMultiple(of: 2) ? 0 : 90
        case .hospital: return index.isMultiple(of: 2) ? 60 : 90
        case .office: return index.isMultiple(of: 2) ? 65 : 75
        case .freight: return index.isMultiple(of: 2) ? 90 : 60
        case .mall, .garage: return 90
        }
    }
}

extension ChallengeSeed {
    var site: ParkingSite { ParkingSite.allCases[Int(number % 8)] }

    static func lot(vehicle: Vehicle, tier: ChallengeTier, free: Bool, site: ParkingSite?,
                    recent: [ChallengeSeed], entropy: UInt32 = .random(in: .min ... .max)) -> Self {
        let last = recent.filter(\.isLot)
        let avoid = Set(last.prefix(3).map(\.site))
        var n = entropy
        if let site { n = n - n % 8 + UInt32(site.rawValue) }
        while true {
            let seed = Self(vehicle: vehicle, tier: tier, number: n, format: free ? .tightFree : .tightAssigned)
            if (site != nil || !avoid.contains(seed.site)) && !last.contains(where: { $0.number == n }) {
                return seed
            }
            n &+= site == nil ? 37 : 8
        }
    }

    var counterpart: Self {
        let other: Format = format.isTight ? (format.isFree ? .tightAssigned : .tightFree)
                                           : (format.isFree ? .assigned : .free)
        return Self(vehicle: vehicle, tier: tier, number: number, format: other)
    }
}

/// One route per bay. All start with the same entrance, then pull past
/// the chosen space and back in. A parallel space needs a second arc.
private struct LotDrive {
    let v: Vehicle
    var strokes: [ChallengeStroke] = []
    var pose: Pose
    var swept: [CollisionShape] = []
    var centre: Vec2 { Kinematics.bodyCenter(pose, vehicle: v) }

    init(_ vehicle: Vehicle) {
        v = vehicle
        pose = Kinematics.centerToRear(x: 0, y: 0, angle: 0, vehicle: vehicle)
        swept = [CarBody.rect(pose: pose, vehicle: vehicle)]
    }

    mutating func drive(_ leg: ChallengeStroke) {
        let n = Int(ceil(abs(leg.distance) / 0.22))
        let start = pose
        for i in 1...n {
            pose = Kinematics.advance(start, ds: leg.distance * Double(i) / Double(n),
                                      delta: leg.steering, vehicle: v)
            swept.append(CarBody.rect(pose: pose, vehicle: v))
        }
        strokes.append(leg)
    }

    func verifies(_ scenario: Scenario, index: Int) -> Bool {
        let engine = GameEngine(scenario: scenario, vehicle: v)
        for leg in strokes {
            if !leg.replay(on: engine) { return false }
        }
        return engine.finished && engine.crashes == 0 && engine.completedTargetIndex == index
    }
}

enum ParkingLot {
    static func generate(_ seed: ChallengeSeed) -> GeneratedChallenge? {
        guard seed.isLot else { return nil }
        for attempt in 0..<10 {
            if Task.isCancelled { return nil }
            var builder = LotBuilder(seed: seed, attempt: attempt)
            if let lot = builder.build(attempt: attempt) { return lot }
        }
        return nil
    }
}

private struct LotBuilder {
    let seed: ChallengeSeed
    var rng: ChallengeRNG
    var v: Vehicle { seed.vehicle }
    var site: ParkingSite { seed.site }
    var large: Bool { v.vehicleClass == .large }
    var radius: Double { v.wheelbase / tan(v.maxSteer) * 1.08 }
    var tight: Bool { seed.format.isTight }
    var aisle: Double {
        let extra = [0.08, 0.45, 0.25, 0.05, -0.25, 0.30, -0.10, 0.65][site.rawValue]
        if tight {
            return max(v.width / 2 + 0.72, radius * 0.48) + extra * 0.5 + 0.12 * Double(5 - seed.tier.rawValue)
        }
        return max(2.45, radius * 0.68) + extra + 0.14 * Double(5 - seed.tier.rawValue)
    }

    var items: [LevelItem] = []
    var scenery: [SceneryItem] = []
    var reserved: [CollisionShape] = []
    var solids: [CollisionShape] = []
    var targets: [Target] = []
    var routes: [LotDrive] = []
    var width = 0.0, height = 0.0
    var dx = 0.0, dy = 0.0
    var laneY = 0.0, entryX = 0.0
    var parallelRow = 1.0

    init(seed: ChallengeSeed, attempt: Int) {
        self.seed = seed
        rng = ChallengeRNG(state: UInt64(seed.number) ^ (UInt64(attempt) << 40) ^ 0xC7A8F1)
    }

    func straight(_ length: Double, _ gear: Int = 1) -> ChallengeStroke {
        ChallengeStroke(vehicle: v, length: length, yaw: 0, gear: gear)
    }

    func turn(_ yaw: Double, _ gear: Int = 1) -> ChallengeStroke {
        ChallengeStroke(vehicle: v, length: radius * abs(yaw), yaw: yaw, gear: gear)
    }

    mutating func plan() {
        var entrance = LotDrive(v)
        let hand = rng.pick([-1.0, 1.0])
        parallelRow = hand
        entrance.drive(straight(v.length * 0.50))
        // Staggered gates, a side driveway or a right-angle access lane.
        let degrees = tight ? [45.0, 34, 39, 26, 52, 44, 37, 38][site.rawValue] : [31.0, 0, 22, 0, 43, 32, 0, 24][site.rawValue]
        if degrees != 0 {
            let yaw = hand * degrees * Geometry.deg2rad
            entrance.drive(turn(yaw))
            entrance.drive(straight(v.length * rng.value(0.27, 0.46)))
            entrance.drive(turn(-yaw))
        }
        laneY = entrance.centre.y
        entryX = entrance.centre.x
        var ranks = site.count == 5 ? [0, 1, 2, 3, 4] : (site.count == 4 ? [0, 1, 3, 4] : [0, 2, 4])
        // Keep the most constrained space at the far end; vary the rest.
        for i in 1..<(ranks.count - 1) {
            let other = Int(rng.next() % UInt64(i + 1))
            ranks.swapAt(i, other)
        }
        var x = entryX + v.length * 1.55
        for i in 0..<site.count {
            let rank = ranks[i]
            let side = i.isMultiple(of: 2) ? hand : -hand
            let angle = site.angle(index: i) * Geometry.deg2rad
            let forward = tight && i >= 2 && i.isMultiple(of: 2)
            let gear = forward ? 1 : -1
            let margin = tight
                ? [0.46, 0.35, 0.26, 0.19, 0.12][rank] + 0.035 * Double(5 - seed.tier.rawValue)
                : [0.74, 0.52, 0.40, 0.30, 0.21][rank] + 0.04 * Double(5 - seed.tier.rawValue)
            let depth = v.length + 2 * margin + (angle == 0 ? 0.68 : 0.26)
            let span = v.width + 2 * margin
            var tail: [ChallengeStroke]
            if angle == 0 {
                let a = rng.value(29, 35) * Geometry.deg2rad
                let gap = aisle + span / 2 + 0.22 - 2 * radius * (1 - cos(a))
                let yaw = side * Double(gear) * a
                tail = [turn(yaw, gear), straight(max(0.32, gap / sin(a)), gear),
                        turn(-yaw, gear)]
            } else {
                let y = aisle + sin(angle) * depth / 2 + cos(angle) * span / 2
                let run = (y - radius * (1 - cos(angle))) / sin(angle) - Double(gear) * v.centerOffset
                tail = [turn(side * Double(gear) * angle, gear), straight(max(0.60, run), gear)]
            }
            // Solve for the pull-up distance using the actual integer
            // pedal durations, then derive the painted box from the endpoint.
            var offset = LotDrive(v)
            for leg in tail { offset.drive(leg) }
            var drive = entrance
            drive.drive(straight(x - entryX - offset.centre.x))
            for leg in tail { drive.drive(leg) }
            let p = drive.centre
            var t = Target(x: p.x, y: p.y, w: depth, h: span, angle: drive.pose.theta,
                           headings: [drive.pose.theta], tol: 180, requireStop: false)
            t.entry = forward ? .forward : .reverse
            t.tol = seed.tier.tolerance
            t.label = String(ParkingSite.values[rank])
            targets.append(RandomLevelGenerator.openBay(t))
            routes.append(drive)
            x += max(5.4, v.length * 0.94) + rng.value(0.05, 1.2)
        }
    }

    mutating func prepareBounds() -> Bool {
        let margin = 0.11 + Double(5 - seed.tier.rawValue) * 0.05
        let halfWidth = v.width / (2 * v.spriteBodyFrac) + margin
        for route in routes {
            for var r in route.swept {
                r.hw += margin
                r.hh = halfWidth
                reserved.append(r)
            }
        }
        let boxes = targets.map { TargetSpec($0).rect }
        for (i, r) in boxes.enumerated() {
            if boxes.prefix(i).contains(where: { Collision.rectsOverlap($0, r) }) { return false }
        }
        reserved += boxes
        let points = reserved.flatMap(Collision.corners)
        let pad = site == .street ? 1.35 : 2.1
        dx = 1.4 - (points.map(\.x).min() ?? 0)
        width = ceil(dx + (points.map(\.x).max() ?? 0) + pad)
        let rowDepth = site == .street ? v.width + 2.35 : v.length + 1.95
        let side = aisle + rowDepth + pad
        let top = min(laneY - side, (points.map(\.y).min() ?? 0) - pad)
        let bottom = max(laneY + side, (points.map(\.y).max() ?? 0) + pad)
        dy = -top
        height = ceil(bottom - top)
        let limits = LevelCodec.mapLimits(v.vehicleClass)
        height = max(limits.minH, height)
        width = max(limits.minW, width)
        return width <= limits.maxW && height <= limits.maxH
    }

    /// All props, including crooked cars, must leave the swept area of
    /// every approach clear. Coordinates here are relative to spawn.
    @discardableResult
    mutating func place(_ type: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                        _ angle: Double = 0, paint: String? = nil) -> Bool {
        let shape = CollisionShape(x: x, y: y, hw: w / 2 + 0.04,
                                   hh: h * (type == "car" ? 0.62 : 0.5) + 0.04, angle: angle)
        guard items.count < 260, Collision.corners(shape).allSatisfy({
            $0.x + dx > 0 && $0.x + dx < width && $0.y + dy > 0 && $0.y + dy < height
        }), !solids.contains(where: { Collision.rectsOverlap(shape, $0) }),
            !reserved.contains(where: { Collision.rectsOverlap(shape, $0) }) else { return false }
        solids.append(shape)
        items.append(LevelItem(id: "lot-\(items.count)", type: type, x: x + dx, y: y + dy,
                               w: w, h: h, angle: angle, color: paint ?? ItemDefs.all[type]?.color))
        return true
    }

    mutating func mark(_ type: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                       _ angle: Double, _ color: String) {
        var item = SceneryItem(type: type)
        item.x = x + dx
        item.y = y + dy
        item.w = w
        item.h = h
        item.len = w
        item.angle = angle
        item.fill = color
        item.color = color
        scenery.append(item)
    }

    mutating func stripe(_ x: Double, _ y: Double, _ length: Double, _ angle: Double,
                         color: String = "#D4D3C8") {
        mark("rect", x, y, length, 0.085, angle, color)
    }

    mutating func parkCar(x: Double, y: Double, angle: Double, parallel: Bool) {
        let model = rng.pick(Vehicles.all(in: v.vehicleClass))
        let palette = ["#A4B7C6", "#EAEBE9", "#762F39", "#354D61", "#4C5259", "#2E6358", "#D2B998"]
        let color = rng.pick(palette)
        let backwards = rng.pick([0.0, Double.pi])
        let drift = rng.value(-0.42, 0.42)
        let skew = rng.value(-0.14, 0.14)
        let reach = rng.value(-0.75, 0.42)
        let length = min(model.length, v.length + 0.48)
        let px = x + cos(angle) * reach - sin(angle) * drift
        let py = y + sin(angle) * reach + cos(angle) * drift
        guard place("car", px, py, length, model.width, angle + skew + backwards, paint: color)
                || place("car", x, y, length, model.width, angle + backwards, paint: color) else { return }
        let line = (model.width + 0.72) / 2
        for s in [-1.0, 1.0] {
            stripe(x - sin(angle) * line * s, y + cos(angle) * line * s, length + 0.44, angle)
        }
        if !parallel {
            stripe(x + cos(angle) * (length / 2 + 0.22),
                   y + sin(angle) * (length / 2 + 0.22), line * 2, angle + .pi / 2)
        }
    }

    /// Fit bollards around the common entrance and between pull-up areas.
    /// Every placement respects every alternative's full swept envelope.
    mutating func pinchPoints() {
        let half = v.width / (2 * v.spriteBodyFrac)
        let gap = 0.16 + Double(5 - seed.tier.rawValue) * 0.065
        let approach = routes[0].swept
        for i in stride(from: 0, to: approach.count, by: 9) {
            let p = approach[i]
            if p.x > entryX + 0.5 { break }
            for side in [-1.0, 1.0] {
                for step in 0..<9 {
                    let d = side * (half + gap + 0.23 + Double(step) * 0.25)
                    if place("post", p.x - sin(p.angle) * d, p.y + cos(p.angle) * d,
                             0.44, 0.40, p.angle) { break }
                }
            }
        }
        for t in targets {
            for side in [-1.0, 1.0] {
                let d = side * (half + gap + 0.24)
                place("barrier", t.x, laneY + d, v.length * 0.48, 0.34)
            }
        }
    }

    mutating func edgeDetails() {
        let last = width - dx
        // Gate at the entrance, lane markings and pedestrian crossing.
        let opening = v.width / (2 * v.spriteBodyFrac) + 0.42 + 0.11 * Double(5 - seed.tier.rawValue)
        for s in [-1.0, 1.0] {
            let edge = s * (opening + 0.30)
            place(site == .village ? "wall" : "post", v.length * 0.23, edge, 0.62, 0.48)
        }
        let laneColor = site == .street ? "#EFC55C" : "#D0D5D5"
        for x in stride(from: entryX + 1.1, to: last - 1.3, by: 3.3) {
            stripe(x, laneY, 1.5, 0, color: laneColor)
        }
        mark("arrow", entryX + 2.1, laneY + aisle * 0.44, 2.2, 0, 0, "#D0D5D5")
        if site == .hospital || site == .mall {
            for i in -4...4 {
                mark("rect", entryX + 1.0, laneY + Double(i) * aisle / 5, 1.65, 0.24, 0, "#DADCD8")
            }
        }
        if site == .hospital {
            for s in [-1.0, 1.0] {
                mark("rect", entryX + 1.0, laneY + s * (aisle + 1.45), 2.5, 2.5, 0, "#AB424A")
                for a in [0.0, Double.pi / 2] {
                    mark("rect", entryX + 1.0, laneY + s * (aisle + 1.45), 1.65, 0.52, a, "#FFFFFF")
                }
            }
        }
        for s in [-1.0, 1.0] {
            let far = s < 0 ? -dy : height - dy
            let edge = far - s * 0.52
            let middle = width / 2 - dx
            switch site {
            case .residential, .village:
                for x in stride(from: -dx + 2.1, to: last - 1.5, by: 4.5) {
                    place(site == .village ? "wall" : "hedge", x, edge, 3.60, 0.56)
                }
                // A fenced mouth forces drivers to set up their approach.
                for x in stride(from: 0.0, to: entryX + 0.1, by: 1.55) {
                    for step in 0..<6 {
                        let y = s * (opening + 0.36 + Double(step) * 0.56)
                        if place("wall", x, y, 1.42, 0.42) { break }
                    }
                }
            case .mall, .office:
                stripe(middle, edge, width - 0.4, 0, color: "#E8BF59")
                for x in stride(from: entryX + 2, to: last - 0.9, by: large ? 10.2 : 7.8) {
                    place("post", x, laneY + s * (aisle + 0.7), 0.66, 0.66)
                    place("post", x, edge, 0.68, 0.68)
                }
                if site == .office {
                    place("barrier", entryX, laneY + s * (aisle - 0.35), v.length, 0.38)
                }
            case .street:
                place("wall", middle, edge, width - 0.30, 0.24, paint: "#B9B9AC")
                stripe(middle, laneY + s * aisle, width - 0.6, 0)
            case .hospital:
                for x in stride(from: entryX + 3, to: last - 1, by: 6.0) {
                    place("cone", x, laneY + s * (aisle - 0.2), 0.48, 0.48)
                }
                place("hedge", middle, edge, width - 0.30, 0.54)
            case .garage:
                place("wall", middle, edge, width - 0.30, 0.5)
            case .freight:
                for x in stride(from: -dx + 3.4, to: last - 3.1, by: 6.6) {
                    place("platform", x, edge, 6.15, 0.74)
                    stripe(x, edge - s * 0.55, 5.8, 0, color: "#FFBD3B")
                }
            }
        }
    }

    mutating func neighbours() {
        for t in targets {
            let parallel = abs(sin(t.angle)) < 0.1
            let sign = t.y > laneY ? 1.0 : -1.0
            let a = parallel ? 0.0 : t.angle + (t.entry == .forward ? 0 : .pi)
            let c = cos(a), s = sin(a)
            for side in [-1.0, 1.0] {
                if parallel {
                    let space = t.w / 2 + v.length / 2 + 0.40
                    parkCar(x: t.x + side * space, y: t.y, angle: a, parallel: true)
                    continue
                }
                let edge = side * (t.h / 2 + 0.36)
                let x = t.x - s * edge, y = t.y + c * edge
                if site == .garage || site == .village || t.label == "800" {
                    if !place("wall", x, y, t.w * 0.91, 0.35, a) {
                        place("wall", x + c * t.w * 0.25, y + s * t.w * 0.25, t.w * 0.38, 0.35, a)
                    }
                } else if t.label == "350" || site == .mall {
                    place("post", x, y, 0.52, 0.52, a)
                }
                if site != .garage && t.label != "100" {
                    let pitch = side * (t.h / 2 + v.width * 0.62 + 0.22)
                    parkCar(x: t.x - s * pitch, y: t.y + c * pitch, angle: a, parallel: false)
                }
            }
            if parallel {
                place(site == .village ? "wall" : "hedge", t.x, t.y + sign * (t.h / 2 + 0.34),
                      t.w, 0.35)
            } else {
                let d = t.w / 2 + 0.32
                place(site == .garage ? "wall" : "barrier", t.x + c * d, t.y + s * d,
                      t.h * 0.86, 0.25, a + .pi / 2)
            }
        }
    }

    mutating func fillRows() {
        for side in [-1.0, 1.0] {
            let parallel = site == .street || (site == .residential && side == parallelRow)
            let step = parallel ? v.length + 1.1 : (large ? 3.75 : 2.85)
            var x = -dx + step / 2 + 0.5
            while x < width - dx - step / 2 {
                if Task.isCancelled { return }
                defer { x += step }
                if site == .hospital && abs(x - entryX - 1) < 2.5 { continue }
                let y = laneY + side * (aisle + (parallel ? v.width : v.length) / 2 + 0.4)
                let a = parallel ? 0 : side * (site == .office ? 65.0 : 90.0) * Geometry.deg2rad
                switch site {
                case .freight:
                    let len = large ? min(v.length, 10.5) : 5.2
                    let paint = rng.pick(["#3F637A", "#A1533E", "#537369"])
                    if !place("container", x, y, len, 2.4, a, paint: paint) {
                        place("shelf", x, y + side, 2.7, 1.35, a)
                    }
                case .garage, .village:
                    place("wall", x, y, v.length * 0.96, 0.38, a)
                default:
                    parkCar(x: x, y: y, angle: a, parallel: parallel)
                }
            }
        }
        // A delivery van occupying part of the lane, or a car
        // stopped short of its lines. Only place where every route fits.
        if site == .residential || site == .hospital || site == .street {
            let van = large ? 7.6 : 4.65
            for side in [-1.0, 1.0] {
                if place("car", entryX + v.length, laneY + side * (aisle - 0.18),
                         van, large ? 2.38 : 1.88, side * 0.08, paint: "#CDD2CC") { break }
            }
        }
    }

    mutating func build(attempt: Int) -> GeneratedChallenge? {
        plan()
        guard prepareBounds(), !Task.isCancelled else { return nil }
        if tight { pinchPoints() }
        edgeDetails()
        neighbours()
        fillRows()
        guard !Task.isCancelled else { return nil }
        let goals = targets.map { target -> Target in
            var moved = target
            moved.x += dx
            moved.y += dy
            return moved
        }
        // Smaller lots omit some ranks. Choose the nearest available
        // score, breaking ties towards the more demanding space.
        let desired = ParkingSite.values[seed.tier.index]
        let assigned = goals.indices.min { i, j in
            let a = Int(goals[i].label ?? "") ?? 0
            let b = Int(goals[j].label ?? "") ?? 0
            let da = abs(a - desired), db = abs(b - desired)
            return da == db ? a > b : da < db
        } ?? 0
        // Validate the exact same full lot for both formats before
        // restricting L1 to its single assigned space.
        var level = Level(id: "random-" + seed.code, name: seed.code, description: "",
                          par: max(1, 5 - seed.tier.rawValue),
                          bounds: Bounds(x: 0, y: 0, w: width, h: height),
                          start: StartPose(x: dx, y: dy, angle: 0), target: goals[0],
                          items: items, background: site.asphalt, custom: true,
                          group: "parkingLot", scenery: scenery, stages: [goals], mapType: v.vehicleClass)
        let verified = GeneratedChallenge(level: level, seed: seed, score: 0, attempt: attempt)
        guard verified.fits(v) else { return nil }
        let scenario = ScenarioBuilder.build(level, vehicle: v)
        for i in routes.indices {
            guard routes[i].verifies(scenario, index: i) else { return nil }
        }
        if !seed.format.isFree {
            level.target = goals[assigned]
            level.stages = [[goals[assigned]]]
            for i in goals.indices where i != assigned {
                let t = goals[i]
                level.items.append(LevelItem(id: "empty-\(i)", type: "bay", x: t.x, y: t.y,
                                             w: t.w, h: t.h, angle: t.angle + .pi, color: "#C0C6C8"))
            }
        }
        return GeneratedChallenge(level: level, seed: seed, score: 0, attempt: attempt)
    }
}
