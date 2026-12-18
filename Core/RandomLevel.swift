import Foundation

/// Procedural "random challenge" maps: a compact lot split in two by a
/// wall with one random gap. The car starts on one side; the target bay
/// and a dense, messy field of props are on the other, so every map is
/// "thread the gap, pick through the clutter, park".
///
/// Design notes:
/// - Seeded (SplitMix64) so tests can reproduce a map exactly; the app
///   passes a fresh random seed per challenge.
/// - Maps are small (34–44 × 24–32 m). A partition wall (with barrier
///   accents) runs across the middle with a single gap at a random
///   position; the whole map may be mirrored for variety.
/// - Four target-side layouts: perpendicular bay row on the far edge,
///   parallel bay column, bay row on the top/bottom edge behind cone
///   lines, and a mixed L (far row + top row). Every bay except the
///   target has a parked car in it.
/// - The target side is deliberately dense: extra parked cars at odd
///   angles, cone clusters, barriers, short walls, trees, posts,
///   hedges, curbs and islands, scaled by a random tightness factor.
/// - Reachability is by construction: a corridor (start → gap →
///   approach point → target bay) is kept clear of every scattered
///   prop, with turning room at the waypoints. Bay/gap sizes scale
///   with the selected vehicle, so a big SUV/MPV still fits.
/// - Every candidate is run through `LevelCodec.validateDetailed`;
///   generation retries with derived seeds until a map passes with no
///   hard errors, with a plain partitioned lot as a safety net.
/// - Large vehicles get the same partitioned design at yard scale:
///   map, bays, gap, aisle and clutter all derive from the vehicle's
///   real dimensions (a 12 m bus needs a ~14 m aisle to swing into a
///   bay), parked props are buses/trucks, and containers / loading
///   platforms join the clutter. Car generation is unchanged.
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
        // Articulated outfits: size the yard for the trailer body
        // (the judged end) via a rigid surrogate, then validate
        // against the real outfit so the trailer start is clear.
        let sizing = sizingVehicle(for: vehicle)
        for attempt in 0..<40 {
            var rng = SplitMix64(seed: seed &+ UInt64(attempt) &* 0x9E3779B97F4A7C15)
            let level = build(rng: &rng, seed: seed, vehicle: sizing)
            if LevelCodec.validateDetailed(level: level, vehicle: vehicle)
                .errors.isEmpty {
                return level
            }
        }
        return fallback(seed: seed, vehicle: sizing)
    }

    static func sizingVehicle(for vehicle: Vehicle) -> Vehicle {
        guard let trailer = vehicle.trailer else { return vehicle }
        var surrogate = vehicle
        surrogate.trailer = nil
        surrogate.length = trailer.bodyLength
        surrogate.width = trailer.bodyWidth
        surrogate.wheelbase = max(2.0, trailer.hitchToAxle * 0.8)
        surrogate.rearOverhang = max(0.6, trailer.rearOverhang)
        return surrogate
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
        /// 0 = roomy, 1 = tight. Drives bay/gap slack + density + par.
        let tightness: Double
        let bayWidth: Double   // perpendicular bay width (across heading)
        let bayDepth: Double   // perpendicular bay depth (along heading)
        let parallelLength: Double // parallel bay length (along heading)
        let parallelWidth: Double  // parallel bay width (across heading)
        var large: Bool { vehicle.vehicleClass == .large }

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

        /// Parked-vehicle size for bay/clutter props: cars keep the
        /// original random sizes; large maps park real buses/trucks
        /// from the large pool that fit the bay.
        mutating func parkedSize(maxLength: Double, carLenHi: Double = 5.0) -> (len: Double, wid: Double) {
            if large {
                let pool = Vehicles.all(in: .large)
                    .filter { $0.length <= maxLength }
                let v = pool.isEmpty ? Vehicles.all(in: .large)[0] : pick(pool)
                return (min(v.length, maxLength), v.width)
            }
            return (rand(4.15, carLenHi), rand(1.76, 1.95))
        }

        /// One perpendicular bay (paint + optionally a parked car).
        /// `heading` is the parked car's nose direction (into the bay).
        mutating func perpendicularBay(x: Double, y: Double, heading: Double,
                                       occupied: Bool) {
            add("bay", x: x, y: y, w: bayDepth, h: bayWidth, angle: heading)
            if occupied {
                let size = parkedSize(maxLength: bayDepth - 0.45)
                let len = min(bayDepth - 0.45, size.len)
                let wid = min(bayWidth - 0.55, size.wid)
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
                let size = parkedSize(maxLength: parallelLength - 0.7, carLenHi: 5.05)
                let len = min(parallelLength - 0.7, size.len)
                let wid = min(parallelWidth - 0.5, size.wid)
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

        /// Try to place one prop in `zone`, keeping `clearance` metres
        /// from the corridor shapes and from everything already placed
        /// (bay paint included, so clutter never sits in a bay).
        @discardableResult
        mutating func place(_ type: String, w: Double, h: Double,
                            angle: Double, zone: Bounds,
                            keepClear: [CollisionShape],
                            clearance: Double = 0.55,
                            color: String? = nil) -> Bool {
            for _ in 0..<(large ? 90 : 40) {
                let x = rand(zone.x + 0.8, zone.x + zone.w - 0.8)
                let y = rand(zone.y + 0.8, zone.y + zone.h - 0.8)
                let cand = CollisionShape(x: x, y: y,
                                          hw: w / 2 + clearance,
                                          hh: h / 2 + clearance,
                                          angle: angle)
                // Corners of the un-inflated prop must stay on the map
                // side of the zone (zone already insets from bounds).
                let plain = CollisionShape(x: x, y: y, hw: w / 2,
                                           hh: h / 2, angle: angle)
                if !Collision.corners(plain).allSatisfy({
                    $0.x >= zone.x - 0.7 && $0.x <= zone.x + zone.w + 0.7
                        && $0.y >= zone.y - 0.7
                        && $0.y <= zone.y + zone.h + 0.7
                }) { continue }
                if keepClear.contains(where: {
                    Collision.rectsOverlap(cand, $0)
                }) { continue }
                if items.contains(where: {
                    Collision.rectsOverlap(
                        cand,
                        CollisionShape(x: $0.x, y: $0.y, hw: $0.w / 2,
                                       hh: $0.h / 2, angle: $0.angle))
                }) { continue }
                add(type, x: x, y: y, w: w, h: h, angle: angle,
                    color: color ?? ItemDefs.all[type]?.color)
                return true
            }
            return false
        }
    }

    // MARK: - Partitioned layout

    private static func build(rng: inout SplitMix64, seed: UInt64,
                              vehicle: Vehicle) -> Level {
        var b = Builder(rng: rng, vehicle: vehicle)
        let kind = b.pick(Kind.allCases)
        let level = partitioned(&b, seed: seed, kind: kind)
        rng = b.rng
        // Mirror for variety: start may end up on any side.
        return mirrored(level, flipX: b.chance(0.5), flipY: b.chance(0.5))
    }

    private static let backgrounds = ["#474b52", "#43484f", "#4a4d52",
                                      "#41464d", "#484a4f"]

    private static func description(for kind: Kind) -> String {
        switch kind {
        case .perpendicularLot: return "穿过隔墙缺口，在杂乱的另一侧找到空车位停进去。"
        case .parallelStreet: return "穿过隔墙缺口，侧方停进另一侧的空档。"
        case .coneSlalom: return "穿过缺口和雪糕筒阵，停进空车位。"
        case .mixedL: return "穿过隔墙缺口，在杂乱的另一侧找到空车位。"
        }
    }

    /// Canonical layout: start west of the partition, target east.
    private static func partitioned(_ b: inout Builder, seed: UInt64,
                                    kind: Kind) -> Level {
        let vehicle = b.vehicle
        let mapW: Double
        let mapH: Double
        let partX: Double
        if b.large {
            // Yard scale: east side = bay depth + a real turning
            // aisle (a 12 m bus sweeps ~12.5 m at the front corner,
            // so the aisle in front of the bays is ~1.15x length);
            // west side is a manoeuvring yard a bus-length deep.
            let aisleW = max(vehicle.length * 1.15, vehicle.length + 2.2)
            let eastW = b.bayDepth + aisleW + b.rand(1, 4)
            let westW = vehicle.length + b.rand(9, 14)
            mapW = westW + eastW
            partX = westW
            switch kind {
            case .perpendicularLot:
                mapH = max(b.rand(30, 38), vehicle.length * 2.7)
            case .parallelStreet:
                // Three parallel bays of bus length stack tall.
                mapH = 3 * b.parallelLength + b.rand(6, 12)
            case .coneSlalom:
                mapH = b.bayDepth + aisleW + b.rand(10, 16)
            case .mixedL:
                mapH = max(b.bayDepth + aisleW + b.rand(8, 14),
                           vehicle.length * 2.7)
            }
        } else {
            mapW = b.rand(vehicle.length > 5.1 ? 38 : 34, 44)
            mapH = b.rand(24, 32)
            // Target side gets the bigger share; start side a yard.
            partX = min(mapW - 19, max(13, mapW - b.rand(19, 24)))
        }
        let gapW = vehicle.width + 3.4 - 1.1 * b.tightness + b.rand(0, 0.5)
        let aisleHalf = (vehicle.length + 2.6) / 2

        // Gap position: keep it clear of the target bay row's aisle
        // for top/bottom-row layouts so the route never crosses bays.
        var gapLo = gapW / 2 + 2.5
        var gapHi = mapH - gapW / 2 - 2.5
        let topRow = kind == .coneSlalom && b.chance(0.5)
        if kind == .coneSlalom && topRow {
            gapLo = max(gapLo, b.bayDepth + aisleHalf + 1)
        } else if kind == .coneSlalom {
            gapHi = min(gapHi, mapH - b.bayDepth - aisleHalf - 1)
        }
        let gapCy = b.rand(gapLo, max(gapLo + 0.5, gapHi))

        // --- Target bays on the east side ---
        var bays: [(x: Double, y: Double, heading: Double, parallel: Bool)] = []
        func rightRow() {
            let n = max(5, Int((mapH - 2) / b.bayWidth))
            let span = Double(n) * b.bayWidth
            let y0 = (mapH - span) / 2 + b.bayWidth / 2
            for i in 0..<n {
                bays.append((mapW - b.bayDepth / 2 - 0.2,
                             y0 + Double(i) * b.bayWidth, 0, false))
            }
        }
        func edgeRow(top: Bool) {
            let heading = top ? -Double.pi / 2 : Double.pi / 2
            let y = top ? b.bayDepth / 2 + 0.2
                        : mapH - b.bayDepth / 2 - 0.2
            let x0 = partX + 2.5
            let n = max(4, Int((mapW - x0 - 1) / b.bayWidth))
            for i in 0..<n {
                bays.append((x0 + b.bayWidth / 2 + Double(i) * b.bayWidth,
                             y, heading, false))
            }
        }
        switch kind {
        case .perpendicularLot:
            rightRow()
        case .parallelStreet:
            let heading = b.chance(0.5) ? Double.pi / 2 : -Double.pi / 2
            let n = max(3, Int((mapH - 3) / b.parallelLength))
            let span = Double(n) * b.parallelLength
            let y0 = (mapH - span) / 2 + b.parallelLength / 2
            for i in 0..<n {
                bays.append((mapW - b.parallelWidth / 2 - 0.2,
                             y0 + Double(i) * b.parallelLength,
                             heading, true))
            }
        case .coneSlalom:
            edgeRow(top: topRow)
        case .mixedL:
            rightRow()
            edgeRow(top: b.chance(0.5))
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
        // Approach point in the aisle in front of the target bay.
        let approach: Vec2
        if t.parallel {
            approach = Vec2(x: t.x - b.parallelWidth / 2 - aisleHalf, y: t.y)
        } else if t.heading == 0 {
            approach = Vec2(x: t.x - b.bayDepth / 2 - aisleHalf, y: t.y)
        } else if t.heading < 0 {
            approach = Vec2(x: t.x, y: t.y + b.bayDepth / 2 + aisleHalf)
        } else {
            approach = Vec2(x: t.x, y: t.y - b.bayDepth / 2 - aisleHalf)
        }

        // --- Start on the west side, facing the gap ---
        let startX = b.large
            ? b.rand(vehicle.length / 2 + 1.5,
                     partX - vehicle.length / 2 - 2.5)
            : b.rand(4.5, max(5.5, partX - vehicle.length / 2 - 2))
        let startY = b.large
            ? b.rand(vehicle.length / 2 + 1, mapH - vehicle.length / 2 - 1)
            : b.rand(4, mapH - 4)
        let startAngle = atan2(gapCy - startY, partX - startX)
            + b.rand(-0.25, 0.25)
        let start = StartPose(x: startX, y: startY, angle: startAngle)

        // --- Partition wall with one gap ---
        addPartition(&b, partX: partX, mapH: mapH,
                     gapTop: gapCy - gapW / 2, gapBottom: gapCy + gapW / 2)

        // --- Reachability corridor, kept clear of all clutter ---
        let mouth = b.large ? vehicle.length / 2 + 1 : 3.5
        let waypoints = [Vec2(x: start.x, y: start.y),
                         Vec2(x: partX - mouth, y: gapCy),
                         Vec2(x: partX + mouth, y: gapCy),
                         Vec2(x: approach.x, y: gapCy),
                         approach,
                         Vec2(x: t.x, y: t.y)]
        var corridor: [CollisionShape] = []
        for i in 0..<(waypoints.count - 1) {
            let a = waypoints[i], c = waypoints[i + 1]
            let len = hypot(c.x - a.x, c.y - a.y)
            if len < 0.5 { continue }
            corridor.append(CollisionShape(
                x: (a.x + c.x) / 2, y: (a.y + c.y) / 2,
                hw: len / 2, hh: vehicle.width / 2 + 0.85,
                angle: atan2(c.y - a.y, c.x - a.x)))
        }
        for wp in waypoints.dropFirst().dropLast() {
            // Turning room at each bend / at the gap mouths.
            let r = vehicle.length / 2 + 0.7
            corridor.append(CollisionShape(x: wp.x, y: wp.y,
                                           hw: r, hh: r, angle: 0))
        }

        // --- Dense clutter, mostly on the target side ---
        let east = Bounds(x: partX + 0.8, y: 0.4,
                          w: mapW - partX - 1.2, h: mapH - 0.8)
        let west = Bounds(x: 0.4, y: 0.4, w: partX - 1.2, h: mapH - 0.8)
        clutter(&b, zone: east, corridor: corridor, dense: true,
                coneLines: kind == .coneSlalom)
        clutter(&b, zone: west, corridor: corridor, dense: false,
                coneLines: false)

        let par = 2 + (b.tightness > 0.45 ? 1 : 0)
            + (b.tightness > 0.8 || kind == .parallelStreet ? 1 : 0)
            + (b.large && vehicle.length > 10 ? 1 : 0)
        return Level(
            id: "random-\(seed)", name: "随机挑战",
            description: description(for: kind), par: par,
            bounds: Bounds(x: 0, y: 0, w: mapW, h: mapH),
            start: start, target: target,
            items: b.items, background: b.pick(backgrounds), custom: true,
            difficulty: "Random", group: kind.groupTag,
            mapType: vehicle.vehicleClass)
    }

    /// Wall chunks (with occasional barrier accents) above and below
    /// the gap, plus cones marking the gap mouths.
    private static func addPartition(_ b: inout Builder, partX: Double,
                                     mapH: Double, gapTop: Double,
                                     gapBottom: Double) {
        for (y0, y1) in [(0.0, gapTop), (gapBottom, mapH)] {
            var y = y0
            while y < y1 - 0.3 {
                let len = min(b.large ? b.rand(5, 9) : b.rand(3, 6), y1 - y)
                if b.chance(0.22) {
                    b.add("barrier", x: partX, y: y + len / 2,
                          w: len, h: b.large ? 0.45 : 0.35,
                          angle: .pi / 2, color: "#f9a825")
                } else {
                    b.add("wall", x: partX, y: y + len / 2,
                          w: len, h: b.large ? 0.5 : 0.4,
                          angle: .pi / 2, color: "#7a7d82")
                }
                y += len
            }
        }
        for gy in [gapTop - 0.55, gapBottom + 0.55] {
            b.add("cone", x: partX, y: gy, w: 0.5, h: 0.5, angle: 0,
                  color: "#e65100")
        }
    }

    /// Scatter clutter in a zone. The east (target) side gets a dense
    /// mix; the west yard only a light scattering.
    private static func clutter(_ b: inout Builder, zone: Bounds,
                                corridor: [CollisionShape], dense: Bool,
                                coneLines: Bool) {
        let t = b.tightness
        // Extra parked cars at odd angles.
        let cars = dense ? b.randInt(5, 7 + Int(t * 3)) + (b.large ? 2 : 0) : b.randInt(1, 3)
        for _ in 0..<cars {
            let angle: Double = b.pick([0.0, Double.pi / 2, Double.pi / 4, -Double.pi / 4,
                                Double.pi / 6, -Double.pi / 6, Double.pi / 3, -Double.pi / 3])
                + b.rand(-0.08, 0.08)
            let size = b.parkedSize(maxLength: 12.5, carLenHi: 5.05)
            b.place("car", w: size.len, h: size.wid,
                    angle: angle, zone: zone, keepClear: corridor,
                    clearance: b.large ? 0.7 : 0.45,
                    color: b.pick(Builder.carColors))
        }
        // Cone clusters (short lines / arcs) and, for the slalom kind,
        // two staggered cone lines across the target side.
        if coneLines {
            for line in 0..<2 {
                let y = zone.y + zone.h * (line == 0 ? 0.38 : 0.62)
                    + b.rand(-1, 1)
                var x = zone.x + b.rand(2, 4) + (line == 1 ? 2.2 : 0)
                while x < zone.x + zone.w - 2 {
                    let cand = CollisionShape(x: x, y: y, hw: 0.8, hh: 0.8,
                                              angle: 0)
                    if !corridor.contains(where: {
                        Collision.rectsOverlap(cand, $0)
                    }) && !b.items.contains(where: {
                        Collision.rectsOverlap(
                            cand,
                            CollisionShape(x: $0.x, y: $0.y, hw: $0.w / 2,
                                           hh: $0.h / 2, angle: $0.angle))
                    }) {
                        b.add("cone", x: x, y: y + b.rand(-0.3, 0.3),
                              w: 0.5, h: 0.5, angle: 0, color: "#e65100")
                    }
                    x += b.large ? b.rand(7, 9) : b.rand(3.6, 4.6)
                }
            }
        }
        let clusters = dense ? b.randInt(3, 5) + (b.large ? 1 : 0) : b.randInt(1, 2)
        for _ in 0..<clusters {
            let cx = b.rand(zone.x + 2, zone.x + zone.w - 2)
            let cy = b.rand(zone.y + 2, zone.y + zone.h - 2)
            let dir = b.rand(0, Double.pi)
            let n = b.randInt(3, 6)
            for i in 0..<n {
                let off = (Double(i) - Double(n - 1) / 2) * (b.large ? b.rand(2.0, 3.0) : b.rand(1.1, 1.7))
                let x = cx + off * cos(dir), y = cy + off * sin(dir)
                let cand = CollisionShape(x: x, y: y, hw: 0.75, hh: 0.75,
                                          angle: 0)
                if corridor.contains(where: {
                    Collision.rectsOverlap(cand, $0)
                }) { continue }
                if b.items.contains(where: {
                    Collision.rectsOverlap(
                        cand,
                        CollisionShape(x: $0.x, y: $0.y, hw: $0.w / 2,
                                       hh: $0.h / 2, angle: $0.angle))
                }) { continue }
                b.add("cone", x: x, y: y, w: 0.5, h: 0.5, angle: 0,
                      color: "#e65100")
            }
        }
        // Barriers, short walls, trees, posts, hedges, curbs, islands.
        var mixes: [(String, Int)] = dense
            ? [("barrier", b.randInt(5, 8)), ("wall", b.randInt(3, 5)),
               ("tree", b.randInt(2, 4)), ("post", b.randInt(4, 7)),
               ("hedge", b.randInt(2, 4)), ("curb", b.randInt(1, 3)),
               ("island", b.randInt(1, 2))]
            : [("barrier", b.randInt(1, 3)), ("tree", b.randInt(0, 2)),
               ("post", b.randInt(1, 3)), ("hedge", b.randInt(0, 2))]
        if b.large && dense {
            // Yard furniture only a large map has room for.
            mixes += [("container", b.randInt(1, 3)),
                      ("platform", b.randInt(0, 1)),
                      ("shelf", b.randInt(0, 2))]
        }
        for (type, count) in mixes {
            let def = ItemDefs.all[type]!
            for _ in 0..<count {
                let w = type == "wall" ? (b.large ? b.rand(5, 10) : b.rand(2.5, 5))
                    : type == "barrier" ? (b.large ? b.rand(3.5, 6) : b.rand(1.8, 3.2))
                    : def.w * b.rand(0.85, 1.25) * (b.large ? 1.6 : 1)
                let angle: Double = (type == "tree" || type == "post")
                    ? 0 : b.pick([0.0, Double.pi / 2, Double.pi / 4,
                                  -Double.pi / 4, Double.pi / 6,
                                  -Double.pi / 6]) + b.rand(-0.06, 0.06)
                b.place(type, w: w,
                        h: def.h * (b.large && type != "container"
                                    && type != "platform" ? 1.4 : 1),
                        angle: angle, zone: zone,
                        keepClear: corridor,
                        clearance: b.large ? 0.8 : 0.5)
            }
        }
    }

    /// Prefer a middle bay for the target; ends are too easy.
    private static func chooseTargetIndex(_ b: inout Builder,
                                          count: Int) -> Int {
        if count > 4 && b.chance(0.85) {
            return b.randInt(1, count - 2)
        }
        return b.randInt(0, count - 1)
    }

    /// Mirror the canonical layout so the partition/start/target can
    /// sit on any side. Angles and target headings transform with it.
    private static func mirrored(_ level: Level, flipX: Bool,
                                 flipY: Bool) -> Level {
        guard flipX || flipY else { return level }
        var out = level
        let w = level.bounds.w, h = level.bounds.h
        func px(_ x: Double) -> Double { flipX ? w - x : x }
        func py(_ y: Double) -> Double { flipY ? h - y : y }
        func ang(_ a: Double) -> Double {
            switch (flipX, flipY) {
            case (true, true): return a + .pi
            case (true, false): return .pi - a
            case (false, true): return -a
            case (false, false): return a
            }
        }
        out.start = StartPose(x: px(level.start.x), y: py(level.start.y),
                              angle: ang(level.start.angle))
        var target = level.target
        target.x = px(target.x); target.y = py(target.y)
        target.angle = ang(target.angle)
        target.headings = target.headings.map(ang)
        if let deep = target.parkDeep { target.parkDeep = ang(deep) }
        out.target = target
        out.items = level.items.map { item in
            var copy = item
            copy.x = px(item.x); copy.y = py(item.y)
            copy.angle = ang(item.angle)
            return copy
        }
        return out
    }

    /// Plain partitioned lot, used only if 40 seeded attempts all fail
    /// validation (should not happen; kept as a safety net).
    private static func fallback(seed: UInt64, vehicle: Vehicle) -> Level {
        var b = Builder(rng: SplitMix64(seed: seed), vehicle: vehicle)
        let mapW = b.large
            ? vehicle.length + 11 + b.bayDepth
                + max(vehicle.length * 1.15, vehicle.length + 2.2) + 2
            : 40.0
        let mapH = b.large ? max(34, vehicle.length * 2.8) : 28.0
        let partX = b.large ? vehicle.length + 11 : 16.0
        let gapCy = mapH / 2
        let n = max(5, Int((mapH - 2) / b.bayWidth))
        let span = Double(n) * b.bayWidth
        let y0 = (mapH - span) / 2 + b.bayWidth / 2
        let targetIndex = n / 2
        for i in 0..<n {
            b.perpendicularBay(x: mapW - b.bayDepth / 2 - 0.2,
                               y: y0 + Double(i) * b.bayWidth, heading: 0,
                               occupied: i != targetIndex)
        }
        let gapHalf = b.large ? (vehicle.width + 3.2) / 2 : 2.5
        addPartition(&b, partX: partX, mapH: mapH,
                     gapTop: gapCy - gapHalf, gapBottom: gapCy + gapHalf)
        let t = (x: mapW - b.bayDepth / 2 - 0.2,
                 y: y0 + Double(targetIndex) * b.bayWidth)
        return Level(
            id: "random-\(seed)", name: "随机挑战",
            description: description(for: .perpendicularLot), par: 2,
            bounds: Bounds(x: 0, y: 0, w: mapW, h: mapH),
            start: StartPose(x: b.large ? vehicle.length / 2 + 3 : 7,
                             y: gapCy, angle: 0),
            target: b.targetForPerpendicular(x: t.x, y: t.y, heading: 0),
            items: b.items, background: backgrounds[0], custom: true,
            difficulty: "Random", group: Kind.perpendicularLot.groupTag,
            mapType: vehicle.vehicleClass)
    }
}
