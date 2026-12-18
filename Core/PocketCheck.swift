import Foundation

/// Difficulty metrics for a parking pocket, measured from the level
/// geometry itself (not from generator bookkeeping), plus a
/// feasibility proof: a collision-free exit manoeuvre from the parked
/// pose is searched over steering families (reversed, it is a
/// feasible entry), and for nose-in bays — far harder to reverse out
/// of than to drive into — a forward entry arc from the aisle is
/// searched too. A level that passes here can always be parked
/// (possibly with the shuffle the search found). This is what lets
/// the random generator and the large-vehicle levels be genuinely
/// tight at the bay mouth without ever being impossible.
///
/// The player and parked cars are modelled as body rect + mirror bar
/// (the thin longitudinal slice where the mirrors stick out to the
/// silhouette width), so mirror clearance is honoured without the
/// pessimism of inflating the whole body to mirror width.
public struct PocketMetrics: Equatable, Sendable {
    /// Clearance from the parked body side to the nearest solid on
    /// the tighter side (perpendicular bays). Metres.
    public var sideClearance: Double
    /// Clearance from the parked nose/tail to the nearest solid at
    /// the tighter end (parallel gaps). Metres.
    public var endClearance: Double
    /// Free lateral width at the bay-mouth plane (corner posts and
    /// protruding neighbours clip it). Metres.
    public var mouthWidth: Double
    /// Distance from the mouth plane to the nearest solid across the
    /// aisle — how much swing room the nose has. Metres.
    public var oppositeDistance: Double
    public var bayWidth: Double
    public var bayDepth: Double
}

public enum PocketCheck {

    // MARK: - Frame

    struct Frame {
        var into: Vec2      // unit, aisle -> bay deep end
        var lateral: Vec2   // unit, across the bay
        var depth: Double   // along `into`
        var width: Double   // across
        var parallel: Bool
    }

    static func frame(level: Level, vehicle: Vehicle) -> Frame {
        let t = level.target
        let u = Vec2(x: cos(t.angle), y: sin(t.angle))
        let v = Vec2(x: -sin(t.angle), y: cos(t.angle))
        // Into-bay side is the side nearer a map edge (bays sit
        // against an edge / wall / platform in every layout we make).
        // Ray distance from the target centre to the bounds along
        // a direction: the into-bay side reaches an edge sooner
        // (diagonal bays included, where point-to-edge distance
        // of the bay ends misleads).
        func rayToEdge(_ dir: Vec2) -> Double {
            let b = level.bounds
            var d = Double.infinity
            if dir.x > 0.001 { d = min(d, (b.x + b.w - t.x) / dir.x) }
            if dir.x < -0.001 { d = min(d, (b.x - t.x) / dir.x) }
            if dir.y > 0.001 { d = min(d, (b.y + b.h - t.y) / dir.y) }
            if dir.y < -0.001 { d = min(d, (b.y - t.y) / dir.y) }
            return d
        }
        func towardEdge(_ axis: Vec2, _ extent: Double) -> Vec2 {
            rayToEdge(axis) <= rayToEdge(Vec2(x: -axis.x, y: -axis.y))
                ? axis : Vec2(x: -axis.x, y: -axis.y)
        }
        if t.parkDeep != nil {
            let into = towardEdge(u, t.w)
            // Lateral = right side of the into heading.
            return Frame(into: into,
                         lateral: Vec2(x: -into.y, y: into.x),
                         depth: t.w, width: t.h, parallel: false)
        }
        if t.h <= vehicle.width + 1.4 {
            // Parallel gap: length along u, depth across.
            let into = towardEdge(v, t.h)
            return Frame(into: into,
                         lateral: Vec2(x: -into.y, y: into.x),
                         depth: t.h, width: t.w, parallel: true)
        }
        // Generic target box (turn-around / EXIT): treat u as into.
        let into = towardEdge(u, t.w)
        return Frame(into: into, lateral: Vec2(x: -into.y, y: into.x),
                     depth: t.w, width: t.h, parallel: false)
    }

    /// Solid item rects in the pocket frame: (sLo, sHi, lLo, lHi)
    /// with s along `into`, l along `lateral`, origin at target centre.
    static func frameRects(level: Level, frame f: Frame)
        -> [(sLo: Double, sHi: Double, lLo: Double, lHi: Double)] {
        let t = level.target
        var out: [(Double, Double, Double, Double)] = []
        for item in level.items where ItemDefs.isSolid(item.type) {
            let shape = item.type == "tree"
                ? CollisionShape(x: item.x, y: item.y, hw: 0.3, hh: 0.3,
                                 angle: item.angle)
                : CollisionShape(x: item.x, y: item.y, hw: item.w / 2,
                                 hh: item.h / 2, angle: item.angle)
            var sLo = Double.infinity, sHi = -Double.infinity
            var lLo = Double.infinity, lHi = -Double.infinity
            for c in Collision.corners(shape) {
                let dx = c.x - t.x, dy = c.y - t.y
                let s = dx * f.into.x + dy * f.into.y
                let l = dx * f.lateral.x + dy * f.lateral.y
                sLo = min(sLo, s); sHi = max(sHi, s)
                lLo = min(lLo, l); lHi = max(lHi, l)
            }
            out.append((sLo, sHi, lLo, lHi))
        }
        return out
    }

    public static func metrics(level: Level, vehicle: Vehicle) -> PocketMetrics {
        let f = frame(level: level, vehicle: vehicle)
        let rects = frameRects(level: level, frame: f)
        let halfL = vehicle.length / 2, halfW = vehicle.width / 2
        // For perpendicular bays the body length runs along `into`;
        // for parallel gaps it runs along `lateral`.
        var side = 3.0
        var end = 3.0
        // Vehicle length axis in frame coords: `into` for
        // perpendicular bays, `lateral` for parallel gaps.
        for r in rects {
            let longLo = f.parallel ? r.lLo : r.sLo
            let longHi = f.parallel ? r.lHi : r.sHi
            let wideLo = f.parallel ? r.sLo : r.lLo
            let wideHi = f.parallel ? r.sHi : r.lHi
            if longLo < halfL && longHi > -halfL {
                if wideLo >= halfW { side = min(side, wideLo - halfW) }
                if wideHi <= -halfW { side = min(side, -halfW - wideHi) }
            }
            if wideLo < halfW && wideHi > -halfW {
                if longLo >= halfL { end = min(end, longLo - halfL) }
                if longHi <= -halfL { end = min(end, -halfL - longHi) }
            }
        }
        // Mouth plane free width.
        let mouthS = -f.depth / 2
        var lo = -f.width / 2 - 2, hi = f.width / 2 + 2
        for r in rects where r.sLo - 0.3 <= mouthS && r.sHi + 0.3 >= mouthS {
            if r.lHi <= 0 { lo = max(lo, r.lHi) }
            if r.lLo >= 0 { hi = min(hi, r.lLo) }
            if r.lLo < 0 && r.lHi > 0 {
                // Solid straddling the centreline at the mouth: the
                // free width is whichever side gap is larger.
                lo = max(lo, r.lHi); hi = min(hi, r.lLo)
            }
        }
        let mouth = max(0, hi - lo)
        // Opposite obstacle across the aisle.
        var opposite = 20.0
        for r in rects where r.sHi < mouthS - 0.8
            && r.lLo < f.width / 2 && r.lHi > -f.width / 2 {
            opposite = min(opposite, mouthS - r.sHi)
        }
        if opposite >= 20 {
            // Open aisle to the map edge: measure to the boundary.
            let t = level.target
            let mx = t.x + f.into.x * mouthS, my = t.y + f.into.y * mouthS
            var d = 20.0
            let b = level.bounds
            if abs(f.into.x) > 0.01 {
                let edge = f.into.x > 0 ? b.x : b.x + b.w
                d = min(d, abs((mx - edge) / f.into.x))
            }
            if abs(f.into.y) > 0.01 {
                let edge = f.into.y > 0 ? b.y : b.y + b.h
                d = min(d, abs((my - edge) / f.into.y))
            }
            opposite = d
        }
        return PocketMetrics(sideClearance: side, endClearance: end,
                             mouthWidth: mouth,
                             oppositeDistance: opposite,
                             bayWidth: f.width, bayDepth: f.depth)
    }

    // MARK: - Feasibility (exit search, reversed = entry)

    struct Rect {
        var x: Double, y: Double, hw: Double, hh: Double
        var c: Double, s: Double // cos/sin of angle
        var radius: Double
    }

    static func rectsOverlap(_ a: Rect, _ b: Rect) -> Bool {
        let dx = b.x - a.x, dy = b.y - a.y
        let rr = a.radius + b.radius
        if dx * dx + dy * dy > rr * rr { return false }
        // SAT on both rects' axes, no allocations.
        for axis in [(a.c, a.s), (-a.s, a.c), (b.c, b.s), (-b.s, b.c)] {
            let dist = abs(dx * axis.0 + dy * axis.1)
            let ra = a.hw * abs(a.c * axis.0 + a.s * axis.1)
                + a.hh * abs(-a.s * axis.0 + a.c * axis.1)
            let rb = b.hw * abs(b.c * axis.0 + b.s * axis.1)
                + b.hh * abs(-b.s * axis.0 + b.c * axis.1)
            if dist > ra + rb - 0.005 { return false }
        }
        return true
    }

    /// Mirror bar for a vehicle of length×width: longitudinal centre
    /// (local x, forward +) and full silhouette width. Analytic
    /// (width / spriteBodyFrac, mirrors just behind the nose) so the
    /// search stays cheap; matches the traced silhouettes closely.
    static func mirrorBar(vehicleId: String, length: Double, width: Double)
        -> (x: Double, width: Double) {
        let frac = Vehicles.byId(vehicleId).spriteBodyFrac
        return (length * 0.30, width / frac)
    }

    static func obstacleRects(level: Level, vehicle: Vehicle) -> [Rect] {
        let t = level.target
        let reach = vehicle.length * 2.4 + 9
        var out: [Rect] = []
        func push(_ r: Rect) {
            if hypot(r.x - t.x, r.y - t.y) <= reach + r.radius {
                out.append(r)
            }
        }
        for item in level.items where ItemDefs.isSolid(item.type) {
            let c = cos(item.angle), sn = sin(item.angle)
            if item.type == "cone" || item.type == "tree" {
                let r = item.type == "tree" ? 0.3
                    : min(item.w, item.h) / 2 * 0.88
                push(Rect(x: item.x, y: item.y, hw: r, hh: r, c: 1, s: 0,
                          radius: r * 1.42))
                continue
            }
            push(Rect(x: item.x, y: item.y, hw: item.w / 2,
                      hh: item.h / 2, c: c, s: sn,
                      radius: hypot(item.w, item.h) / 2))
            if item.type == "car" {
                let vid = Vehicles.nearestId(length: item.w, width: item.h)
                let bar = mirrorBar(vehicleId: vid, length: item.w,
                                    width: item.h)
                if bar.width > item.h + 0.02 {
                    push(Rect(x: item.x + bar.x * c,
                              y: item.y + bar.x * sn,
                              hw: 0.18, hh: bar.width / 2, c: c, s: sn,
                              radius: hypot(0.18, bar.width / 2)))
                }
            }
        }
        // Perimeter bound walls (thickness 2, outside the bounds).
        let b = level.bounds, th = 2.0
        for (x, y, hw, hh) in [
            (b.x + b.w / 2, b.y - th / 2, (b.w + 2 * th) / 2, th / 2),
            (b.x + b.w / 2, b.y + b.h + th / 2, (b.w + 2 * th) / 2, th / 2),
            (b.x - th / 2, b.y + b.h / 2, th / 2, (b.h + 2 * th) / 2),
            (b.x + b.w + th / 2, b.y + b.h / 2, th / 2, (b.h + 2 * th) / 2),
        ] {
            push(Rect(x: x, y: y, hw: hw, hh: hh, c: 1, s: 0,
                      radius: hypot(hw, hh)))
        }
        return out
    }

    /// Is there a collision-free manoeuvre from the parked pose out
    /// of the pocket (single arc, or one shuffle)? Reversing it is a
    /// feasible entry, so `true` proves the level can be parked.
    public static func entryFeasible(level: Level, vehicle: Vehicle) -> Bool {
        let f = frame(level: level, vehicle: vehicle)
        let obstacles = obstacleRects(level: level, vehicle: vehicle)
        let bar = mirrorBar(vehicleId: vehicle.id, length: vehicle.length,
                            width: vehicle.width)
        let t = level.target

        func collides(_ pose: Pose) -> Bool {
            let centre = Kinematics.bodyCenter(pose, vehicle: vehicle)
            let c = cos(pose.theta), s = sin(pose.theta)
            let body = Rect(x: centre.x, y: centre.y,
                            hw: vehicle.length / 2, hh: vehicle.width / 2,
                            c: c, s: s,
                            radius: hypot(vehicle.length, vehicle.width) / 2)
            let mirror = Rect(x: centre.x + bar.x * c,
                              y: centre.y + bar.x * s,
                              hw: 0.18, hh: bar.width / 2, c: c, s: s,
                              radius: hypot(0.18, bar.width / 2))
            for o in obstacles {
                if rectsOverlap(body, o) || rectsOverlap(mirror, o) {
                    return true
                }
            }
            return false
        }

        func goalReached(_ pose: Pose, startTheta: Double) -> Bool {
            let centre = Kinematics.bodyCenter(pose, vehicle: vehicle)
            let dx = centre.x - t.x, dy = centre.y - t.y
            let s = dx * f.into.x + dy * f.into.y
            let l = dx * f.lateral.x + dy * f.lateral.y
            if f.parallel {
                // Fully out sideways into the street.
                return s < -f.depth / 2 - vehicle.width / 2 - 0.1
            }
            let turned = abs(Geometry.wrapAngle(pose.theta - startTheta))
            let outOfMouth = s < -f.depth / 2 - vehicle.length * 0.30
            return (outOfMouth && turned > 0.75)
                || (s < -f.depth / 2 - vehicle.length * 0.55)
                || (outOfMouth && abs(l) > f.width)
                || hypot(dx, dy) > vehicle.length * 1.6
        }

        // Simulate segments: (direction +1 fwd / -1 rev, steer,
        // max heading change or distance). Returns true on goal.
        func simulate(start: Pose, segments: [(dir: Double, steer: Double,
                                               limit: Double, byAngle: Bool)])
            -> Bool {
            var pose = start
            if collides(pose) { return false }
            let step = vehicle.length > 7 ? 0.14 : 0.08
            for seg in segments {
                var travelled = 0.0
                let startTheta = pose.theta
                while true {
                    if goalReached(pose, startTheta: start.theta) {
                        return true
                    }
                    let done = seg.byAngle
                        ? abs(Geometry.wrapAngle(pose.theta - startTheta))
                            >= seg.limit
                        : travelled >= seg.limit
                    if done { break }
                    if travelled > vehicle.length * 3.2 { return false }
                    pose = Kinematics.advance(pose, ds: seg.dir * step,
                                              delta: seg.steer,
                                              vehicle: vehicle)
                    travelled += step
                    if collides(pose) { return false }
                }
            }
            return goalReached(pose, startTheta: start.theta)
        }

        let maxSteer = vehicle.maxSteer
        let scale = min(2.6, vehicle.length / 4.38)
        var headings: [Double] = []
        for h in t.headings
        where !headings.contains(where: {
            abs(Geometry.wrapAngle($0 - h)) < 0.01
        }) { headings.append(h) }
        if headings.isEmpty { headings = [t.angle] }

        for heading in headings {
            let start = Kinematics.centerToRear(x: t.x, y: t.y,
                                                angle: heading,
                                                vehicle: vehicle)
            if collides(start) { continue }
            // Exit direction: nose pointing into the bay -> reverse
            // out; nose out (reverse-parked) -> drive out. Parallel
            // gaps: try forward first, then reverse.
            let noseInto = cos(heading) * f.into.x
                + sin(heading) * f.into.y > 0.3
            let dirs: [Double] = f.parallel ? [1, -1]
                : [noseInto ? -1 : 1]
            for dir in dirs {
                // Family C (parallel): arc out, diagonal, counter-arc
                // back to parallel with the street, drive away.
                if f.parallel {
                    for straight in [0.0, 0.6, 1.2, -0.6, -1.2] {
                        for steerFrac in [1.0, -1.0, 0.8, -0.8] {
                            for swing in [0.3, 0.4, 0.55, 0.7, 0.85] {
                                let steer = steerFrac * maxSteer
                                var segs: [(Double, Double, Double, Bool)] = []
                                if straight != 0 {
                                    segs.append((straight > 0 ? dir : -dir, 0,
                                                 abs(straight) * scale, false))
                                }
                                segs.append((dir, steer, swing, true))
                                segs.append((dir, 0, vehicle.length * 0.55, false))
                                segs.append((dir, -steer, swing, true))
                                segs.append((dir, 0, vehicle.length * 1.2, false))
                                if simulate(start: start, segments: segs) {
                                    return true
                                }
                            }
                        }
                    }
                }
                // Family A: straight out a bit, then one arc.
                for straight in [0.0, 0.8, 1.8, 3.2] {
                    for steerFrac in [1.0, 0.72, -1.0, -0.72] {
                        let steer = steerFrac * maxSteer
                        var segs: [(Double, Double, Double, Bool)] = []
                        if straight > 0 {
                            segs.append((dir, 0, straight * scale, false))
                        }
                        segs.append((dir, steer, 1.85, true))
                        segs.append((dir, 0, vehicle.length * 1.2, false))
                        if simulate(start: start, segments: segs) {
                            return true
                        }
                    }
                }
                // Family B: one shuffle （分步平移） — arc, counter-arc
                // back, arc out. This is what rescues the extreme
                // tiers where the aisle is too narrow for one arc.
                for straight in [0.0, 0.7] {
                    for steerFrac in [1.0, -1.0, 0.8, -0.8] {
                        for swing in [0.45, 0.7] {
                            let steer = steerFrac * maxSteer
                            var segs: [(Double, Double, Double, Bool)] = []
                            if straight > 0 {
                                segs.append((dir, 0, straight * scale, false))
                            }
                            segs.append((dir, steer, swing, true))
                            segs.append((-dir, -steer, swing, true))
                            segs.append((dir, steer, 1.85, true))
                            segs.append((dir, 0, vehicle.length * 1.2, false))
                            if simulate(start: start, segments: segs) {
                                return true
                            }
                        }
                    }
                }
            }
        }
        // Entry search: nose-in bays are much harder to reverse
        // out of than to drive into, so an exit-only proof would
        // reject genuinely parkable pockets. Approach along the
        // aisle from either side, one arc (plus a straight) into
        // the bay; success is reaching the pocket aligned.
        if !f.parallel {
            let intoHeading = atan2(f.into.y, f.into.x)
            for heading in headings {
                let noseInto = cos(heading) * f.into.x
                    + sin(heading) * f.into.y > 0.3
                let dir: Double = noseInto ? 1 : -1
                let finalHeading = noseInto ? intoHeading
                    : intoHeading + .pi
                for side in [1.0, -1.0] {
                    // Travel along the aisle toward the bay.
                    let travel = Vec2(x: -f.lateral.x * side,
                                      y: -f.lateral.y * side)
                    let startHeading = atan2(travel.y, travel.x)
                    let turn = Geometry.wrapAngle(finalHeading - startHeading)
                    if abs(turn) < 0.5 { continue }
                    for offsetFrac in [0.45, 0.58, 0.68, 0.8] {
                        for aisleFrac in [0.6, 0.8, 1.0] {
                            for straightFrac in [0.0, 0.18, 0.38] {
                                for steerFrac in [1.0, 0.85, 0.7] {
                                    let s0 = -f.depth / 2
                                        - aisleFrac * vehicle.length
                                    let l0 = side * offsetFrac
                                        * vehicle.length
                                    let cx = t.x + f.into.x * s0
                                        + f.lateral.x * l0
                                    let cy = t.y + f.into.y * s0
                                        + f.lateral.y * l0
                                    var pose = Kinematics.centerToRear(
                                        x: cx, y: cy, angle: startHeading,
                                        vehicle: vehicle)
                                    if collides(pose) { continue }
                                    let step = vehicle.length > 7
                                        ? 0.14 : 0.08
                                    var ok = true
                                    var travelled = 0.0
                                    let steer = (turn > 0 ? 1.0 : -1.0)
                                        * dir * steerFrac * maxSteer
                                    while ok {
                                        let centre = Kinematics.bodyCenter(
                                            pose, vehicle: vehicle)
                                        let dx = centre.x - t.x
                                        let dy = centre.y - t.y
                                        let ss = dx * f.into.x
                                            + dy * f.into.y
                                        let ll = dx * f.lateral.x
                                            + dy * f.lateral.y
                                        let aligned = abs(Geometry
                                            .wrapAngle(pose.theta
                                                       - finalHeading)) < 0.06
                                        if aligned && ss >= -0.9
                                            && abs(ll) <= 0.45 {
                                            return true
                                        }
                                        if travelled
                                            > vehicle.length * 3.4 {
                                            ok = false; break
                                        }
                                        let inStraight = travelled
                                            < straightFrac * vehicle.length
                                        let delta = inStraight || aligned
                                            ? 0 : steer
                                        pose = Kinematics.advance(
                                            pose, ds: dir * step,
                                            delta: delta, vehicle: vehicle)
                                        travelled += step
                                        if collides(pose) { ok = false }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            // Shuffle entry （分步平移）: arc part-way in, reverse
            // counter-arc to re-angle, arc the rest. This is how a
            // bus actually gets into a tight nose-in pocket.
            for heading in headings {
                let noseInto = cos(heading) * f.into.x
                    + sin(heading) * f.into.y > 0.3
                let dir: Double = noseInto ? 1 : -1
                let finalHeading = noseInto ? intoHeading
                    : intoHeading + .pi
                for side in [1.0, -1.0] {
                    let travel = Vec2(x: -f.lateral.x * side,
                                      y: -f.lateral.y * side)
                    let startHeading = atan2(travel.y, travel.x)
                    let turn = Geometry.wrapAngle(finalHeading - startHeading)
                    if abs(turn) < 0.5 { continue }
                    let steerSign = (turn > 0 ? 1.0 : -1.0) * dir
                    for offsetFrac in [0.5, 0.65, 0.8] {
                        for aisleFrac in [0.6, 0.85, 1.1] {
                            for swing1 in [0.5, 0.75, 1.0] {
                                for swing2 in [0.35, 0.55, 0.75] {
                                    let s0 = -f.depth / 2
                                        - aisleFrac * vehicle.length
                                    let l0 = side * offsetFrac
                                        * vehicle.length
                                    let start = Kinematics.centerToRear(
                                        x: t.x + f.into.x * s0
                                            + f.lateral.x * l0,
                                        y: t.y + f.into.y * s0
                                            + f.lateral.y * l0,
                                        angle: startHeading,
                                        vehicle: vehicle)
                                    if collides(start) { continue }
                                    // simulate() checks the exit goal;
                                    // reuse its collision stepping via
                                    // a local entry-goal variant below.
                                    var pose = start
                                    var ok = true
                                    func run(_ d: Double, _ steer: Double,
                                             _ limit: Double,
                                             _ byAngle: Bool) -> Bool {
                                        var travelled = 0.0
                                        let th0 = pose.theta
                                        let step = vehicle.length > 7
                                            ? 0.14 : 0.08
                                        while ok {
                                            let centre = Kinematics
                                                .bodyCenter(pose,
                                                            vehicle: vehicle)
                                            let dx = centre.x - t.x
                                            let dy = centre.y - t.y
                                            let ss = dx * f.into.x
                                                + dy * f.into.y
                                            let ll = dx * f.lateral.x
                                                + dy * f.lateral.y
                                            let aligned = abs(Geometry
                                                .wrapAngle(pose.theta
                                                    - finalHeading)) < 0.06
                                            if aligned && ss >= -0.9
                                                && abs(ll) <= 0.45 {
                                                return true
                                            }
                                            let done = byAngle
                                                ? abs(Geometry.wrapAngle(
                                                    pose.theta - th0))
                                                    >= limit
                                                : travelled >= limit
                                            if done { return false }
                                            if travelled
                                                > vehicle.length * 3.2 {
                                                ok = false; return false
                                            }
                                            pose = Kinematics.advance(
                                                pose, ds: d * step,
                                                delta: steer,
                                                vehicle: vehicle)
                                            travelled += step
                                            if collides(pose) { ok = false }
                                        }
                                        return false
                                    }
                                    let ms = maxSteer
                                    if run(dir, steerSign * ms, swing1, true)
                                        || (ok && run(-dir, -steerSign * ms,
                                                      swing2, true))
                                        || (ok && run(dir, steerSign * ms,
                                                      1.8, true))
                                        || (ok && run(dir, 0,
                                                      vehicle.length,
                                                      false)) {
                                        return true
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return false
    }
}
