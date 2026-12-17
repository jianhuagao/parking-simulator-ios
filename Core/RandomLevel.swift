import Foundation

/// Procedural "random challenge" maps: a fresh parking lot / street /
/// slalom every time, generated around one empty target bay.
///
/// Design notes:
/// - Seeded (SplitMix64) so tests can reproduce a map exactly; the app
///   passes a fresh random seed per challenge.
/// - Four templates: perpendicular lot (1–2 bay rows), parallel street
///   (vertical bay columns), cone slalom into a bay row, and an L-shaped
///   mix (perpendicular row + parallel column). Bays are painted `bay`
///   items; every bay except the target has a parked car in it.
/// - Vehicle-aware sizing: bay width/depth (and parallel bay length)
///   scale with the selected car, with a random tightness factor, so a
///   big SUV/MPV still fits — just with less slack when tightness rolls
///   high. Aisle/street widths also grow with vehicle length so the
///   target bay always has manoeuvring room in front of it.
/// - Every candidate is run through `LevelCodec.validateDetailed`;
///   generation retries with derived seeds until a map passes with no
///   hard errors, and falls back to a plain, roomy lot if that somehow
///   never happens. Obstacles are placed with clearance from the start
///   pose and from the target bay's approach corridor, so the route to
///   the bay is never blocked solid.
public enum RandomLevelGenerator {

    public enum Kind: String, Sendable, CaseIterable {
        case perpendicularLot
        case parallelStreet
        case coneSlalom
        case mixedL

        /// Stored in `Level.group` as "random-<rawValue>" so the app can
        /// localise the hint text per template.
        public var groupTag: String { "random-\(rawValue)" }
    }

    /// Generate a validated random level for `vehicle`.
    public static func generate(seed: UInt64, vehicle: Vehicle) -> Level {
        for attempt in 0..<40 {
            var rng = SplitMix64(seed: seed &+ UInt64(attempt) &* 0x9E3779B97F4A7C15)
            let level = build(rng: &rng, seed: seed, vehicle: vehicle)
            if LevelCodec.validateDetailed(level: level, vehicle: vehicle)
                .errors.isEmpty {
                return level
            }
        }
        return fallback(seed: seed, vehicle: vehicle)
    }

    // MARK: - RNG

    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - Builder state

    private struct Builder {
        var rng: SplitMix64
        let vehicle: Vehicle
        var items: [LevelItem] = []
        var counter = 0
        /// 0 = roomy, 1 = tight. Drives bay slack + obstacle density + par.
        let tightness: Double
        let bayWidth: Double   // perpendicular bay width (across heading)
        let bayDepth: Double   // perpendicular bay depth (along heading)
        let parallelLength: Double // parallel bay length (along heading)
        let parallelWidth: Double  // parallel bay width (across heading)

        init(rng: SplitMix64, vehicle: Vehicle) {
            self.rng = rng
            self.vehicle = vehicle
            tightness = Double.random(in: 0...1, using: &self.rng)
            // Slack shrinks as tightness grows, but a bay is never
            // narrower than the car + 0.5 m, whatever vehicle is picked.
            bayWidth = max(2.5, vehicle.width + 0.95 - 0.45 * tightness)
            bayDepth = max(5.0, vehicle.length + 0.55)
            parallelLength = vehicle.length + 2.7 - 1.3 * tightness
            parallelWidth = max(2.4, vehicle.width + 0.55 - 0.2 * tightness)
        }

        mutating func rand(_ lo: Double, _ hi: Double) -> Double {
            Double.random(in: lo...hi, using: &rng)
        }
        mutating func randInt(_ lo: Int, _ hi: Int) -> Int {
            Int.random(in: lo...hi, using: &rng)
        }
        mutating func chance(_ p: Double) -> Bool {
            Double.random(in: 0...1, using: &rng) < p
        }
        mutating func pick<T>(_ xs: [T]) -> T {
            xs[Int.random(in: 0..<xs.count, using: &rng)]
        }

        mutating func add(_ type: String, x: Double, y: Double,
                          w: Double, h: Double, angle: Double,
                          color: String? = nil) {
            counter += 1
            items.append(LevelItem(
                id: "rand-\(counter)", type: type,
                x: (x * 1000).rounded() / 1000,
                y: (y * 1000).rounded() / 1000,
                w: (w * 1000).rounded() / 1000,
                h: (h * 1000).rounded() / 1000,
                angle: angle, color: color))
        }

        static let carColors = ["#1565c0", "#c62828", "#eceff1", "#37474f",
                                "#2e7d32", "#6a1b9a", "#ef6c00", "#00838f",
                                "#5d4037", "#455a64", "#ad1457", "#283593"]

        /// One perpendicular bay (paint + optionally a parked car).
        /// `heading` is the parked car's nose direction (into the bay).
        mutating func perpendicularBay(x: Double, y: Double, heading: Double,
                                       occupied: Bool) {
            add("bay", x: x, y: y, w: bayDepth, h: bayWidth, angle: heading)
            if occupied {
                let len = min(bayDepth - 0.45, rand(4.15, 5.0))
                let wid = min(bayWidth - 0.55, rand(1.76, 1.95))
                // Slight random offset within the bay, like real parking.
                let along = rand(-0.12, 0.12), across = rand(-0.1, 0.1)
                add("car",
                    x: x + along * cos(heading) - across * sin(heading),
                    y: y + along * sin(heading) + across * cos(heading),
                    w: len, h: wid, angle: heading,
                    color: pick(Self.carColors))
            }
        }

        /// One parallel bay (paint + optionally a parked car).
        mutating func parallelBay(x: Double, y: Double, heading: Double,
                                  occupied: Bool) {
            add("bay", x: x, y: y, w: parallelLength, h: parallelWidth,
                angle: heading)
            if occupied {
                let len = min(parallelLength - 0.7, rand(4.15, 5.05))
                let wid = min(parallelWidth - 0.5, rand(1.76, 1.95))
                let along = rand(-0.25, 0.25), across = rand(-0.08, 0.08)
                add("car",
                    x: x + along * cos(heading) - across * sin(heading),
                    y: y + along * sin(heading) + across * cos(heading),
                    w: len, h: wid, angle: heading,
                    color: pick(Self.carColors))
            }
        }

        func targetForPerpendicular(x: Double, y: Double,
                                    heading: Double) -> Target {
            // Same convention as custom bays: parkDeep opposite the
            // nose-in heading; both nose-in and reverse-in count.
            Target(x: x, y: y, w: bayDepth, h: bayWidth, angle: heading,
                   headings: [heading, heading + .pi], tol: 12,
                   requireStop: true, parkDeep: heading + .pi)
        }

        func targetForParallel(x: Double, y: Double,
                               heading: Double) -> Target {
            // Parallel gaps need the whole car inside (no parkDeep).
            Target(x: x, y: y, w: parallelLength, h: parallelWidth,
                   angle: heading, headings: [heading, heading + .pi],
                   tol: 10, requireStop: true)
        }

        /// Scatter a few obstacles in `zone`, keeping clear of the start
        /// pose, the target approach corridor and existing solids.
        mutating func scatterObstacles(count: Int, zone: Bounds,
                                       keepClear: [CollisionShape],
                                       types: [String] = ["cone", "barrier",
                                                          "tree", "post"]) {
            var placed = 0, tries = 0
            while placed < count && tries < count * 30 {
                tries += 1
                let type = pick(types)
                let def = ItemDefs.all[type]!
                let angle = type == "barrier"
                    ? pick([0.0, .pi / 2, .pi / 4, -.pi / 4]) : 0.0
                let x = rand(zone.x + 1.2, zone.x + zone.w - 1.2)
                let y = rand(zone.y + 1.2, zone.y + zone.h - 1.2)
                // Inflated candidate: wants ~1.6 m of breathing room.
                let cand = CollisionShape(x: x, y: y, hw: def.w / 2 + 0.8,
                                          hh: def.h / 2 + 0.8, angle: angle)
                if keepClear.contains(where: { Collision.rectsOverlap(cand, $0) }) {
                    continue
                }
                let solids = items.filter { ItemDefs.isSolid($0.type) }
                if solids.contains(where: {
                    Collision.rectsOverlap(
                        cand,
                        CollisionShape(x: $0.x, y: $0.y, hw: $0.w / 2,
                                       hh: $0.h / 2, angle: $0.angle))
                }) { continue }
                add(type, x: x, y: y, w: def.w, h: def.h, angle: angle,
                    color: def.color)
                placed += 1
            }
        }
    }

    // MARK: - Templates

    private static func build(rng: inout SplitMix64, seed: UInt64,
                              vehicle: Vehicle) -> Level {
        var b = Builder(rng: rng, vehicle: vehicle)
        let kind = b.pick(Kind.allCases)
        let built: (bounds: Bounds, start: StartPose, target: Target, par: Int)
        switch kind {
        case .perpendicularLot: built = perpendicularLot(&b)
        case .parallelStreet: built = parallelStreet(&b)
        case .coneSlalom: built = coneSlalom(&b)
        case .mixedL: built = mixedL(&b)
        }
        rng = b.rng
        return Level(
            id: "random-\(seed)", name: "随机挑战",
            description: description(for: kind), par: built.par,
            bounds: built.bounds, start: built.start, target: built.target,
            items: b.items, background: b.pick(backgrounds), custom: true,
            difficulty: "Random", group: kind.groupTag)
    }

    private static let backgrounds = ["#474b52", "#43484f", "#4a4d52",
                                      "#41464d", "#484a4f"]

    private static func description(for kind: Kind) -> String {
        switch kind {
        case .perpendicularLot: return "随机停车场：找到空车位，停进去。"
        case .parallelStreet: return "随机街道：侧方停进空档。"
        case .coneSlalom: return "穿过雪糕筒，停进空车位。"
        case .mixedL: return "随机地图：找到空车位，停进去。"
        }
    }

    /// Aisle/street width that leaves room to swing into a bay.
    private static func aisleWidth(_ b: inout Builder) -> Double {
        max(9.0, b.vehicle.length + b.rand(4.0, 7.5))
    }

    /// Perpendicular bay row along the top (heading -90°) or bottom
    /// (heading +90°) edge. Returns bay centres.
    private static func bayRow(_ b: inout Builder, mapW: Double,
                               top: Bool) -> [(x: Double, y: Double)] {
        let n = max(8, Int((mapW - 6) / b.bayWidth))
        let span = Double(n) * b.bayWidth
        let x0 = (mapW - span) / 2 + b.bayWidth / 2
        let y = top ? b.bayDepth / 2 + 0.2 : 0 // bottom filled by caller
        return (0..<n).map { (x: x0 + Double($0) * b.bayWidth, y: y) }
    }

    private static func perpendicularLot(
        _ b: inout Builder
    ) -> (Bounds, StartPose, Target, Int) {
        let rows = b.chance(0.65) ? 2 : 1
        let mapW = b.rand(44, 68)
        let aisle = aisleWidth(&b)
        var mapH = Double(rows) * b.bayDepth + aisle + b.rand(0, 5)
        mapH = min(44, max(28, mapH))

        // Collect every bay, then choose the empty target among them
        // (avoid the very ends most of the time — middle bays are the
        // interesting challenge).
        var bays: [(x: Double, y: Double, heading: Double)] = []
        for (x, y) in bayRow(&b, mapW: mapW, top: true) {
            bays.append((x, y, -.pi / 2))
        }
        if rows == 2 {
            let y = mapH - b.bayDepth / 2 - 0.2
            for (x, _) in bayRow(&b, mapW: mapW, top: false) {
                bays.append((x, y, .pi / 2))
            }
        }
        let targetIndex = chooseTargetIndex(&b, count: bays.count)
        for (i, bay) in bays.enumerated() {
            b.perpendicularBay(x: bay.x, y: bay.y, heading: bay.heading,
                               occupied: i != targetIndex)
        }
        let t = bays[targetIndex]
        let target = b.targetForPerpendicular(x: t.x, y: t.y, heading: t.heading)

        // Start in the aisle, well away from the target bay.
        let aisleY = rows == 2 ? mapH / 2
            : b.bayDepth + (mapH - b.bayDepth) / 2
        let startX = t.x < mapW / 2 ? b.rand(mapW - 14, mapW - 6)
                                    : b.rand(6, 14)
        let start = StartPose(x: startX, y: aisleY,
                              angle: t.x < mapW / 2 ? .pi : 0)

        let corridor = CollisionShape(
            x: t.x, y: aisleY, hw: b.bayWidth / 2 + 1.6,
            hh: aisle / 2 + 1, angle: 0)
        let startShape = CollisionShape(
            x: start.x, y: start.y, hw: b.vehicle.length / 2 + 1.5,
            hh: b.vehicle.width / 2 + 1.5, angle: start.angle)
        let zone = Bounds(x: 0, y: b.bayDepth + 0.6,
                          w: mapW, h: mapH - Double(rows) * b.bayDepth - 1.2)
        b.scatterObstacles(count: b.randInt(2, 4 + Int(b.tightness * 4)),
                           zone: zone, keepClear: [corridor, startShape])
        let par = 1 + (b.tightness > 0.7 ? 1 : 0)
        return (Bounds(x: 0, y: 0, w: mapW, h: mapH), start, target, par)
    }

    private static func parallelStreet(
        _ b: inout Builder
    ) -> (Bounds, StartPose, Target, Int) {
        let columns = b.chance(0.7) ? 2 : 1
        let mapH = b.rand(36, 44)
        let street = max(11.0, b.vehicle.length + b.rand(5.5, 9))
        var mapW = Double(columns) * b.parallelWidth + street + b.rand(0, 8)
        mapW = min(68, max(40, mapW))

        let n = max(4, Int((mapH - 7) / b.parallelLength))
        let span = Double(n) * b.parallelLength
        let y0 = (mapH - span) / 2 + b.parallelLength / 2

        var bays: [(x: Double, y: Double, heading: Double)] = []
        // Left column: cars nose-up; right column: nose-down, like a
        // two-way street.
        for i in 0..<n {
            bays.append((b.parallelWidth / 2 + 0.2,
                         y0 + Double(i) * b.parallelLength, -.pi / 2))
        }
        if columns == 2 {
            for i in 0..<n {
                bays.append((mapW - b.parallelWidth / 2 - 0.2,
                             y0 + Double(i) * b.parallelLength, .pi / 2))
            }
        }
        let targetIndex = chooseTargetIndex(&b, count: bays.count)
        for (i, bay) in bays.enumerated() {
            b.parallelBay(x: bay.x, y: bay.y, heading: bay.heading,
                          occupied: i != targetIndex)
        }
        let t = bays[targetIndex]
        let target = b.targetForParallel(x: t.x, y: t.y, heading: t.heading)

        // Start mid-street at the far end from the target.
        let startY = t.y < mapH / 2 ? b.rand(mapH - 9, mapH - 5)
                                    : b.rand(5, 9)
        let start = StartPose(x: mapW / 2, y: startY,
                              angle: t.y < mapH / 2 ? -.pi / 2 : .pi / 2)

        let corridor = CollisionShape(
            x: mapW / 2, y: t.y, hw: street / 2 + 1,
            hh: b.parallelLength / 2 + 1.6, angle: 0)
        let startShape = CollisionShape(
            x: start.x, y: start.y, hw: b.vehicle.length / 2 + 1.5,
            hh: b.vehicle.width / 2 + 1.5, angle: start.angle)
        let zoneX = columns == 2 ? b.parallelWidth + 0.6 : b.parallelWidth + 0.6
        let zone = Bounds(x: zoneX, y: 0,
                          w: mapW - zoneX - (columns == 2 ? b.parallelWidth + 0.6 : 0),
                          h: mapH)
        b.scatterObstacles(count: b.randInt(2, 4 + Int(b.tightness * 4)),
                           zone: zone, keepClear: [corridor, startShape])
        let par = 1 + (b.tightness > 0.55 ? 1 : 0)
        return (Bounds(x: 0, y: 0, w: mapW, h: mapH), start, target, par)
    }

    private static func coneSlalom(
        _ b: inout Builder
    ) -> (Bounds, StartPose, Target, Int) {
        let mapW = b.rand(48, 68)
        let aisle = aisleWidth(&b) + b.rand(3, 6)
        var mapH = b.bayDepth + aisle + b.rand(0, 4)
        mapH = min(44, max(28, mapH))
        let top = b.chance(0.5)
        let heading = top ? -Double.pi / 2 : Double.pi / 2
        let rowY = top ? b.bayDepth / 2 + 0.2 : mapH - b.bayDepth / 2 - 0.2

        let row = bayRow(&b, mapW: mapW, top: top)
        let targetIndex = chooseTargetIndex(&b, count: row.count)
        for (i, bay) in row.enumerated() {
            b.perpendicularBay(x: bay.x, y: rowY, heading: heading,
                               occupied: i != targetIndex)
        }
        let t = row[targetIndex]
        let target = b.targetForPerpendicular(x: t.x, y: rowY, heading: heading)

        // Start at one end of the aisle, drive the slalom, then park.
        let startLeft = b.chance(0.5)
        let aisleCentreY = top ? b.bayDepth + (mapH - b.bayDepth) / 2
                               : (mapH - b.bayDepth) / 2
        let start = StartPose(x: startLeft ? 6 : mapW - 6, y: aisleCentreY,
                              angle: startLeft ? 0 : .pi)

        // Two staggered cone lines; gaps stay wide (spacing ≥ 7 m) and
        // the target approach corridor + start area stay clear.
        let spacing = b.rand(7.5, 9.5)
        let lineGap = max(4.5, (mapH - b.bayDepth) * 0.32)
        for line in 0..<2 {
            let dir: Double = top ? 1 : -1
            let y = aisleCentreY + dir * (line == 0 ? -lineGap / 2 : lineGap / 2)
            var x = b.rand(9, 13) + (line == 1 ? spacing / 2 : 0)
            while x < mapW - 7 {
                let nearTarget = abs(x - t.x) < b.bayWidth / 2 + 2.6
                let nearStart = hypot(x - start.x, y - start.y) < 7
                if !nearTarget && !nearStart {
                    b.add("cone", x: x, y: y + b.rand(-0.4, 0.4),
                          w: 0.5, h: 0.5, angle: 0, color: "#e65100")
                }
                x += spacing
            }
        }
        // A couple of trees/barriers in the far corners for flavour.
        let corridor = CollisionShape(
            x: t.x, y: aisleCentreY, hw: b.bayWidth / 2 + 1.6,
            hh: aisle / 2, angle: 0)
        let startShape = CollisionShape(
            x: start.x, y: start.y, hw: b.vehicle.length / 2 + 1.5,
            hh: b.vehicle.width / 2 + 1.5, angle: start.angle)
        let zone = Bounds(x: 0, y: top ? b.bayDepth + 0.6 : 0,
                          w: mapW, h: mapH - b.bayDepth - 0.6)
        b.scatterObstacles(count: b.randInt(1, 3), zone: zone,
                           keepClear: [corridor, startShape],
                           types: ["tree", "barrier", "post"])
        let par = 2 + (b.tightness > 0.75 ? 1 : 0)
        return (Bounds(x: 0, y: 0, w: mapW, h: mapH), start, target, par)
    }

    private static func mixedL(
        _ b: inout Builder
    ) -> (Bounds, StartPose, Target, Int) {
        let mapW = b.rand(48, 68)
        let mapH = b.rand(34, 44)

        // Perpendicular row along the top…
        let row = bayRow(&b, mapW: mapW, top: true)
        var bays: [(x: Double, y: Double, heading: Double, parallel: Bool)] =
            row.map { ($0.x, $0.y, -.pi / 2, false) }
        // …and a parallel column down the left side, below the row.
        let colX = b.parallelWidth / 2 + 0.2
        var y = b.bayDepth + 2 + b.parallelLength / 2
        while y + b.parallelLength / 2 <= mapH - 1 {
            bays.append((colX, y, -.pi / 2, true))
            y += b.parallelLength
        }
        let targetIndex = chooseTargetIndex(&b, count: bays.count)
        for (i, bay) in bays.enumerated() {
            if bay.parallel {
                b.parallelBay(x: bay.x, y: bay.y, heading: bay.heading,
                              occupied: i != targetIndex)
            } else {
                b.perpendicularBay(x: bay.x, y: bay.y, heading: bay.heading,
                                   occupied: i != targetIndex)
            }
        }
        let t = bays[targetIndex]
        let target = t.parallel
            ? b.targetForParallel(x: t.x, y: t.y, heading: t.heading)
            : b.targetForPerpendicular(x: t.x, y: t.y, heading: t.heading)

        // Start bottom-right, the open corner of the L.
        let start = StartPose(x: b.rand(mapW - 13, mapW - 7),
                              y: b.rand(mapH - 8, mapH - 5), angle: .pi)
        let corridor = t.parallel
            ? CollisionShape(x: mapW / 2, y: t.y, hw: mapW / 2,
                             hh: b.parallelLength / 2 + 1.6, angle: 0)
            : CollisionShape(x: t.x, y: mapH / 2, hw: b.bayWidth / 2 + 1.6,
                             hh: mapH / 2, angle: 0)
        let startShape = CollisionShape(
            x: start.x, y: start.y, hw: b.vehicle.length / 2 + 1.5,
            hh: b.vehicle.width / 2 + 1.5, angle: start.angle)
        let zone = Bounds(x: b.parallelWidth + 1, y: b.bayDepth + 0.6,
                          w: mapW - b.parallelWidth - 1,
                          h: mapH - b.bayDepth - 0.6)
        b.scatterObstacles(count: b.randInt(3, 5 + Int(b.tightness * 4)),
                           zone: zone, keepClear: [corridor, startShape])
        let par = (t.parallel ? 2 : 1) + (b.tightness > 0.7 ? 1 : 0)
        return (Bounds(x: 0, y: 0, w: mapW, h: mapH), start, target, par)
    }

    /// Prefer a middle bay for the target; ends are too easy.
    private static func chooseTargetIndex(_ b: inout Builder,
                                          count: Int) -> Int {
        if count > 4 && b.chance(0.85) {
            return b.randInt(1, count - 2)
        }
        return b.randInt(0, count - 1)
    }

    /// Plain roomy lot, used only if 40 seeded attempts all fail
    /// validation (should not happen; kept as a safety net).
    private static func fallback(seed: UInt64, vehicle: Vehicle) -> Level {
        var b = Builder(rng: SplitMix64(seed: seed), vehicle: vehicle)
        let mapW = 56.0, mapH = 34.0
        let row = bayRow(&b, mapW: mapW, top: true)
        let targetIndex = row.count / 2
        for (i, bay) in row.enumerated() {
            b.perpendicularBay(x: bay.x, y: bay.y, heading: -.pi / 2,
                               occupied: i != targetIndex)
        }
        let t = row[targetIndex]
        return Level(
            id: "random-\(seed)", name: "随机挑战",
            description: description(for: .perpendicularLot), par: 1,
            bounds: Bounds(x: 0, y: 0, w: mapW, h: mapH),
            start: StartPose(x: 7, y: mapH - 7, angle: 0),
            target: b.targetForPerpendicular(x: t.x, y: t.y, heading: -.pi / 2),
            items: b.items, background: backgrounds[0], custom: true,
            difficulty: "Random", group: Kind.perpendicularLot.groupTag)
    }
}
