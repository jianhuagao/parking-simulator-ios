import Foundation

/// Collision shape following what is drawn (web collision.js):
/// - poly:   local-frame polygon traced from the sprite alpha contour
///           (mirrors included, non-convex) — the precise shape.
/// - car:    chamfered octagon (vector fallback drawing).
/// - circle: cones / tree trunks.
/// - rect:   plain oriented rectangle (walls, bounds, barriers: exact).
public struct CollisionShape: Equatable, Sendable {
    public enum Kind: String, Sendable { case rect, car, poly, circle }
    public var x: Double
    public var y: Double
    public var hw: Double // half extent along angle
    public var hh: Double // half extent across angle
    public var angle: Double
    public var kind: Kind
    public var polygon: [Vec2]? // local frame, for .poly
    public var circleRadius: Double?
    public var radius: Double? // bounding radius override (silhouettes)

    public init(x: Double, y: Double, hw: Double, hh: Double, angle: Double,
                kind: Kind = .rect, polygon: [Vec2]? = nil,
                circleRadius: Double? = nil, radius: Double? = nil) {
        self.x = x; self.y = y; self.hw = hw; self.hh = hh; self.angle = angle
        self.kind = kind; self.polygon = polygon
        self.circleRadius = circleRadius; self.radius = radius
    }

    public var boundingRadius: Double { radius ?? hypot(hw, hh) }
    var effectiveCircleRadius: Double { circleRadius ?? min(hw, hh) }
}

public enum Collision {
    public static let carCutX = 0.35 // chamfer run along the car's length (m)
    public static let carCutY = 0.28 // chamfer run across the car's width (m)

    public static func corners(_ r: CollisionShape) -> [Vec2] {
        let c = cos(r.angle), s = sin(r.angle)
        let ax = c * r.hw, ay = s * r.hw
        let bx = -s * r.hh, by = c * r.hh
        return [
            Vec2(x: r.x + ax + bx, y: r.y + ay + by),
            Vec2(x: r.x + ax - bx, y: r.y + ay - by),
            Vec2(x: r.x - ax - bx, y: r.y - ay - by),
            Vec2(x: r.x - ax + bx, y: r.y - ay + by),
        ]
    }

    private static func projectRadius(_ r: CollisionShape, _ axX: Double, _ axY: Double) -> Double {
        let c = cos(r.angle), s = sin(r.angle)
        return r.hw * abs(c * axX + s * axY) + r.hh * abs(-s * axX + c * axY)
    }

    /// Separating-axis test for two oriented rectangles (conservative box;
    /// editor validation / target fitting use this, as on the web).
    public static func rectsOverlap(_ a: CollisionShape, _ b: CollisionShape) -> Bool {
        let dx = b.x - a.x, dy = b.y - a.y
        let rr = a.boundingRadius + b.boundingRadius
        if dx * dx + dy * dy > rr * rr { return false }
        for ang in [a.angle, a.angle + .pi / 2, b.angle, b.angle + .pi / 2] {
            let ax = cos(ang), ay = sin(ang)
            if abs(dx * ax + dy * ay) > projectRadius(a, ax, ay) + projectRadius(b, ax, ay) {
                return false
            }
        }
        return true
    }

    public static func pointInRect(_ px: Double, _ py: Double, _ r: CollisionShape,
                                   margin: Double = 0) -> Bool {
        let c = cos(r.angle), s = sin(r.angle)
        let dx = px - r.x, dy = py - r.y
        let lx = dx * c + dy * s, ly = -dx * s + dy * c
        return abs(lx) <= r.hw + margin && abs(ly) <= r.hh + margin
    }

    private static func segIntersect(_ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ p4: Vec2) -> Vec2? {
        let d = (p2.x - p1.x) * (p4.y - p3.y) - (p2.y - p1.y) * (p4.x - p3.x)
        if abs(d) < 1e-12 { return nil }
        let t = ((p3.x - p1.x) * (p4.y - p3.y) - (p3.y - p1.y) * (p4.x - p3.x)) / d
        let u = ((p3.x - p1.x) * (p2.y - p1.y) - (p3.y - p1.y) * (p2.x - p1.x)) / d
        if t < 0 || t > 1 || u < 0 || u > 1 { return nil }
        return Vec2(x: p1.x + t * (p2.x - p1.x), y: p1.y + t * (p2.y - p1.y))
    }

    /// World-space polygon points of a shape (circles as a 16-gon).
    public static func shapePoints(_ r: CollisionShape) -> [Vec2] {
        let c = cos(r.angle), s = sin(r.angle)
        func toWorld(_ p: Vec2) -> Vec2 {
            Vec2(x: r.x + p.x * c - p.y * s, y: r.y + p.x * s + p.y * c)
        }
        if r.kind == .circle {
            let rad = r.effectiveCircleRadius
            return (0..<16).map { i in
                let a = Double(i) / 16 * 2 * .pi
                return Vec2(x: r.x + rad * cos(a), y: r.y + rad * sin(a))
            }
        }
        if r.kind == .poly, let pts = r.polygon { return pts.map(toWorld) }
        if r.kind != .car { return corners(r) }
        let cx = min(carCutX, r.hw * 0.45)
        let cy = min(carCutY, r.hh * 0.55)
        let (hw, hh) = (r.hw, r.hh)
        return [
            Vec2(x: hw - cx, y: -hh), Vec2(x: hw, y: -hh + cy),
            Vec2(x: hw, y: hh - cy), Vec2(x: hw - cx, y: hh),
            Vec2(x: -hw + cx, y: hh), Vec2(x: -hw, y: hh - cy),
            Vec2(x: -hw, y: -hh + cy), Vec2(x: -hw + cx, y: -hh),
        ].map(toWorld)
    }

    /// Ray-casting point-in-polygon.
    static func pointInPolygon(_ px: Double, _ py: Double, _ pts: [Vec2]) -> Bool {
        var inside = false
        var j = pts.count - 1
        for i in pts.indices {
            let xi = pts[i].x, yi = pts[i].y, xj = pts[j].x, yj = pts[j].y
            if (yi > py) != (yj > py), px < ((xj - xi) * (py - yi)) / (yj - yi) + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    static func segDist(_ px: Double, _ py: Double, _ a: Vec2, _ b: Vec2) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t = len2 == 0 ? 0 : max(0, min(1, ((px - a.x) * dx + (py - a.y) * dy) / len2))
        return hypot(px - (a.x + t * dx), py - (a.y + t * dy))
    }

    /// Inclusive segment-segment intersection (touching/collinear counts).
    private static func segsIntersect(_ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ p4: Vec2) -> Bool {
        let d1 = (p4.x - p3.x) * (p1.y - p3.y) - (p4.y - p3.y) * (p1.x - p3.x)
        let d2 = (p4.x - p3.x) * (p2.y - p3.y) - (p4.y - p3.y) * (p2.x - p3.x)
        let d3 = (p2.x - p1.x) * (p3.y - p1.y) - (p2.y - p1.y) * (p3.x - p1.x)
        let d4 = (p2.x - p1.x) * (p4.y - p1.y) - (p2.y - p1.y) * (p4.x - p1.x)
        if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0))
            && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return true }
        func onSeg(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Bool {
            min(a.x, b.x) <= p.x && p.x <= max(a.x, b.x)
                && min(a.y, b.y) <= p.y && p.y <= max(a.y, b.y)
        }
        return (d1 == 0 && onSeg(p1, p3, p4)) || (d2 == 0 && onSeg(p2, p3, p4))
            || (d3 == 0 && onSeg(p3, p1, p2)) || (d4 == 0 && onSeg(p4, p1, p2))
    }

    /// Is a world point inside shape r (grown by `margin`)?
    public static func pointInShape(_ px: Double, _ py: Double, _ r: CollisionShape,
                                    margin: Double = 0) -> Bool {
        if r.kind == .circle {
            return hypot(px - r.x, py - r.y) <= r.effectiveCircleRadius + margin
        }
        if r.kind == .poly, let pts = r.polygon {
            let c = cos(r.angle), s = sin(r.angle)
            let dx = px - r.x, dy = py - r.y
            let lx = dx * c + dy * s, ly = -dx * s + dy * c
            if pointInPolygon(lx, ly, pts) { return true }
            if margin == 0 { return false }
            return pts.indices.contains {
                segDist(lx, ly, pts[$0], pts[($0 + 1) % pts.count]) <= margin
            }
        }
        if r.kind != .car { return pointInRect(px, py, r, margin: margin) }
        let c = cos(r.angle), s = sin(r.angle)
        let dx = px - r.x, dy = py - r.y
        let lx = abs(dx * c + dy * s), ly = abs(-dx * s + dy * c)
        if lx > r.hw + margin || ly > r.hh + margin { return false }
        let cx = min(carCutX, r.hw * 0.45)
        let cy = min(carCutY, r.hh * 0.55)
        let ex = lx - (r.hw - cx), ey = ly - (r.hh - cy)
        return ex <= 0 || ey <= 0 || ex / cx + ey / cy <= 1 + margin / min(cx, cy)
    }

    /// Exact overlap test for two collision shapes in any combination.
    /// Touching counts as overlapping. Exact for the non-convex silhouette,
    /// where SAT would false-positive in the mirror notches.
    public static func shapesOverlap(_ a: CollisionShape, _ b: CollisionShape) -> Bool {
        shapesOverlap(a, b, worldPointsB: nil)
    }

    static func shapesOverlap(_ a: CollisionShape, _ b: CollisionShape,
                              worldPointsB: [Vec2]?) -> Bool {
        let rr = a.boundingRadius + b.boundingRadius
        let dx = b.x - a.x, dy = b.y - a.y
        if dx * dx + dy * dy > rr * rr { return false }
        if a.kind == .circle && b.kind == .circle {
            return hypot(dx, dy) <= a.effectiveCircleRadius + b.effectiveCircleRadius
        }
        if a.kind == .circle || b.kind == .circle {
            let circ = a.kind == .circle ? a : b
            let other = a.kind == .circle ? b : a
            let pts = shapePoints(other)
            if pointInPolygon(circ.x, circ.y, pts) { return true }
            let rad = circ.effectiveCircleRadius
            return pts.indices.contains {
                segDist(circ.x, circ.y, pts[$0], pts[($0 + 1) % pts.count]) <= rad
            }
        }
        let pa = shapePoints(a), pb = worldPointsB ?? shapePoints(b)
        func aabb(_ pts: [Vec2]) -> (Double, Double, Double, Double) {
            var minX = Double.infinity, maxX = -Double.infinity
            var minY = Double.infinity, maxY = -Double.infinity
            for p in pts {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return (minX, maxX, minY, maxY)
        }
        let (aMinX, aMaxX, aMinY, aMaxY) = aabb(pa)
        let (bMinX, bMaxX, bMinY, bMaxY) = aabb(pb)
        if aMaxX < bMinX || bMaxX < aMinX || aMaxY < bMinY || bMaxY < aMinY { return false }
        for i in pa.indices {
            let p1 = pa[i], p2 = pa[(i + 1) % pa.count]
            let minX = min(p1.x, p2.x), maxX = max(p1.x, p2.x)
            let minY = min(p1.y, p2.y), maxY = max(p1.y, p2.y)
            if maxX < bMinX || minX > bMaxX || maxY < bMinY || minY > bMaxY { continue }
            for j in pb.indices {
                let p3 = pb[j], p4 = pb[(j + 1) % pb.count]
                if max(p3.x, p4.x) < minX || min(p3.x, p4.x) > maxX
                    || max(p3.y, p4.y) < minY || min(p3.y, p4.y) > maxY { continue }
                if segsIntersect(p1, p2, p3, p4) { return true }
            }
        }
        return pointInPolygon(pa[0].x, pa[0].y, pb) || pointInPolygon(pb[0].x, pb[0].y, pa)
    }

    /// Rough contact point: mean of vertices inside the other + edge crossings.
    public static func contactPoint(_ a: CollisionShape, _ b: CollisionShape) -> Vec2 {
        let ca = shapePoints(a), cb = shapePoints(b)
        var pts: [Vec2] = []
        for p in ca where pointInShape(p.x, p.y, b) { pts.append(p) }
        for p in cb where pointInShape(p.x, p.y, a) { pts.append(p) }
        for i in ca.indices {
            for j in cb.indices {
                if let q = segIntersect(ca[i], ca[(i + 1) % ca.count],
                                        cb[j], cb[(j + 1) % cb.count]) { pts.append(q) }
            }
        }
        if pts.isEmpty { return Vec2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        return Vec2(x: pts.reduce(0) { $0 + $1.x } / Double(pts.count),
                    y: pts.reduce(0) { $0 + $1.y } / Double(pts.count))
    }

    /// Distance along a ray (unit direction) to a rect, or ∞ if missed within maxT.
    public static func rayRect(ox: Double, oy: Double, dx: Double, dy: Double,
                               _ r: CollisionShape, maxT: Double) -> Double {
        let c = cos(r.angle), s = sin(r.angle)
        let rx = ox - r.x, ry = oy - r.y
        let lox = rx * c + ry * s, loy = -rx * s + ry * c
        let ldx = dx * c + dy * s, ldy = -dx * s + dy * c
        var tmin = -Double.infinity, tmax = Double.infinity
        func slab(_ o: Double, _ d: Double, _ h: Double) -> Bool {
            if abs(d) < 1e-9 { return abs(o) <= h }
            var t1 = (-h - o) / d, t2 = (h - o) / d
            if t1 > t2 { swap(&t1, &t2) }
            tmin = max(tmin, t1); tmax = min(tmax, t2)
            return tmin <= tmax
        }
        if !slab(lox, ldx, r.hw) || !slab(loy, ldy, r.hh) { return .infinity }
        if tmax < 0 { return .infinity }
        let t = max(0, tmin)
        return t <= maxT ? t : .infinity
    }

    /// Distance along a ray to a collision shape (exact for polygons/circles,
    /// so sensors report the same outline collision uses, mirrors included).
    public static func rayShape(ox: Double, oy: Double, dx: Double, dy: Double,
                                _ r: CollisionShape, maxT: Double) -> Double {
        rayShape(ox: ox, oy: oy, dx: dx, dy: dy, r, maxT: maxT, worldPoints: nil)
    }

    static func rayShape(ox: Double, oy: Double, dx: Double, dy: Double,
                         _ r: CollisionShape, maxT: Double, worldPoints: [Vec2]?) -> Double {
        if r.kind == .circle {
            let rx = ox - r.x, ry = oy - r.y, rad = r.effectiveCircleRadius
            let b = rx * dx + ry * dy
            let c = rx * rx + ry * ry - rad * rad
            if c <= 0 { return 0 }
            let disc = b * b - c
            if disc < 0 { return .infinity }
            let t = -b - sqrt(disc)
            return t >= 0 && t <= maxT ? t : .infinity
        }
        guard r.kind == .poly, r.polygon != nil else {
            return rayRect(ox: ox, oy: oy, dx: dx, dy: dy, r, maxT: maxT)
        }
        let rx = ox - r.x, ry = oy - r.y, rad = r.boundingRadius
        let b = rx * dx + ry * dy
        if b > 0 && rx * rx + ry * ry > rad * rad { return .infinity }
        if b * b - (rx * rx + ry * ry - rad * rad) < 0 { return .infinity }
        let pts = worldPoints ?? shapePoints(r)
        if pointInPolygon(ox, oy, pts) { return 0 }
        var best = Double.infinity
        for i in pts.indices {
            let a = pts[i], bb = pts[(i + 1) % pts.count]
            let ex = bb.x - a.x, ey = bb.y - a.y
            let denom = dx * ey - dy * ex
            if abs(denom) < 1e-12 { continue }
            let t = ((a.x - ox) * ey - (a.y - oy) * ex) / denom
            let u = ((a.x - ox) * dy - (a.y - oy) * dx) / denom
            if t >= 0 && t < best && u >= 0 && u <= 1 { best = t }
        }
        return best <= maxT ? best : .infinity
    }
}
