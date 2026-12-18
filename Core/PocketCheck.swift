import Foundation

/// Difficulty metrics for a parking pocket, measured from the level
/// geometry itself (not from generator bookkeeping), plus a
/// feasibility proof that simulates the entry the way a human drives
/// it: start from a reachable pose in the open aisle (heading along
/// the aisle, with a clear approach run behind), then drive one arc
/// — or one shuffle — into the bay until the game's own pass rule
/// (`targetInside` + heading tolerance) is satisfied. Steering is
/// integrated at the vehicle's real steer rate (no instant full
/// lock), collision uses the real sprite silhouettes (mirrors
/// included, lightly decimated), and every obstacle is inflated by
/// `humanMargin` so the proof keeps 10+ cm of human tolerance
/// everywhere. The previous proof searched an idealised exit
/// manoeuvre and reversed it; that accepted pockets whose only
/// "entry" started trapped between the opposite row and the
/// partition, or needed centimetre-perfect steering. A level that
/// passes here can be parked by a person with one arc or one
/// shuffle, which is what lets the random generator and the
/// large-vehicle levels stay tight at the bay mouth without ever
/// being impossible.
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
        if t.h <= vehicle.width + 1.4
            || (t.w >= vehicle.length * 0.9
                && t.h < vehicle.length * 0.75) {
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

    // MARK: - Feasibility (forward entry proof)

    /// Obstacle inflation for the proof: the manoeuvre must keep
    /// this much clearance everywhere, so a human — not just the
    /// search — can reproduce it.
    public static let humanMargin = 0.12

    /// Decimate a silhouette polygon to at most `maxPoints` points.
    /// The contour deviation this introduces is a few centimetres,
    /// well inside `humanMargin`.
    static func decimated(_ pts: [Vec2], maxPoints: Int = 12) -> [Vec2] {
        guard pts.count > maxPoints else { return pts }
        let stride = Double(pts.count) / Double(maxPoints)
        return (0..<maxPoints).map { pts[Int(Double($0) * stride)] }
    }

    /// Grow a collision shape by the human margin.
    static func inflated(_ shape: CollisionShape) -> CollisionShape {
        var s = shape
        let m = humanMargin
        if s.kind == .circle {
            s.circleRadius = (s.circleRadius ?? min(s.hw, s.hh)) + m
        } else if s.kind == .poly, let pts = s.polygon {
            let grown = decimated(pts).map { p -> Vec2 in
                let r = hypot(p.x, p.y)
                guard r > 0.01 else { return p }
                let k = (r + m) / r
                return Vec2(x: p.x * k, y: p.y * k)
            }
            s.polygon = grown
            s.radius = Silhouettes.polygonRadius(grown)
        }
        s.hw += m
        s.hh += m
        return s
    }

    /// Is there a human-drivable entry into the pocket? Simulates
    /// forward from reachable aisle poses (see the type doc).
    public static func entryFeasible(level: Level, vehicle: Vehicle) -> Bool {
        let f = frame(level: level, vehicle: vehicle)
        let t = level.target
        let spec = TargetSpec(t)
        let scenario = ScenarioBuilder.build(level, vehicle: vehicle)
        let reach = vehicle.length * 1.9 + 7
        // Inflated obstacle outlines in world space, precomputed
        // once: the simulation steps thousands of poses and must
        // not re-derive polygons (or trig) per step.
        struct Obs {
            var pts: [Vec2]
            var minX: Double, maxX: Double, minY: Double, maxY: Double
            var cx: Double, cy: Double, radius: Double
        }
        let obstacles: [Obs] = scenario.obstacles.compactMap { o in
            let shape = o.collisionShape
            let d = hypot(o.x - t.x, o.y - t.y) - shape.boundingRadius
            guard o.type == "bound" || d < reach else { return nil }
            let pts = decimated(Collision.shapePoints(inflated(shape)))
            let minX = pts.map(\.x).min() ?? o.x
            let maxX = pts.map(\.x).max() ?? o.x
            let minY = pts.map(\.y).min() ?? o.y
            let maxY = pts.map(\.y).max() ?? o.y
            return Obs(pts: pts, minX: minX, maxX: maxX,
                       minY: minY, maxY: maxY,
                       cx: (minX + maxX) / 2, cy: (minY + maxY) / 2,
                       radius: hypot(maxX - minX, maxY - minY) / 2)
        }
        var playerPts = Silhouettes.points(vehicleId: vehicle.id,
                                           length: vehicle.length,
                                           width: vehicle.width)
        if playerPts.isEmpty {
            playerPts = Collision.shapePoints(
                CarBody.rect(pose: Pose(x: 0, y: 0, theta: 0), vehicle: vehicle))
        }
        playerPts = decimated(playerPts)
        let playerRadius = playerPts.map { hypot($0.x, $0.y) }.max() ?? 0
        let dynamics = Dynamics.profile(for: vehicle)
        let creep = vehicle.vehicleClass == .large ? 0.65 : 0.9 // m/s
        let dsAbs = vehicle.vehicleClass == .large ? 0.10 : 0.07
        let steerStep = dynamics.steerRate * dsAbs / creep
        let maxSteer = vehicle.maxSteer

        func segHit(_ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ p4: Vec2) -> Bool {
            let d1 = (p4.x - p3.x) * (p1.y - p3.y)
                - (p4.y - p3.y) * (p1.x - p3.x)
            let d2 = (p4.x - p3.x) * (p2.y - p3.y)
                - (p4.y - p3.y) * (p2.x - p3.x)
            let d3 = (p2.x - p1.x) * (p3.y - p1.y)
                - (p2.y - p1.y) * (p3.x - p1.x)
            let d4 = (p2.x - p1.x) * (p4.y - p1.y)
                - (p2.y - p1.y) * (p4.x - p1.x)
            return ((d1 > 0) != (d2 > 0)) && ((d3 > 0) != (d4 > 0))
        }
        func collides(_ pose: Pose) -> Bool {
            let c = Kinematics.bodyCenter(pose, vehicle: vehicle)
            let co = cos(pose.theta), si = sin(pose.theta)
            var minX = Double.infinity, maxX = -Double.infinity
            var minY = Double.infinity, maxY = -Double.infinity
            var world: [Vec2] = []
            world.reserveCapacity(playerPts.count)
            for p in playerPts {
                let w = Vec2(x: c.x + p.x * co - p.y * si,
                             y: c.y + p.x * si + p.y * co)
                world.append(w)
                minX = min(minX, w.x); maxX = max(maxX, w.x)
                minY = min(minY, w.y); maxY = max(maxY, w.y)
            }
            for o in obstacles {
                let dx = o.cx - c.x, dy = o.cy - c.y
                let rr = playerRadius + o.radius
                if dx * dx + dy * dy > rr * rr { continue }
                if o.maxX < minX || o.minX > maxX
                    || o.maxY < minY || o.minY > maxY { continue }
                for i in world.indices {
                    let p1 = world[i], p2 = world[(i + 1) % world.count]
                    for j in o.pts.indices {
                        let p3 = o.pts[j]
                        let p4 = o.pts[(j + 1) % o.pts.count]
                        if max(p3.x, p4.x) < min(p1.x, p2.x)
                            || min(p3.x, p4.x) > max(p1.x, p2.x)
                            || max(p3.y, p4.y) < min(p1.y, p2.y)
                            || min(p3.y, p4.y) > max(p1.y, p2.y) {
                            continue
                        }
                        if segHit(p1, p2, p3, p4) {
                            return true
                        }
                    }
                }
                if Collision.pointInPolygon(world[0].x, world[0].y, o.pts)
                    || Collision.pointInPolygon(o.pts[0].x, o.pts[0].y,
                                                world) {
                    return true
                }
            }
            return false
        }
        func goal(_ pose: Pose) -> Bool {
            // Cheap proximity gate: the pass pose is at the target.
            let c = Kinematics.bodyCenter(pose, vehicle: vehicle)
            if abs(c.x - t.x) > vehicle.length || abs(c.y - t.y) > vehicle.length {
                return false
            }
            let tol = spec.tol * Geometry.deg2rad
            guard spec.headings.contains(where: {
                abs(Geometry.wrapAngle(pose.theta - $0)) <= tol
            }) else { return false }
            return targetInside(body: CarBody.rect(pose: pose, vehicle: vehicle),
                                theta: pose.theta, spec: spec,
                                vehicleLength: vehicle.length)
        }
        func frameCoords(_ pose: Pose) -> (s: Double, l: Double) {
            let c = Kinematics.bodyCenter(pose, vehicle: vehicle)
            let dx = c.x - t.x, dy = c.y - t.y
            return (dx * f.into.x + dy * f.into.y,
                    dx * f.lateral.x + dy * f.lateral.y)
        }
        func poseAt(s: Double, l: Double, heading: Double) -> Pose {
            Kinematics.centerToRear(
                x: t.x + f.into.x * s + f.lateral.x * l,
                y: t.y + f.into.y * s + f.lateral.y * l,
                angle: heading, vehicle: vehicle)
        }

        // Entry pose must sit in the open aisle: not beyond the
        // opposite row (the trapped corridor behind it), collision
        // free with margin, and reachable along the aisle — the
        // approach run behind it, heading along the aisle, is clear.
        var entryCache: [Int64: Bool] = [:]
        func entryOK(s: Double, l: Double, heading: Double) -> Bool {
            let key = (Int64((s * 20).rounded()) + 4096) << 42
                | (Int64((l * 20).rounded()) + 4096) << 21
                | (Int64((heading * 20).rounded()) + 4096)
            if let cached = entryCache[key] { return cached }
            var ok = !collides(poseAt(s: s, l: l, heading: heading))
            if ok {
                let ux = cos(heading), uy = sin(heading)
                let c = Kinematics.bodyCenter(
                    poseAt(s: s, l: l, heading: heading), vehicle: vehicle)
                var d = 0.25
                while ok && d <= vehicle.length * 0.6 {
                    let p = Kinematics.centerToRear(
                        x: c.x - ux * d, y: c.y - uy * d,
                        angle: heading, vehicle: vehicle)
                    if collides(p) { ok = false }
                    d += 0.2
                }
            }
            entryCache[key] = ok
            return ok
        }

        // One simulated entry. `shuffleSwing` nil = single arc;
        // otherwise arc part-way, one counter-arc back out, arc in.
        func simulate(entry: Pose, finalHeading: Double, dir startDir: Double,
                      steerFrac: Double, switchErr: Double,
                      shuffleSwing: Double?) -> Bool {
            var pose = entry
            var dir = startDir
            var steer = 0.0
            var phase = 0 // 0 arc, 1 shuffle out, 2 arc again, 3 align
            var travelled = 0.0, segTravelled = 0.0
            let turnSign: Double = Geometry.wrapAngle(
                finalHeading - entry.theta) >= 0 ? 1 : -1
            let maxTravel = vehicle.length * 3.6 + 6
            while travelled <= maxTravel {
                if goal(pose) { return true }
                let err = Geometry.wrapAngle(finalHeading - pose.theta)
                let absErr = abs(err)
                // Phase transitions.
                if phase == 0, let swing = shuffleSwing, absErr <= swing {
                    phase = 1; dir = -dir; segTravelled = 0
                } else if phase == 0 || phase == 2, absErr <= switchErr {
                    phase = 3
                } else if phase == 1,
                          absErr >= (shuffleSwing ?? 0) + 0.38
                            || segTravelled >= vehicle.length * 0.9 {
                    phase = 2; dir = -dir; segTravelled = 0
                }
                let steerTarget: Double
                switch phase {
                case 0, 2:
                    steerTarget = dir * turnSign * steerFrac * maxSteer
                case 1:
                    steerTarget = dir * -turnSign * steerFrac * maxSteer
                default:
                    // Align: steer toward a velocity direction that
                    // also closes the lateral error to the bay centre.
                    let (s, l) = frameCoords(pose)
                    let vel: Vec2
                    if f.parallel {
                        let fu = Vec2(x: cos(finalHeading),
                                      y: sin(finalHeading))
                        let fade = min(1, max(0, (abs(l) - 0.8) / 1.5))
                        let corr = max(-0.9, min(0.9, -s * 0.6)) * fade
                        vel = Vec2(x: fu.x * dir + f.into.x * corr,
                                   y: fu.y * dir + f.into.y * corr)
                    } else {
                        let fade = min(1, max(0, (0.5 - s) / 2.5))
                        let corr = max(-0.9, min(0.9, -l * 0.6)) * fade
                        vel = Vec2(x: f.into.x + f.lateral.x * corr,
                                   y: f.into.y + f.lateral.y * corr)
                    }
                    let desired = dir > 0 ? atan2(vel.y, vel.x)
                        : atan2(-vel.y, -vel.x)
                    let errD = Geometry.wrapAngle(desired - pose.theta)
                    steerTarget = dir * max(-maxSteer,
                                            min(maxSteer, 2.6 * errD))
                }
                steer += max(-steerStep, min(steerStep, steerTarget - steer))
                pose = Kinematics.advance(pose, ds: dir * dsAbs,
                                          delta: steer, vehicle: vehicle)
                travelled += dsAbs
                segTravelled += dsAbs
                if goal(pose) { return true }
                if collides(pose) { return false }
                let (s, l) = frameCoords(pose)
                if f.parallel {
                    if s > 0.9 || abs(l) > f.width / 2 + vehicle.length {
                        return false
                    }
                } else if s > f.depth / 2 + 0.4
                    || abs(l) > f.width + vehicle.length * 1.6 {
                    return false
                }
                if abs(Geometry.wrapAngle(finalHeading - pose.theta)) > 2.1 {
                    return false
                }
            }
            return false
        }

        // Parallel gap: S-curve in from alongside the gap.
        func simulateParallel(entry: Pose, finalHeading: Double,
                              dir: Double, steerFrac: Double,
                              swing: Double, straight: Double) -> Bool {
            var pose = entry
            var steer = 0.0
            // -1 straight, 0 arc, 1 counter-steer to parallel, 2 align
            var phase = straight > 0 ? -1 : 0
            var travelled = 0.0
            let intoHeading = atan2(f.into.y, f.into.x)
            // Rotate the velocity direction toward the kerb: when
            // reversing, the nose swings away from the kerb while
            // the tail goes in, so the heading turns opposite to
            // the into direction.
            let velHeading = dir > 0 ? entry.theta : entry.theta + .pi
            let turnSign: Double = Geometry.wrapAngle(
                intoHeading - velHeading) >= 0 ? 1 : -1
            while travelled <= vehicle.length * 3.2 + 4 {
                if goal(pose) { return true }
                let dev = abs(Geometry.wrapAngle(finalHeading - pose.theta))
                if phase == -1 && travelled >= straight { phase = 0 }
                if phase == 0 && dev >= swing - 0.15 { phase = 1 }
                if phase == 1 && dev <= 0.04 { phase = 2 }
                let steerTarget: Double
                if phase == -1 {
                    steerTarget = 0
                } else if phase == 0 {
                    steerTarget = dir * turnSign * steerFrac * maxSteer
                } else if phase == 1 {
                    // Counter-steer until parallel before the tail
                    // gets deep, like a human S-curve; aligning
                    // while still swung overshoots into the kerb.
                    steerTarget = dir * -turnSign * steerFrac * maxSteer
                } else {
                    let (s, l) = frameCoords(pose)
                    let fu = Vec2(x: cos(finalHeading), y: sin(finalHeading))
                    let fade = min(1, max(0, (f.width / 2 + 1.0 - abs(l)) / 2.5))
                    let corr = max(-1.2, min(1.2, -s * 0.8)) * fade
                    let vel = Vec2(x: fu.x * dir + f.into.x * corr,
                                   y: fu.y * dir + f.into.y * corr)
                    let desired = dir > 0 ? atan2(vel.y, vel.x)
                        : atan2(-vel.y, -vel.x)
                    let errD = Geometry.wrapAngle(desired - pose.theta)
                    steerTarget = dir * max(-maxSteer,
                                            min(maxSteer, 2.6 * errD))
                }
                steer += max(-steerStep, min(steerStep, steerTarget - steer))
                pose = Kinematics.advance(pose, ds: dir * dsAbs,
                                          delta: steer, vehicle: vehicle)
                travelled += dsAbs
                if goal(pose) { return true }
                if collides(pose) { return false }
                let (s, l) = frameCoords(pose)
                if s > 0.9 || abs(l) > f.width / 2 + vehicle.length {
                    return false
                }
            }
            return false
        }

        var headings: [Double] = []
        for h in t.headings
        where !headings.contains(where: {
            abs(Geometry.wrapAngle($0 - h)) < 0.01
        }) { headings.append(h) }
        if headings.isEmpty { headings = [t.angle] }
        // Reverse-in first: it is the natural way into a tight bay.
        headings.sort {
            (cos($0) * f.into.x + sin($0) * f.into.y)
                < (cos($1) * f.into.x + sin($1) * f.into.y)
        }

        if f.parallel {
            for finalHeading in headings {
                let finalSign: Double = (cos(finalHeading) * f.lateral.x
                    + sin(finalHeading) * f.lateral.y) >= 0 ? 1 : -1
                for dir in [-1.0, 1.0] {
                    for swing in [0.45, 0.38, 0.55, 0.32, 0.7] {
                        for straight in [0.8, 0.0] {
                            for steerFrac in [1.0, 0.85] {
                                // S-curve geometry: straight plus two
                                // arcs of `swing` shift the centre
                                // along the street by straight +
                                // 2R·sin(swing) and into the gap by
                                // 2R·(1-cos(swing)); start offset/out
                                // centred on those values.
                                let radius = vehicle.wheelbase
                                    / tan(steerFrac * maxSteer)
                                let idealOffset = straight
                                    + 2 * radius * sin(swing)
                                let idealOut = max(
                                    0.25, 2 * radius * (1 - cos(swing))
                                        - f.depth / 2)
                                for outDelta in [0.55, 1.0, 0.0, 1.8] {
                                    for offsetDelta in [0.0, -0.45, 0.45] {
                                        let s0 = -f.depth / 2
                                            - max(0.2, idealOut + outDelta)
                                        let l0 = (dir < 0 ? finalSign
                                                  : -finalSign)
                                            * (idealOffset + offsetDelta)
                                        guard entryOK(s: s0, l: l0,
                                                      heading: finalHeading)
                                        else { continue }
                                        let entry = poseAt(
                                            s: s0, l: l0,
                                            heading: finalHeading)
                                        if simulateParallel(
                                            entry: entry,
                                            finalHeading: finalHeading,
                                            dir: dir, steerFrac: steerFrac,
                                            swing: swing,
                                            straight: straight) {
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

        // Perpendicular / angled bay.
        for finalHeading in headings {
            let noseInto = cos(finalHeading) * f.into.x
                + sin(finalHeading) * f.into.y > 0.3
            let dir: Double = noseInto ? 1 : -1
            for travelSign in [1.0, -1.0] {
                let travel = Vec2(x: f.lateral.x * travelSign,
                                  y: f.lateral.y * travelSign)
                let entryHeading = atan2(travel.y, travel.x)
                let turn = abs(Geometry.wrapAngle(
                    finalHeading - entryHeading))
                if turn < 0.6 || turn > 2.6 { continue }
                // Single arc first, then one shuffle. Entry offset
                // is centred on the arc geometry: a 90° arc shifts
                // the body centre laterally by turn radius + centre
                // offset, so the entry must start that far along
                // the aisle or the car finishes off the bay axis.
                for shuffleSwing in [nil, 0.85, 0.65] as [Double?] {
                    let outs: [Double] = shuffleSwing == nil
                        ? [0.85, 0.68, 1.0, 0.5] : [0.85, 0.68]
                    for outFrac in outs {
                        for steerFrac in [1.0, 0.85] {
                            let radius = vehicle.wheelbase
                                / tan(steerFrac * maxSteer)
                            let ideal = radius + vehicle.centerOffset
                            let deltas: [Double] = shuffleSwing == nil
                                ? [0, -0.35, 0.35, 0.7, -0.7] : [0, -0.35]
                            for delta in deltas {
                                let s0 = -f.depth / 2
                                    - outFrac * vehicle.length
                                let l0 = (noseInto ? -travelSign
                                          : travelSign) * (ideal + delta)
                                guard entryOK(s: s0, l: l0,
                                              heading: entryHeading)
                                else { continue }
                                let entry = poseAt(s: s0, l: l0,
                                                   heading: entryHeading)
                                for switchErr in [0.12, 0.05, 0.28] {
                                    if simulate(
                                        entry: entry,
                                        finalHeading: finalHeading,
                                        dir: dir, steerFrac: steerFrac,
                                        switchErr: switchErr,
                                        shuffleSwing: shuffleSwing) {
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
