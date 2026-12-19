import Foundation

/// Procedural "random challenge" maps. Difficulty lives in the last
/// few metres — the parking pocket — not on the drive over:
///
/// - The target bay is a tight pocket: neighbours on both sides with
///   body clearance per side from the mirror-passing floor plus
///   10 cm of human tolerance up (cars ≈0.29–0.51 m; a 12 m bus
///   ≈0.64–0.86 m, pitch ≤3.41 m), staggered a little toward the
///   mouth and sometimes parked nose-to-tail so the mirrors do not
///   line up.
/// - A post sits on one mouth corner, clipping the swing arc.
/// - Across the aisle an offset row of parked vehicles compresses
///   the swing room; its end stops near the bay centreline, so the
///   nose can only swing one way and the approach angle is wrong on
///   purpose. The aisle itself is only just wide enough to shuffle.
/// - Parallel gaps are short (2.1–2.9 m total slack for cars) with
///   the opposite kerb row compressing the street.
/// - The partition wall / gap / clutter of the old design remain as
///   scenery with a generous gap — the drive over is the easy part.
///
/// Every candidate must pass `LevelCodec.validateDetailed` AND
/// `PocketCheck.entryFeasible` (a forward entry simulated from a
/// reachable aisle pose at the real steer rate, with obstacle
/// inflation for human tolerance, reaches the pass pose in one arc
/// or one shuffle), so a tight pocket is never an impossible one.
/// Difficulty
/// tier is random per map: tightness drives side margin, aisle
/// width, parallel slack and par.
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

    /// Generate a validated, provably parkable random level.
    public static func generate(seed: UInt64, vehicle: Vehicle) -> Level {
        // Template fixed per seed so retries cannot bias the mix
        // toward whichever template is easiest to fit.
        var kindRng = SplitMix64(seed: seed ^ 0xA0761D6478BD642F)
        let kind = Kind.allCases[Int(kindRng.next() % UInt64(Kind.allCases.count))]
        for attempt in 0..<40 {
            // A cancelled UI request discards the result. Avoid further searches.
            if Task.isCancelled { break }
            var rng = SplitMix64(seed: seed &+ UInt64(attempt) &* 0x9E3779B97F4A7C15)
            let level = build(rng: &rng, seed: seed, vehicle: vehicle,
                              kind: kind)
            if LevelCodec.validateDetailed(level: level, vehicle: vehicle)
                .errors.isEmpty
                && PocketCheck.entryFeasible(level: level, vehicle: vehicle) {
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
        /// 0 = merely tight, 1 = extreme (shuffle territory).
        let tightness: Double
        /// Body clearance per side inside the pocket.
        let sideMargin: Double
        let bayWidth: Double
        let bayDepth: Double
        let parallelLength: Double
        let parallelWidth: Double
        /// Mouth plane -> opposite obstacle face (perpendicular).
        let aisleWidth: Double
        /// Mouth plane -> opposite row face (parallel street).
        let streetWidth: Double
        var large: Bool { vehicle.vehicleClass == .large }
        var lenScale: Double { min(2.6, vehicle.length / 4.38) }

        init(rng: SplitMix64, vehicle: Vehicle,
             tightnessOverride: Double? = nil) {
            self.rng = rng
            self.vehicle = vehicle
            let t = tightnessOverride
                ?? Double.random(in: 0...1, using: &self.rng)
            tightness = t
            // Body-to-neighbour clearance per side. The floor is
            // set by mirror passing: bay pitch must exceed the
            // silhouette mirror width or mirrors clip while
            // sliding past the neighbours (floor = mirror width
            // - body width + 3 cm), plus 10 cm of human tolerance
            // so the proof's obstacle inflation still leaves room
            // at the tightest tier. Gentle maps add up to 0.22 m.
            // Cars ≈0.29–0.51 m; a 12 m bus ≈0.64–0.86 m, pitch
            // 3.19–3.41 m — genuinely tight for a bus, whose
            // mirrors protrude ~0.25 m/side. Bay pitch = width +
            // clearance (the neighbour is inset from its own line
            // by the rest).
            let mirrorFloor = vehicle.width / vehicle.spriteBodyFrac
                - vehicle.width + 0.03
            sideMargin = mirrorFloor + 0.14 + (1 - t) * 0.22
            bayWidth = vehicle.width + sideMargin
            bayDepth = vehicle.length
                + (vehicle.vehicleClass == .large ? 0.9 - 0.35 * t
                                                  : 0.65 - 0.3 * t)
            // Parallel slack scaled up a notch: a long-wheelbase
            // car/bus S-curve at the real steer rate needs the
            // extra room; the gap is still short enough that the
            // ends stay tight (see metrics in core-tests).
            parallelLength = vehicle.length
                + (vehicle.vehicleClass == .large ? 4.6 - 0.9 * t
                                                  : 2.9 - 0.8 * t)
            parallelWidth = vehicle.width
                + (vehicle.vehicleClass == .large ? 1.9 - 0.3 * t
                                                  : 0.75 - 0.2 * t)
            // Aisle a notch wider than the first pocket design:
            // the swing room must fit a human arc at the real
            // steer rate, not just a geometric one.
            aisleWidth = vehicle.vehicleClass == .large
                ? vehicle.length * 1.12 + 2.0 - 1.4 * t
                : min(7.3, max(6.1, vehicle.length * 1.36)) - 0.8 * t
            streetWidth = vehicle.vehicleClass == .large
                ? vehicle.width + 7.5 - 1.0 * t
                : vehicle.width + 3.9 - 0.6 * t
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

        /// Parked-vehicle size for non-adjacent bays / clutter.
        mutating func parkedSize(maxLength: Double, carLenHi: Double = 5.0)
            -> (len: Double, wid: Double) {
            if large {
                let pool = Vehicles.all(in: .large)
                    .filter { $0.length <= maxLength }
                let v = pool.isEmpty ? Vehicles.all(in: .large)[0] : pick(pool)
                return (min(v.length, maxLength), v.width)
            }
            return (rand(4.15, carLenHi), rand(1.76, 1.95))
        }

        /// One perpendicular bay. Adjacent neighbours are sized like
        /// the player's vehicle (so the side clearance really is
        /// `sideMargin`), staggered toward the mouth, and half the
        /// time parked the other way round so mirrors misalign.
        mutating func perpendicularBay(x: Double, y: Double, heading: Double,
                                       occupied: Bool, adjacent: Bool = false) {
            add("bay", x: x, y: y, w: bayDepth, h: bayWidth, angle: heading)
            guard occupied else { return }
            let into = Vec2(x: cos(heading), y: sin(heading))
            let lateral = Vec2(x: -sin(heading), y: cos(heading))
            let len: Double, wid: Double, stagger: Double, carHeading: Double
            if adjacent {
                len = min(bayDepth - 0.2,
                          vehicle.length + rand(-0.35, 0.1))
                wid = vehicle.width + rand(-0.05, 0.0)
                stagger = large ? rand(0.4, 0.7) : rand(0.15, 0.35)
                carHeading = chance(0.5) ? heading + .pi : heading
            } else {
                let size = parkedSize(maxLength: bayDepth - 0.3)
                len = min(bayDepth - 0.3, size.len)
                wid = min(bayWidth - 0.25, size.wid)
                stagger = rand(-0.1, 0.3)
                carHeading = chance(0.3) ? heading + .pi : heading
            }
            let across = rand(-0.04, 0.04)
            add("car",
                x: x - into.x * stagger + lateral.x * across,
                y: y - into.y * stagger + lateral.y * across,
                w: len, h: wid, angle: carHeading,
                color: pick(Self.carColors))
        }

        /// One parallel bay. End neighbours are player-sized and
        /// creep a little into the gap, eating the slack.
        mutating func parallelBay(x: Double, y: Double, heading: Double,
                                  occupied: Bool, adjacent: Bool = false,
                                  creepSign: Double = -1) {
            add("bay", x: x, y: y, w: parallelLength, h: parallelWidth,
                angle: heading)
            guard occupied else { return }
            let along = Vec2(x: cos(heading), y: sin(heading))
            let len: Double, wid: Double, creep: Double
            if adjacent {
                len = vehicle.length + rand(-0.2, 0.3)
                wid = vehicle.width + rand(-0.03, 0.08)
                creep = rand(0, 0.05)
            } else {
                let size = parkedSize(maxLength: parallelLength - 0.5,
                                      carLenHi: 5.05)
                len = min(parallelLength - 0.5, size.len)
                wid = min(parallelWidth - 0.3, size.wid)
                creep = rand(-0.15, 0.15)
            }
            add("car",
                x: x + along.x * creep * creepSign,
                y: y + along.y * creep * creepSign,
                w: len, h: wid,
                angle: chance(0.4) ? heading + .pi : heading,
                color: pick(Self.carColors))
        }

        func targetForPerpendicular(x: Double, y: Double,
                                    heading: Double) -> Target {
            // Same convention as custom bays: parkDeep opposite the
            // nose-in heading; both nose-in and reverse-in count and
            // the bay is deep enough to hold the whole vehicle.
            Target(x: x, y: y, w: bayDepth, h: bayWidth, angle: heading,
                   headings: [heading, heading + .pi], tol: 10,
                   requireStop: true, parkDeep: heading + .pi)
        }

        func targetForParallel(x: Double, y: Double,
                               heading: Double) -> Target {
            Target(x: x, y: y, w: parallelLength, h: parallelWidth,
                   angle: heading, headings: [heading, heading + .pi],
                   tol: 8, requireStop: true)
        }

        /// Post on one mouth corner, at the bay corner itself
        /// (like a garage pillar between bays): it clips a sloppy
        /// swing arc but sits clear of a clean entry. Placing it
        /// out in the aisle put it in the middle of every arc.
        mutating func cornerPost(mouth: Vec2, into: Vec2, lateral: Vec2,
                                 side: Double) {
            let size = large ? 0.45 : 0.35
            let lat = bayWidth / 2 + size / 2 + 0.12
            let p = Vec2(
                x: mouth.x - into.x * 0.15 + lateral.x * side * lat,
                y: mouth.y - into.y * 0.15 + lateral.y * side * lat)
            add("post", x: p.x, y: p.y, w: size, h: size, angle: 0,
                color: "#ffca28")
            if chance(0.6) {
                // A cone just outside the other corner.
                let q = Vec2(
                    x: mouth.x - into.x * 0.35
                        - lateral.x * side * (bayWidth / 2 + 0.45),
                    y: mouth.y - into.y * 0.35
                        - lateral.y * side * (bayWidth / 2 + 0.45))
                add("cone", x: q.x, y: q.y, w: 0.5, h: 0.5, angle: 0,
                    color: "#e65100")
            }
        }

        /// Offset row of parked vehicles across the aisle. Its end
        /// stops a little past the bay centreline (offsetSign
        /// side), so the nose swing is compressed on that side and
        /// the approach must come in crooked — but the swing side
        /// stays genuinely open for the entry arc. Returns a route
        /// point beyond the open end of the row.
        mutating func oppositeRow(mouth: Vec2, into: Vec2, lateral: Vec2,
                                  aisle: Double, offsetSign: Double,
                                  mapW: Double, mapH: Double) -> Vec2 {
            let oppWid = large ? 2.55 : rand(1.8, 1.95)
            let dist = aisle + oppWid / 2
            let base = Vec2(x: mouth.x - into.x * dist,
                            y: mouth.y - into.y * dist)
            let heading = atan2(lateral.y, lateral.x)
            var cursor = offsetSign * rand(1.1, 1.8)
            // Fill from near the centreline toward offsetSign, plus
            // one vehicle back the other way.
            for k in -1...2 {
                let len = large
                    ? pick(Vehicles.all(in: .large)).length
                    : rand(4.3, 4.9)
                let centreL = k == -1
                    ? cursor - offsetSign * (len / 2 + rand(2.2, 3.2) * lenScale)
                    : cursor + offsetSign * len / 2
                let cx = base.x + lateral.x * centreL
                let cy = base.y + lateral.y * centreL
                if cx > 1.2 && cx < mapW - 1.2 && cy > 1.2 && cy < mapH - 1.2 {
                    add("car", x: cx, y: cy, w: len, h: oppWid,
                        angle: chance(0.5) ? heading : heading + .pi,
                        color: pick(Self.carColors))
                }
                if k >= 0 { cursor += offsetSign * (len + rand(0.5, 1.1)) }
            }
            // Route point past the open end of the row.
            return Vec2(
                x: mouth.x - into.x * (aisle + oppWid + 2.4)
                    - lateral.x * offsetSign * (3.2 * lenScale),
                y: mouth.y - into.y * (aisle + oppWid + 2.4)
                    - lateral.y * offsetSign * (3.2 * lenScale))
        }

        /// Try to place one prop in `zone`, keeping clear of the
        /// corridor and of everything already placed (bay paint and
        /// the deliberate pocket obstacles included).
        @discardableResult
        mutating func place(_ type: String, w: Double, h: Double,
                            angle: Double, zone: Bounds,
                            keepClear: [CollisionShape],
                            clearance: Double = 0.55,
                            color: String? = nil) -> Bool {
            for _ in 0..<(large ? 70 : 36) {
                let x = rand(zone.x + 0.8, zone.x + zone.w - 0.8)
                let y = rand(zone.y + 0.8, zone.y + zone.h - 0.8)
                let cand = CollisionShape(x: x, y: y,
                                          hw: w / 2 + clearance,
                                          hh: h / 2 + clearance,
                                          angle: angle)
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

    // MARK: - Layout

    static func build(rng: inout SplitMix64, seed: UInt64,
                              vehicle: Vehicle, kind: Kind) -> Level {
        var b = Builder(rng: rng, vehicle: vehicle)
        let level = partitioned(&b, seed: seed, kind: kind)
        rng = b.rng
        return mirrored(level, flipX: b.chance(0.5), flipY: b.chance(0.5))
    }

    private static let backgrounds = ["#474b52", "#43484f", "#4a4d52",
                                      "#41464d", "#484a4f"]

    private static func description(for kind: Kind) -> String {
        switch kind {
        case .perpendicularLot:
            return "目标车位两侧贴着车，对面还有车压缩摆头空间，慢慢修正角度停进去。"
        case .parallelStreet:
            return "紧侧方：前后车距很小，对面一排车压着街道宽度。"
        case .coneSlalom:
            return "车位口有柱子和雪糕筒，两侧贴车，对面障碍压缩通道。"
        case .mixedL:
            return "角落车位：一侧是墙，一侧贴车，对面还有障碍挡摆头。"
        }
    }

    /// Canonical layout: start west of the partition, pocket east.
    private static func partitioned(_ b: inout Builder, seed: UInt64,
                                    kind: Kind) -> Level {
        let vehicle = b.vehicle
        let mapW: Double, mapH: Double, partX: Double
        if b.large {
            let eastW = b.bayDepth + b.aisleWidth + 2.6 + b.rand(6, 9)
            let westW = vehicle.length + b.rand(8, 12)
            mapW = westW + eastW
            partX = westW
            switch kind {
            case .perpendicularLot:
                mapH = max(b.rand(32, 40), vehicle.length * 2.9)
            case .parallelStreet:
                mapH = 3 * b.parallelLength + b.rand(6, 10)
            case .coneSlalom:
                mapH = b.bayDepth + b.aisleWidth + b.rand(13, 19)
            case .mixedL:
                mapH = max(b.bayDepth + b.aisleWidth + b.rand(11, 16),
                           vehicle.length * 2.9)
            }
        } else {
            mapW = b.rand(vehicle.length > 5.1 ? 40 : 38, 46)
            mapH = b.rand(25, 32)
            // East side must fit bay row + aisle + opposite row
            // with a real corridor behind it, or the partition
            // and the opposite row trap the swing area.
            partX = min(mapW - 22, max(13, mapW - b.rand(22, 26)))
        }
        // Generous gap: the drive over is not the challenge any more.
        let gapW = vehicle.width + (b.large ? 6.0 : 4.6)
            - 0.5 * b.tightness + b.rand(0, 0.5)
        let topRow = kind == .coneSlalom && b.chance(0.5)
        var gapLo = gapW / 2 + 2.5
        var gapHi = mapH - gapW / 2 - 2.5
        if kind == .coneSlalom && topRow {
            gapLo = max(gapLo, b.bayDepth + b.aisleWidth * 0.6 + 1)
        } else if kind == .coneSlalom {
            gapHi = min(gapHi, mapH - b.bayDepth - b.aisleWidth * 0.6 - 1)
        }
        let gapCy = b.rand(gapLo, max(gapLo + 0.5, gapHi))

        // --- Bay rows ---
        var bays: [(x: Double, y: Double, heading: Double, parallel: Bool)] = []
        func rightRow() {
            let n = max(5, Int((mapH - 3) / b.bayWidth))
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
            let n = max(4, Int((mapW - b.bayDepth - x0 - 1.5) / b.bayWidth))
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
            // Corner bay only: a decorative row on the far edge
            // kept blocking the approach run along the aisle.
            rightRow()
        }
        // Target: middle bay (both neighbours present), except the
        // corner template which takes the end bay against a wall.
        let targetIndex: Int
        if kind == .mixedL {
            targetIndex = 0
        } else if bays.count > 6 {
            // Middle of the row: the entry offset along the aisle
            // must fit on at least one side without leaving the map.
            targetIndex = b.randInt(bays.count / 3,
                                    max(bays.count / 3, 2 * bays.count / 3))
        } else if bays.count > 4 {
            targetIndex = b.randInt(1, bays.count - 2)
        } else {
            targetIndex = b.randInt(0, bays.count - 1)
        }
        for (i, bay) in bays.enumerated() {
            let adjacent = abs(i - targetIndex) == 1
                && bay.parallel == bays[targetIndex].parallel
            if bay.parallel {
                // Creep toward the target gap along the street axis.
                let toTarget = (bays[targetIndex].x - bay.x) * cos(bay.heading)
                    + (bays[targetIndex].y - bay.y) * sin(bay.heading)
                b.parallelBay(x: bay.x, y: bay.y, heading: bay.heading,
                              occupied: i != targetIndex,
                              adjacent: adjacent,
                              creepSign: toTarget >= 0 ? 1 : -1)
            } else {
                b.perpendicularBay(x: bay.x, y: bay.y, heading: bay.heading,
                                   occupied: i != targetIndex,
                                   adjacent: adjacent)
            }
        }
        let t = bays[targetIndex]
        let target = t.parallel
            ? b.targetForParallel(x: t.x, y: t.y, heading: t.heading)
            : b.targetForPerpendicular(x: t.x, y: t.y, heading: t.heading)

        // Pocket frame: into = nose-in direction, lateral = right.
        let into: Vec2, lateral: Vec2, mouth: Vec2, aisle: Double
        if t.parallel {
            // Bays on the east edge; into = east, street to the west.
            into = Vec2(x: 1, y: 0)
            lateral = Vec2(x: 0, y: t.heading > 0 ? 1 : -1)
            mouth = Vec2(x: t.x - b.parallelWidth / 2, y: t.y)
            aisle = b.streetWidth
        } else {
            into = Vec2(x: cos(t.heading), y: sin(t.heading))
            lateral = Vec2(x: -sin(t.heading), y: cos(t.heading))
            mouth = Vec2(x: t.x - into.x * b.bayDepth / 2,
                         y: t.y - into.y * b.bayDepth / 2)
            aisle = b.aisleWidth
        }
        let offsetSign: Double = b.chance(0.5) ? 1 : -1

        // Corner template: wall along the outer side of the end bay.
        if kind == .mixedL {
            let wallSide = -1.0 // target is bay 0; wall on its outer side
            let wallLat = vehicle.width / 2 + b.sideMargin
                + (b.large ? 0.65 : 0.225)
            // Wall ends inside the mouth plane: a wall poking
            // into the aisle blocks every swing arc (the corner
            // bay was impossible for the 12 m bus).
            let cx = t.x + lateral.x * wallSide * wallLat
                + into.x * 0.4
            let cy = t.y + lateral.y * wallSide * wallLat
                + into.y * 0.4
            b.add("wall", x: cx, y: cy, w: b.bayDepth - 0.4, h: 0.45,
                  angle: t.heading, color: "#7a7d82")
        }
        // Mouth-corner post (not on the wall side of the corner bay).
        let postSide = kind == .mixedL ? 1.0 : offsetSign
        if !t.parallel && !(kind == .mixedL && b.large) {
            // Large corner bay: wall + neighbour already clip the
            // swing; a mouth post made it impossible for the bus.
            b.cornerPost(mouth: mouth, into: into, lateral: lateral,
                         side: postSide)
        } else {
            // Post at the street-side corner of one gap end.
            let p = Vec2(x: mouth.x - 0.7,
                         y: t.y + offsetSign * (b.parallelLength / 2 + 0.55))
            b.add("post", x: p.x, y: p.y, w: b.large ? 0.45 : 0.35,
                  h: b.large ? 0.45 : 0.35, angle: 0, color: "#ffca28")
        }
        // Opposite row compressing the swing space.
        let escape = b.oppositeRow(mouth: mouth, into: into,
                                   lateral: lateral, aisle: aisle,
                                   offsetSign: offsetSign,
                                   mapW: mapW, mapH: mapH)
        let approach = Vec2(
            x: mouth.x - into.x * aisle * 0.5
                - lateral.x * offsetSign * b.bayWidth * 0.45,
            y: mouth.y - into.y * aisle * 0.5
                - lateral.y * offsetSign * b.bayWidth * 0.45)

        // --- Start west of the partition, angled at the gap ---
        let startX = b.large
            ? b.rand(vehicle.length / 2 + 1.5,
                     partX - vehicle.length / 2 - 2.5)
            : b.rand(4.5, max(5.5, partX - vehicle.length / 2 - 2))
        let startY = min(max(gapCy + (b.chance(0.5) ? 1 : -1)
                             * b.rand(2.5, 6.5),
                             vehicle.length / 2 + 1),
                         mapH - vehicle.length / 2 - 1)
        let startAngle = atan2(gapCy - startY, partX - startX)
            + b.rand(-0.3, 0.3)
        let start = StartPose(x: startX, y: startY, angle: startAngle)

        addPartition(&b, partX: partX, mapH: mapH,
                     gapTop: gapCy - gapW / 2, gapBottom: gapCy + gapW / 2)

        // --- Route corridor kept clear of clutter (deliberate pocket
        // obstacles are already placed and are not clutter) ---
        let mouthOut = b.large ? vehicle.length / 2 + 1 : 3.5
        let waypoints = [Vec2(x: start.x, y: start.y),
                         Vec2(x: partX - mouthOut, y: gapCy),
                         Vec2(x: partX + mouthOut, y: gapCy),
                         escape, approach, mouth,
                         Vec2(x: t.x, y: t.y)]
        var corridor: [CollisionShape] = []
        for i in 0..<(waypoints.count - 1) {
            let a = waypoints[i], c = waypoints[i + 1]
            let len = hypot(c.x - a.x, c.y - a.y)
            if len < 0.5 { continue }
            corridor.append(CollisionShape(
                x: (a.x + c.x) / 2, y: (a.y + c.y) / 2,
                hw: len / 2, hh: vehicle.width / 2 + 1.3,
                angle: atan2(c.y - a.y, c.x - a.x)))
        }
        for wp in waypoints.dropFirst().dropLast() {
            let r = vehicle.length / 2 + 1.3
            corridor.append(CollisionShape(x: wp.x, y: wp.y,
                                           hw: r, hh: r, angle: 0))
        }
        // The whole pocket manoeuvre zone — bay, aisle and swing
        // area either side — stays free of clutter. The deliberate
        // obstacles (neighbours, corner post, opposite row) are
        // already placed; random props in the swing area were
        // making pockets genuinely impossible.
        let pocketDepth = t.parallel ? b.parallelWidth : b.bayDepth
        corridor.append(CollisionShape(
            x: t.x - into.x * aisle / 2, y: t.y - into.y * aisle / 2,
            hw: (pocketDepth + aisle) / 2, hh: vehicle.length * 1.75,
            angle: atan2(into.y, into.x)))

        // --- Light clutter: scenery, not the challenge ---
        let east = Bounds(x: partX + 0.8, y: 0.4,
                          w: mapW - partX - 1.2, h: mapH - 0.8)
        let west = Bounds(x: 0.4, y: 0.4, w: partX - 1.2, h: mapH - 0.8)
        clutter(&b, zone: east, corridor: corridor, dense: true)
        clutter(&b, zone: west, corridor: corridor, dense: false)

        var par = 1 + (b.tightness > 0.3 ? 1 : 0)
            + (b.tightness > 0.65 ? 1 : 0)
            + (kind == .parallelStreet ? 1 : 0)
            + (b.large ? 1 : 0)
        par = min(5, par)
        return Level(
            id: "random-\(seed)", name: "随机挑战",
            description: description(for: kind), par: par,
            bounds: Bounds(x: 0, y: 0, w: mapW, h: mapH),
            start: start, target: target,
            items: b.items, background: b.pick(backgrounds), custom: true,
            difficulty: "Random", group: kind.groupTag,
            mapType: vehicle.vehicleClass)
    }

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

    /// Light scattering of props. The pocket does the work now.
    private static func clutter(_ b: inout Builder, zone: Bounds,
                                corridor: [CollisionShape], dense: Bool) {
        let cars = dense ? b.randInt(1, 3) : b.randInt(0, 2)
        for _ in 0..<cars {
            let angle: Double = b.pick([0.0, Double.pi / 2, Double.pi / 4,
                                        -Double.pi / 4, Double.pi / 6,
                                        -Double.pi / 6])
                + b.rand(-0.08, 0.08)
            let size = b.parkedSize(maxLength: 12.5, carLenHi: 5.05)
            b.place("car", w: size.len, h: size.wid,
                    angle: angle, zone: zone, keepClear: corridor,
                    clearance: b.large ? 1.0 : 0.75,
                    color: b.pick(Builder.carColors))
        }
        let clusters = dense ? 1 : b.randInt(0, 1)
        for _ in 0..<clusters {
            let cx = b.rand(zone.x + 2, zone.x + zone.w - 2)
            let cy = b.rand(zone.y + 2, zone.y + zone.h - 2)
            let dir = b.rand(0, Double.pi)
            let n = b.randInt(3, 5)
            for i in 0..<n {
                let off = (Double(i) - Double(n - 1) / 2)
                    * (b.large ? b.rand(2.0, 3.0) : b.rand(1.1, 1.7))
                let x = cx + off * cos(dir), y = cy + off * sin(dir)
                let cand = CollisionShape(x: x, y: y, hw: 1.1, hh: 1.1,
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
        var mixes: [(String, Int)] = dense
            ? [("barrier", b.randInt(0, 2)), ("wall", b.randInt(0, 2)),
               ("tree", b.randInt(1, 2)), ("post", b.randInt(0, 1)),
               ("hedge", b.randInt(1, 2)), ("curb", b.randInt(0, 2)),
               ("island", b.randInt(0, 1))]
            : [("barrier", b.randInt(0, 2)), ("tree", b.randInt(0, 1)),
               ("post", b.randInt(0, 2)), ("hedge", b.randInt(0, 1))]
        if b.large && dense {
            mixes += [("container", b.randInt(1, 2)),
                      ("platform", b.randInt(0, 1)),
                      ("shelf", b.randInt(0, 1))]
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
                        clearance: b.large ? 1.1 : 0.8)
            }
        }
    }

    /// Mirror the canonical layout so the pocket can sit on any side.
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

    /// Gentle-tier pocket, used only if 40 seeded attempts all fail
    /// validation/feasibility (should not happen; safety net).
    private static func fallback(seed: UInt64, vehicle: Vehicle) -> Level {
        var b = Builder(rng: SplitMix64(seed: seed), vehicle: vehicle,
                        tightnessOverride: 0.1)
        let mapW = b.large
            ? vehicle.length + 11 + b.bayDepth + b.aisleWidth + 9
            : 42.0
        let mapH = b.large ? max(36, vehicle.length * 2.9) : 28.0
        let partX = b.large ? vehicle.length + 11 : 16.0
        let gapCy = mapH / 2
        let n = max(5, Int((mapH - 3) / b.bayWidth))
        let span = Double(n) * b.bayWidth
        let y0 = (mapH - span) / 2 + b.bayWidth / 2
        let targetIndex = n / 2
        for i in 0..<n {
            b.perpendicularBay(x: mapW - b.bayDepth / 2 - 0.2,
                               y: y0 + Double(i) * b.bayWidth, heading: 0,
                               occupied: i != targetIndex,
                               adjacent: abs(i - targetIndex) == 1)
        }
        let t = (x: mapW - b.bayDepth / 2 - 0.2,
                 y: y0 + Double(targetIndex) * b.bayWidth)
        let mouth = Vec2(x: t.x - b.bayDepth / 2, y: t.y)
        _ = b.oppositeRow(mouth: mouth, into: Vec2(x: 1, y: 0),
                          lateral: Vec2(x: 0, y: 1),
                          aisle: b.aisleWidth + 1.5, offsetSign: 1,
                          mapW: mapW, mapH: mapH)
        let gapHalf = (vehicle.width + (b.large ? 5.2 : 3.9)) / 2
        addPartition(&b, partX: partX, mapH: mapH,
                     gapTop: gapCy - gapHalf, gapBottom: gapCy + gapHalf)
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
