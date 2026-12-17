import SwiftUI

// Reverse camera: a centre-console style window that slides in at the
// top of the screen while reversing. The picture is a perspective
// projection of the same SceneSnapshot the top-down renderer uses —
// ground paint, bays, targets and obstacles behind the car are mapped
// through a virtual camera at the rear bumper (height 1.22 m, pitched
// down 28 degrees, mirrored like a real rear camera so the car's left
// stays on the left of the screen). Obstacles are extruded to a
// per-type height with shaded side faces, so distance and position
// read at a glance. Dynamic guide lines follow the rear corners'
// predicted trajectory from the bicycle model (Kinematics.advance),
// split red / yellow / green by distance behind the bumper.
//
// The window is a leaf view reading session.frame itself (like
// NearSteeringWheelIndicator), so per-frame redraws stay out of the
// HUD. It never takes touches, and GameView places it under the HUD
// in the ZStack, so the expanded top panel always draws over it.

struct ReverseCameraView: View {
    var session: GameSession
    var appState: AppState
    var landscape: Bool
    var size: CGSize
    var insets: EdgeInsets
    /// Exam mode has a persistent bar under the top cluster; the
    /// window drops below it instead of covering the score.
    var exam: Bool

    var body: some View {
        _ = session.frame // redraw every tick: car and steer move
        let visibility = session.reverseCameraVisibility
        return ZStack(alignment: .top) {
            if visibility > 0.01, !session.paused, !session.finished {
                window
                    .opacity(visibility)
                    .scaleEffect(0.96 + 0.04 * visibility, anchor: .top)
                    .offset(y: (1 - visibility) * -14)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .padding(.top, topPadding)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var topPadding: CGFloat {
        if landscape { return insets.top + 10 }
        // Below the collapsed top-bar row (44 pt buttons at +12), clear
        // of the Dynamic Island; exam bar pushes it further down.
        return insets.top + 62 + (exam ? 78 : 0)
    }

    private var windowSize: CGSize {
        if landscape {
            var width = min(380, size.width * 0.44)
            var height = width * 0.57
            let maxHeight = size.height * 0.52
            if height > maxHeight {
                height = maxHeight
                width = height / 0.57
            }
            return CGSize(width: width, height: height)
        }
        let width = min(320, size.width - 28)
        return CGSize(width: width, height: width * 0.57)
    }

    private var window: some View {
        var snapshot = session.snapshot(sensorsEnabled: appState.sensorsEnabled)
        snapshot.night = appState.nightModeEnabled
        let winSize = windowSize
        return ZStack(alignment: .topLeading) {
            Canvas { context, canvasSize in
                ReverseCameraRenderer.draw(context: context, size: canvasSize,
                                           snapshot: snapshot)
            }
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.danger)
                    .frame(width: 6, height: 6)
                Text("game.reverseCamera")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.45), in: Capsule())
            .padding(8)
        }
        .frame(width: winSize.width, height: winSize.height)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}

// MARK: - Perspective renderer

enum ReverseCameraRenderer {
    private static let cameraHeight = 1.22 // metres above ground
    private static let pitch = 28.0 * Double.pi / 180 // down from horizontal
    private static let minDepth = 0.35 // near clip plane (camera space)

    /// Camera-space point: x lateral (car's right +), y up, z depth.
    private struct CamPoint {
        var x: Double
        var y: Double
        var z: Double
    }

    private struct RGB {
        var r: Double
        var g: Double
        var b: Double
        func color(_ factor: Double = 1, alpha: Double = 1) -> Color {
            Color(red: min(1, r * factor), green: min(1, g * factor),
                  blue: min(1, b * factor)).opacity(alpha)
        }
        static func hex(_ hex: String?) -> RGB? {
            guard let hex, hex.count == 7, hex.hasPrefix("#"),
                  let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
            return RGB(r: Double((value >> 16) & 0xFF) / 255,
                       g: Double((value >> 8) & 0xFF) / 255,
                       b: Double(value & 0xFF) / 255)
        }
    }

    static func draw(context: GraphicsContext, size: CGSize,
                     snapshot s: SceneSnapshot) {
        let width = Double(size.width), height = Double(size.height)
        guard width > 40, height > 40 else { return }
        let focal = width * 0.44
        let cx = width / 2, cy = height * 0.47
        let cosP = cos(pitch), sinP = sin(pitch)

        // Car frame: heading u, car's right r, camera at the rear bumper.
        let theta = s.carAngle
        let ux = cos(theta), uy = sin(theta)
        let rx = -uy, ry = ux
        let camX = s.carCentre.x - ux * s.vehicle.length / 2
        let camY = s.carCentre.y - uy * s.vehicle.length / 2

        /// World point -> (lateral, metres behind bumper).
        func carFrame(_ p: Vec2) -> (l: Double, d: Double) {
            let dx = p.x - camX, dy = p.y - camY
            return (dx * rx + dy * ry, -(dx * ux + dy * uy))
        }
        /// (lateral, behind, height) -> camera space.
        func cam(_ l: Double, _ d: Double, _ z: Double) -> CamPoint {
            CamPoint(x: l,
                     y: d * sinP + (z - cameraHeight) * cosP,
                     z: d * cosP + (cameraHeight - z) * sinP)
        }
        /// Clip a camera-space polygon to the near plane, then project.
        func project(_ points: [CamPoint]) -> [CGPoint] {
            var clipped: [CamPoint] = []
            guard !points.isEmpty else { return [] }
            for i in points.indices {
                let a = points[i]
                let b = points[(i + 1) % points.count]
                if a.z >= minDepth { clipped.append(a) }
                if (a.z >= minDepth) != (b.z >= minDepth) {
                    let t = (minDepth - a.z) / (b.z - a.z)
                    clipped.append(CamPoint(x: a.x + (b.x - a.x) * t,
                                            y: a.y + (b.y - a.y) * t,
                                            z: minDepth))
                }
            }
            return clipped.map {
                CGPoint(x: cx + focal * $0.x / $0.z,
                        y: cy - focal * $0.y / $0.z)
            }
        }
        func fill(_ points: [(l: Double, d: Double, z: Double)], _ color: Color) {
            let screen = project(points.map { cam($0.l, $0.d, $0.z) })
            guard screen.count >= 3 else { return }
            var path = Path()
            path.move(to: screen[0])
            for point in screen.dropFirst() { path.addLine(to: point) }
            path.closeSubpath()
            context.fill(path, with: .color(color))
        }
        func groundFill(_ points: [(l: Double, d: Double)], _ color: Color) {
            fill(points.map { (l: $0.l, d: $0.d, z: 0) }, color)
        }
        /// Painted ground line as a quad, so its width tapers with distance.
        func groundLine(_ a: (l: Double, d: Double), _ b: (l: Double, d: Double),
                        width lineWidth: Double, _ color: Color) {
            let dx = b.l - a.l, dy = b.d - a.d
            let length = max(0.001, hypot(dx, dy))
            let nx = -dy / length * lineWidth / 2
            let ny = dx / length * lineWidth / 2
            groundFill([(a.l + nx, a.d + ny), (b.l + nx, b.d + ny),
                        (b.l - nx, b.d - ny), (a.l - nx, a.d - ny)], color)
        }
        /// Obstacle footprint corners in car frame (world rect -> l/d).
        func footprint(_ o: Obstacle) -> [(l: Double, d: Double)] {
            let c = cos(o.angle), sn = sin(o.angle)
            return [(-o.hw, -o.hh), (o.hw, -o.hh), (o.hw, o.hh), (-o.hw, o.hh)]
                .map { local in
                    carFrame(Vec2(x: o.x + local.0 * c - local.1 * sn,
                                  y: o.y + local.0 * sn + local.1 * c))
                }
        }

        // MARK: Ground, horizon, light pool, speckle

        let asphalt = RGB.hex(s.level.background)
            ?? RGB(r: 0.28, g: 0.30, b: 0.33)
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(
                        Gradient(colors: [asphalt.color(0.55), asphalt.color(0.78)]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: size.height)))
        // Darker backdrop above the horizon line.
        let horizonY = cy - focal * tan(pitch)
        if horizonY > 0 {
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width,
                                     height: CGFloat(horizonY + 1))),
                         with: .color(Color(red: 0.11, green: 0.13, blue: 0.16)))
        }
        // Drivable area slightly lighter than the surround.
        let b = s.level.bounds
        groundFill([(b.x, b.y), (b.x + b.w, b.y),
                    (b.x + b.w, b.y + b.h), (b.x, b.y + b.h)]
                    .map { carFrame(Vec2(x: $0.0, y: $0.1)) },
                   asphalt.color(0.95))
        // Reverse-lamp pool of light on the ground behind the car.
        let poolCentre = CGPoint(x: cx, y: height * 1.02)
        context.fill(Path(ellipseIn: CGRect(x: cx - width * 0.55,
                                            y: height * 0.18,
                                            width: width * 1.1,
                                            height: height * 1.15)),
                     with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color(red: 1, green: 0.96, blue: 0.84)
                                .opacity(0.13), location: 0),
                            .init(color: .white.opacity(0), location: 1)]),
                        center: poolCentre, startRadius: 0,
                        endRadius: CGFloat(width * 0.55)))
        // World-fixed aggregate speckle: gives the ground motion parallax.
        let step = 0.55
        var speckles = Path()
        var gy = (camY / step).rounded(.down) * step - 10
        while gy < camY + 10 {
            var gx = (camX / step).rounded(.down) * step - 10
            while gx < camX + 10 {
                let h = hash(gx, gy)
                if h > 0.4 {
                    let point = carFrame(Vec2(x: gx + h * step * 0.6,
                                              y: gy + (1 - h) * step * 0.6))
                    if point.d > 0.25, point.d < 10, abs(point.l) < 8 {
                        let depth = cam(point.l, point.d, 0).z
                        let r = max(0.6, 1.5 / depth * width / 340)
                        let sx = cx + focal * point.l / depth
                        let sy = cy - focal * cam(point.l, point.d, 0).y / depth
                        speckles.addEllipse(in: CGRect(x: sx - r, y: sy - r * 0.6,
                                                       width: r * 2, height: r * 1.2))
                    }
                }
                gx += step
            }
            gy += step
        }
        context.fill(speckles, with: .color(.white.opacity(0.09)))

        // MARK: Ground paint (scenery, bays, target, curbs)

        for item in s.level.scenery ?? [] where (item.layer ?? "ground") == "ground" {
            switch item.type {
            case "rect":
                let w = item.w ?? 0, h = item.h ?? 0
                let c = cos(item.angle ?? 0), sn = sin(item.angle ?? 0)
                let corners = [(-w / 2, -h / 2), (w / 2, -h / 2),
                               (w / 2, h / 2), (-w / 2, h / 2)].map { local in
                    carFrame(Vec2(x: (item.x ?? 0) + local.0 * c - local.1 * sn,
                                  y: (item.y ?? 0) + local.0 * sn + local.1 * c))
                }
                groundFill(corners,
                           (RGB.hex(item.fill ?? item.color)
                            ?? RGB(r: 0.5, g: 0.5, b: 0.5)).color(0.9))
            case "line":
                guard let pts = item.pts, pts.count > 1 else { continue }
                let color = (RGB.hex(item.color)
                             ?? RGB(r: 0.93, g: 0.94, b: 0.95)).color(0.85)
                for i in 0..<(pts.count - 1)
                where pts[i].count >= 2 && pts[i + 1].count >= 2 {
                    groundLine(carFrame(Vec2(x: pts[i][0], y: pts[i][1])),
                               carFrame(Vec2(x: pts[i + 1][0], y: pts[i + 1][1])),
                               width: item.width ?? 0.12, color)
                }
            case "arrow":
                let c = cos(item.angle ?? 0), sn = sin(item.angle ?? 0)
                let k = (item.len ?? 2.4) / 2.4
                let pts: [(Double, Double)] = [(-1.2, -0.12), (0.35, -0.12),
                                               (0.35, -0.4), (1.2, 0),
                                               (0.35, 0.4), (0.35, 0.12),
                                               (-1.2, 0.12)]
                groundFill(pts.map { local in
                    carFrame(Vec2(x: (item.x ?? 0) + (local.0 * c - local.1 * sn) * k,
                                  y: (item.y ?? 0) + (local.0 * sn + local.1 * c) * k))
                }, Theme.paint.opacity(0.7))
            default:
                break // trees are obstacles; labels stay top-down only
            }
        }

        // Painted bay lines (U open at the aisle end, as top-down).
        for bay in s.scenario.bays {
            let corners = footprint(bay)
            let centre = carFrame(Vec2(x: bay.x, y: bay.y))
            guard centre.d > -6, centre.d < 13, abs(centre.l) < 11 else { continue }
            let color = (RGB.hex(bay.color)
                         ?? RGB(r: 0.95, g: 0.94, b: 0.90)).color(0.85)
            groundLine(corners[0], corners[3], width: 0.12, color)
            groundLine(corners[3], corners[2], width: 0.12, color)
            groundLine(corners[2], corners[1], width: 0.12, color)
        }

        // Target bay: translucent fill + solid border (dashed top-down
        // would shimmer at this size).
        for target in s.targets ?? s.scenario.targets {
            let c = cos(target.angle), sn = sin(target.angle)
            let corners = [(-target.w / 2, -target.h / 2), (target.w / 2, -target.h / 2),
                           (target.w / 2, target.h / 2), (-target.w / 2, target.h / 2)]
                .map { local in
                    carFrame(Vec2(x: target.x + local.0 * c - local.1 * sn,
                                  y: target.y + local.0 * sn + local.1 * c))
                }
            let tint = s.inTarget ? Theme.go : Theme.accent
            groundFill(corners, tint.opacity(s.inTarget ? 0.26 : 0.15))
            for i in corners.indices {
                groundLine(corners[i], corners[(i + 1) % corners.count],
                           width: 0.1, tint.opacity(0.9))
            }
        }

        // MARK: Obstacles (extruded, far to near)

        var drawList: [(obstacle: Obstacle, l: Double, d: Double)] = []
        for obstacle in s.scenario.curbZones + s.scenario.obstacles {
            if obstacle.type == "bound", !s.level.custom { continue }
            let centre = carFrame(Vec2(x: obstacle.x, y: obstacle.y))
            guard centre.d > -3.5, centre.d < 12.5, abs(centre.l) < 11 else { continue }
            drawList.append((obstacle, centre.l, centre.d))
        }
        // Keep the nearest 48, drawn far to near (painter's order).
        drawList.sort { $0.d < $1.d }
        for entry in drawList.prefix(48).reversed() {
            drawObstacle(context: context, entry.obstacle,
                         centreL: entry.l, centreD: entry.d,
                         fill: fill, groundFill: groundFill,
                         footprint: footprint, cam: cam,
                         focal: focal, cx: cx, cy: cy)
        }

        // MARK: Night dimming (guides stay bright on top)

        if s.night {
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .color(Color(red: 0.02, green: 0.05, blue: 0.13)
                             .opacity(0.48)))
            // Reverse-lamp pool punched back in, centre-bottom.
            context.fill(Path(ellipseIn: CGRect(x: cx - width * 0.42,
                                                y: height * 0.30,
                                                width: width * 0.84,
                                                height: height * 0.95)),
                         with: .radialGradient(
                            Gradient(stops: [
                                .init(color: Color(red: 1, green: 0.97, blue: 0.88)
                                    .opacity(0.20), location: 0),
                                .init(color: .white.opacity(0), location: 1)]),
                            center: CGPoint(x: cx, y: height * 0.95),
                            startRadius: 0, endRadius: CGFloat(width * 0.42)))
        }

        // MARK: Dynamic guide lines

        drawGuides(context: context, snapshot: s, carFrame: carFrame,
                   cam: cam, project: project, fill: fill,
                   focal: focal, cx: cx, cy: cy)

        // Own rear bumper hint along the bottom edge.
        let bumper = CGRect(x: width * 0.33, y: height - 13,
                            width: width * 0.34, height: 30)
        context.fill(Path(roundedRect: bumper, cornerRadius: 12),
                     with: .color(Color(red: 0.07, green: 0.08, blue: 0.09)
                         .opacity(0.92)))
        context.fill(Path(roundedRect: CGRect(x: bumper.minX, y: bumper.minY,
                                              width: bumper.width, height: 4),
                          cornerRadius: 2),
                     with: .color(.white.opacity(0.16)))

        // Camera vignette.
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(
                        Gradient(stops: [
                            .init(color: .black.opacity(0), location: 0.55),
                            .init(color: .black.opacity(0.38), location: 1)]),
                        center: CGPoint(x: cx, y: height * 0.52),
                        startRadius: CGFloat(width * 0.30),
                        endRadius: CGFloat(width * 0.74)))
    }

    // MARK: Obstacle extrusion

    private static func height(of o: Obstacle) -> Double {
        switch o.type {
        case "car": return 1.42
        case "wall": return 1.0
        case "hedge": return 0.85
        case "barrier": return 0.8
        case "post": return 0.75
        case "bound": return 0.5
        case "curb": return 0.14
        case "island": return 0.12
        default: return 0.6
        }
    }

    private static func baseColor(of o: Obstacle) -> RGB {
        if let hex = RGB.hex(o.color) { return hex }
        switch o.type {
        case "car": return RGB(r: 0.08, g: 0.40, b: 0.75)
        case "wall", "bound": return RGB(r: 0.48, g: 0.49, b: 0.51)
        case "hedge": return RGB(r: 0.18, g: 0.36, b: 0.15)
        case "barrier": return RGB(r: 0.78, g: 0.15, b: 0.16)
        case "post": return RGB(r: 1.0, g: 0.79, b: 0.16)
        case "curb", "island": return RGB(r: 0.81, g: 0.79, b: 0.75)
        case "tree": return RGB(r: 0.30, g: 0.22, b: 0.15)
        default: return RGB(r: 0.5, g: 0.5, b: 0.5)
        }
    }

    private static func drawObstacle(
        context: GraphicsContext, _ o: Obstacle,
        centreL: Double, centreD: Double,
        fill: ([(l: Double, d: Double, z: Double)], Color) -> Void,
        groundFill: ([(l: Double, d: Double)], Color) -> Void,
        footprint: (Obstacle) -> [(l: Double, d: Double)],
        cam: (Double, Double, Double) -> CamPoint,
        focal: Double, cx: Double, cy: Double
    ) {
        if o.type == "cone" {
            drawCone(context: context, o, centreL: centreL, centreD: centreD,
                     cam: cam, focal: focal, cx: cx, cy: cy)
            return
        }
        if o.type == "tree" {
            drawTree(context: context, centreL: centreL, centreD: centreD,
                     fill: fill, groundFill: groundFill, cam: cam,
                     focal: focal, cx: cx, cy: cy)
            return
        }

        let corners = footprint(o)
        let h = height(of: o)
        let base = baseColor(of: o)
        // Contact shadow, offset away from the camera-left light.
        groundFill(corners.map { (l: $0.l - 0.14, d: $0.d + 0.10) },
                   .black.opacity(0.28))

        // Side faces, far edge first; faces turned away are culled by
        // testing the outward normal against the camera position.
        var faces: [(depth: Double, a: (l: Double, d: Double),
                     b: (l: Double, d: Double), nl: Double, nd: Double)] = []
        for i in corners.indices {
            let a = corners[i]
            let b = corners[(i + 1) % corners.count]
            let ex = b.l - a.l, ey = b.d - a.d
            let length = max(0.001, hypot(ex, ey))
            // Footprint order is CCW in the (l, d) plane, so the
            // outward normal is right of the edge direction.
            let nl = ey / length, nd = -ex / length
            let midL = (a.l + b.l) / 2, midD = (a.d + b.d) / 2
            guard nl * -midL + nd * -midD > 0.01 else { continue }
            faces.append((min(a.d, b.d), a, b, nl, nd))
        }
        faces.sort { $0.depth > $1.depth }
        for face in faces {
            let shade = 0.52 + 0.30 * abs(face.nd) + 0.18 * max(0, -face.nl)
            let a = face.a, b = face.b
            if o.type == "barrier" {
                // White board with red bands along its length.
                fill([(a.l, a.d, 0), (b.l, b.d, 0), (b.l, b.d, h), (a.l, a.d, h)],
                     RGB(r: 0.94, g: 0.94, b: 0.94).color(shade))
                let bands = max(2, Int(hypot(b.l - a.l, b.d - a.d) / 0.28))
                for band in stride(from: 0, to: bands, by: 2) {
                    let t0 = Double(band) / Double(bands)
                    let t1 = Double(band + 1) / Double(bands)
                    let p0 = (l: a.l + (b.l - a.l) * t0, d: a.d + (b.d - a.d) * t0)
                    let p1 = (l: a.l + (b.l - a.l) * t1, d: a.d + (b.d - a.d) * t1)
                    fill([(p0.l, p0.d, 0), (p1.l, p1.d, 0),
                          (p1.l, p1.d, h), (p0.l, p0.d, h)],
                         base.color(shade))
                }
                continue
            }
            fill([(a.l, a.d, 0), (b.l, b.d, 0), (b.l, b.d, h), (a.l, a.d, h)],
                 base.color(shade))
            if o.type == "car" {
                // Glass band around the cabin; red tail strip on the
                // face pointing back at the camera.
                fill([(a.l, a.d, h * 0.60), (b.l, b.d, h * 0.60),
                      (b.l, b.d, h * 0.86), (a.l, a.d, h * 0.86)],
                     Color(red: 0.07, green: 0.09, blue: 0.13).opacity(0.95))
                if face.nd < -0.7 {
                    fill([(a.l, a.d, h * 0.44), (b.l, b.d, h * 0.44),
                          (b.l, b.d, h * 0.56), (a.l, a.d, h * 0.56)],
                         Color(red: 0.78, green: 0.16, blue: 0.16))
                }
            }
        }
        // Top face, then details that sit on it.
        fill(corners.map { (l: $0.l, d: $0.d, z: h) }, base.color(1.10))
        if o.type == "car" {
            // Roof / glass inset, shrunk toward the footprint centre.
            let inset = corners.map {
                (l: centreL + ($0.l - centreL) * 0.72,
                 d: centreD + ($0.d - centreD) * 0.55, z: h + 0.01)
            }
            fill(inset, Color(red: 0.09, green: 0.12, blue: 0.17).opacity(0.95))
        } else if o.type == "island" {
            let inset = corners.map {
                (l: centreL + ($0.l - centreL) * 0.82,
                 d: centreD + ($0.d - centreD) * 0.82, z: h + 0.01)
            }
            fill(inset, RGB(r: 0.37, g: 0.54, b: 0.26).color())
        }
    }

    private static func drawCone(
        context: GraphicsContext, _ o: Obstacle,
        centreL: Double, centreD: Double,
        cam: (Double, Double, Double) -> CamPoint,
        focal: Double, cx: Double, cy: Double
    ) {
        // Screen-space cone at the projected base (preview-tuned):
        // a true extrusion of the 0.5 m footprint reads as a box.
        let depth = cam(centreL, centreD, 0).z
        guard depth >= minDepth else { return }
        let base = CGPoint(x: cx + focal * centreL / depth,
                           y: cy - focal * cam(centreL, centreD, 0).y / depth)
        let scale = focal / depth // points per metre at this depth
        let hw = 0.17 * scale
        let h = 0.62 * scale
        context.fill(Path(ellipseIn: CGRect(x: base.x - hw * 1.5,
                                            y: base.y - h * 0.10,
                                            width: hw * 3, height: h * 0.2)),
                     with: .color(.black.opacity(0.30)))
        var body = Path()
        body.move(to: CGPoint(x: base.x - hw, y: base.y))
        body.addLine(to: CGPoint(x: base.x + hw, y: base.y))
        body.addLine(to: CGPoint(x: base.x, y: base.y - h))
        body.closeSubpath()
        context.fill(body, with: .color(baseColor(of: o).color()))
        var band = Path()
        let y0 = base.y - h * 0.38, y1 = base.y - h * 0.58
        let w0 = hw * 0.62, w1 = hw * 0.42
        band.move(to: CGPoint(x: base.x - w0, y: y0))
        band.addLine(to: CGPoint(x: base.x + w0, y: y0))
        band.addLine(to: CGPoint(x: base.x + w1, y: y1))
        band.addLine(to: CGPoint(x: base.x - w1, y: y1))
        band.closeSubpath()
        context.fill(band, with: .color(Color(red: 0.96, green: 0.96,
                                             blue: 0.96)))
    }

    private static func drawTree(
        context: GraphicsContext, centreL: Double, centreD: Double,
        fill: ([(l: Double, d: Double, z: Double)], Color) -> Void,
        groundFill: ([(l: Double, d: Double)], Color) -> Void,
        cam: (Double, Double, Double) -> CamPoint,
        focal: Double, cx: Double, cy: Double
    ) {
        // Trunk as a slim extrusion, canopy as a billboard circle.
        let trunk: [(l: Double, d: Double)] = [
            (centreL - 0.16, centreD - 0.16), (centreL + 0.16, centreD - 0.16),
            (centreL + 0.16, centreD + 0.16), (centreL - 0.16, centreD + 0.16)]
        groundFill(trunk.map { (l: $0.l - 0.3, d: $0.d + 0.2) },
                   .black.opacity(0.25))
        for i in trunk.indices {
            let a = trunk[i]
            let b = trunk[(i + 1) % trunk.count]
            fill([(a.l, a.d, 0), (b.l, b.d, 0), (b.l, b.d, 1.7), (a.l, a.d, 1.7)],
                 RGB(r: 0.30, g: 0.22, b: 0.15).color(0.75))
        }
        let depth = cam(centreL, centreD, 2.1).z
        guard depth >= minDepth else { return }
        let centre = CGPoint(x: cx + focal * centreL / depth,
                             y: cy - focal * cam(centreL, centreD, 2.1).y / depth)
        let r = focal * 1.05 / depth
        context.fill(Path(ellipseIn: CGRect(x: centre.x - r,
                                            y: centre.y - r * 0.88,
                                            width: r * 2, height: r * 1.76)),
                     with: .color(RGB(r: 0.18, g: 0.36, b: 0.15).color()))
        context.fill(Path(ellipseIn: CGRect(x: centre.x - r * 0.62,
                                            y: centre.y - r * 0.78,
                                            width: r * 1.1, height: r * 0.95)),
                     with: .color(RGB(r: 0.25, g: 0.48, b: 0.20).color()))
        context.fill(Path(ellipseIn: CGRect(x: centre.x - r * 0.45,
                                            y: centre.y - r * 0.72,
                                            width: r * 0.55, height: r * 0.45)),
                     with: .color(RGB(r: 0.63, g: 0.82, b: 0.47)
                         .color(alpha: 0.35)))
    }

    // MARK: Guide lines

    private static func drawGuides(
        context: GraphicsContext, snapshot s: SceneSnapshot,
        carFrame: (Vec2) -> (l: Double, d: Double),
        cam: (Double, Double, Double) -> CamPoint,
        project: ([CamPoint]) -> [CGPoint],
        fill: ([(l: Double, d: Double, z: Double)], Color) -> Void,
        focal: Double, cx: Double, cy: Double
    ) {
        // Rear-corner trajectories: advance the rear axle backwards at
        // the current steer angle with the shared bicycle model.
        let vehicle = s.vehicle
        var pose = Kinematics.centerToRear(x: s.carCentre.x, y: s.carCentre.y,
                                           angle: s.carAngle, vehicle: vehicle)
        let step = 0.12
        var left: [(l: Double, d: Double)] = []
        var right: [(l: Double, d: Double)] = []
        for _ in 0...28 {
            let centre = Kinematics.bodyCenter(pose, vehicle: vehicle)
            let ux = cos(pose.theta), uy = sin(pose.theta)
            let rx = -uy, ry = ux
            let rearX = centre.x - ux * vehicle.length / 2
            let rearY = centre.y - uy * vehicle.length / 2
            left.append(carFrame(Vec2(x: rearX - rx * vehicle.width / 2,
                                      y: rearY - ry * vehicle.width / 2)))
            right.append(carFrame(Vec2(x: rearX + rx * vehicle.width / 2,
                                       y: rearY + ry * vehicle.width / 2)))
            pose = Kinematics.advance(pose, ds: -step, delta: s.steer,
                                      vehicle: vehicle)
        }

        // Faint fill between the guides.
        let fillPoints = (left + right.reversed())
            .map { (l: $0.l, d: $0.d, z: 0.01) }
        fill(fillPoints, .white.opacity(0.05))

        func guideColor(travelled: Double) -> Color {
            if travelled <= 0.7 { return Color(red: 0.96, green: 0.26, blue: 0.21) }
            if travelled <= 1.7 { return Color(red: 1.0, green: 0.76, blue: 0.03) }
            return Color(red: 0.30, green: 0.80, blue: 0.36)
        }
        func strokeSegment(_ a: (l: Double, d: Double),
                           _ b: (l: Double, d: Double),
                           travelled: Double) {
            let screen = project([cam(a.l, a.d, 0.01), cam(b.l, b.d, 0.01)])
            guard screen.count == 2 else { return }
            var path = Path()
            path.move(to: screen[0])
            path.addLine(to: screen[1])
            let depth = max(minDepth, cam(b.l, b.d, 0.01).z)
            let lineWidth = max(2.2, min(6.0, 0.05 * focal / depth))
            if s.night {
                context.stroke(path,
                               with: .color(guideColor(travelled: travelled)
                                   .opacity(0.28)),
                               style: StrokeStyle(lineWidth: CGFloat(lineWidth * 2.4),
                                                  lineCap: .round))
            }
            context.stroke(path,
                           with: .color(guideColor(travelled: travelled)
                               .opacity(0.95)),
                           style: StrokeStyle(lineWidth: CGFloat(lineWidth),
                                              lineCap: .round))
        }
        for points in [left, right] {
            for i in 0..<(points.count - 1) {
                strokeSegment(points[i], points[i + 1],
                              travelled: Double(i + 1) * step)
            }
        }
        // Distance bars across the guides at 0.7 / 1.7 / 3.1 m.
        for index in [6, 14, 26] where index < left.count {
            strokeSegment(left[index], right[index],
                          travelled: Double(index) * step)
        }
    }

    private static func hash(_ x: Double, _ y: Double) -> Double {
        let v = sin(x * 12.9898 + y * 78.233) * 43758.5453
        return v - floor(v)
    }
}
