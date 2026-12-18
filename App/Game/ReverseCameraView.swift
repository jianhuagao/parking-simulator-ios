import SwiftUI

// Reverse camera: a centre-console style window that slides in at the
// top of the screen while reversing. The picture is a perspective
// projection of the same SceneSnapshot the top-down renderer uses —
// ground paint, bays, targets and obstacles behind the car are mapped
// through a virtual camera just inside the rear bumper (height
// 1.22 m, 0.35 m ahead of the bumper face, pitched down 40 degrees,
// ~90 degree horizontal FOV, mirrored like a real rear camera so the
// car's left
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
//
// The same perspective renderer also drives the left/right side
// mirrors (SideMirrorsView below): the virtual camera is a parameter
// (position in the car frame, height, yaw, pitch, focal length), so
// the reverse camera keeps its calibrated setup while each mirror
// gets a camera at the real mirror position looking rearward and
// slightly outward, mirrored like real glass, with the car's own
// flank as the side-distance reference and no guide lines.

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
            // Console-screen bezel: bright rim + inner hairline + a
            // faint top sheen, like glass over an LCD.
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(Color.black.opacity(0.55), lineWidth: 1)
                .padding(1)
            LinearGradient(colors: [.white.opacity(0.10), .clear],
                           startPoint: .top, endPoint: .center)
                .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}

// MARK: - Side mirrors

/// Left/right rear-view mirror windows pinned to the screen edges.
/// Portrait sits mid-edge (below the reverse-camera window and the
/// exam bar, above the driving controls); landscape sits on both
/// sides clear of the centred reverse camera. Leaf view like
/// ReverseCameraView; never takes touches.
struct SideMirrorsView: View {
    var session: GameSession
    var appState: AppState
    var landscape: Bool
    var size: CGSize
    var insets: EdgeInsets

    var body: some View {
        _ = session.frame // redraw every tick: car moves
        return ZStack {
            if appState.sideMirrorsEnabled, !session.paused, !session.finished {
                mirror(side: -1)
                    .position(x: insets.leading + margin + mirrorSize.width / 2,
                              y: centreY)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                mirror(side: 1)
                    .position(x: size.width - insets.trailing - margin
                                  - mirrorSize.width / 2,
                              y: centreY)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var margin: CGFloat { landscape ? 14 : 10 }
    private var centreY: CGFloat {
        // +16pt: the mirror tops used to kiss the reverse-camera
        // window's lower corners; a small drop clears it without
        // reaching the bottom controls in either orientation.
        size.height * (landscape ? 0.44 : 0.40) + 16
    }
    private var mirrorSize: CGSize {
        let width = landscape ? min(150, size.width * 0.185)
                              : min(112, size.width * 0.29)
        return CGSize(width: width, height: width * 0.72)
    }

    private func mirror(side: Double) -> some View {
        var snapshot = session.snapshot(sensorsEnabled: appState.sensorsEnabled)
        snapshot.night = appState.nightModeEnabled
        let camera = ReverseCameraRenderer.VirtualCamera.mirror(
            side: side, vehicle: snapshot.vehicle)
        return Canvas { context, canvasSize in
            ReverseCameraRenderer.draw(context: context, size: canvasSize,
                                       snapshot: snapshot, camera: camera)
        }
        .frame(width: mirrorSize.width, height: mirrorSize.height)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .padding(5)
        .background(
            // Mirror housing: dark shell with a soft top sheen.
            LinearGradient(colors: [Color(red: 0.16, green: 0.17, blue: 0.19),
                                    Color(red: 0.05, green: 0.05, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            RoundedRectangle(cornerRadius: 13)
                .strokeBorder(Color.black.opacity(0.6), lineWidth: 1)
                .padding(5)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
    }
}

// MARK: - Perspective renderer

enum ReverseCameraRenderer {
    /// A virtual camera in the car frame. Coordinates follow the
    /// renderer: `l` lateral (car's right +), `d` metres behind the
    /// rear bumper face (so the car body spans d = -length...0).
    /// `yaw` rotates the look direction from straight rearward
    /// toward the car's right; screen x keeps the mirrored
    /// convention (car's right stays screen-right for the reverse
    /// camera, own flank on the inner edge for the mirrors).
    struct VirtualCamera {
        var camL: Double
        var camD: Double
        var height: Double
        var yaw: Double // radians from rearward, + toward car right
        var pitch: Double // radians down from horizontal
        var focalScale: Double // focal length as a multiple of width
        var cyFraction: Double
        var minDepth: Double
        var kind: Kind

        enum Kind {
            case reverse
            case mirror(side: Double) // -1 left, +1 right
        }

        /// Calibrated reverse camera: just inside the bumper face
        /// (like a real camera above the plate, bumper protruding
        /// behind it), height 1.22 m, pitch 40°, focal 0.50*width
        /// (~90° horizontal / ~59° vertical FOV). Pitch, focal and
        /// cy were solved together from three anchors, following
        /// the FMVSS 111 rear-visibility zone (must cover ground
        /// out to 6.1 m behind the bumper): the bottom edge is
        /// ground ~0.14 m behind the bumper, the bumper's top edge
        /// crosses at ~86% of the height (visual contact is
        /// contact), and the top edge reaches ground ~7.5 m behind
        /// — a bit past the 6.1 m standard row without wasting
        /// half the picture on far yard (the previous 95° setup
        /// reached ~15 m). The 0.7/1.7/3.1 m guide bars sit at
        /// 67%/39%/20% of the height.
        static let reverse = VirtualCamera(
            camL: 0, camD: -0.35, height: 1.22, yaw: 0,
            pitch: 40.0 * Double.pi / 180, focalScale: 0.50,
            cyFraction: 0.53, minDepth: 0.10, kind: .reverse)

        /// Large-vehicle rear camera: mounted high on the bus/truck
        /// rear (~2.4 m), pitch 45.5°, focal 0.486*width (~92° /
        /// ~61° FOV), solved from the same three anchors scaled
        /// up: bottom edge ~0.25 m behind, rear-face top edge at
        /// ~90% of the height, top edge reaching ground ~8.5 m
        /// behind. The 1.0/2.6/5.0 m guide bars sit at
        /// 73%/41%/17% of the height.
        static func reverse(vehicle: Vehicle) -> VirtualCamera {
            guard vehicle.vehicleClass == .large else { return .reverse }
            return VirtualCamera(
                camL: 0, camD: -0.35, height: 2.4, yaw: 0,
                pitch: 45.5 * Double.pi / 180, focalScale: 0.486,
                cyFraction: 0.50, minDepth: 0.10, kind: .reverse)
        }

        /// Side mirror at the real mirror position: just outside the
        /// body at A-pillar height (~1.12 m), slightly behind the
        /// front axle, looking rearward and 16° outward, pitched
        /// down 24° so the rear wheel and the bay lines beside it
        /// sit mid-picture. Focal 0.85*width (~61° horizontal FOV,
        /// close to a real mirror's field).
        static func mirror(side: Double, vehicle: Vehicle) -> VirtualCamera {
            let frontAxleAhead = vehicle.wheelbase - vehicle.centerOffset
            let mirrorAhead = frontAxleAhead - 0.55 // behind front axle
            let large = vehicle.vehicleClass == .large
            return VirtualCamera(
                camL: side * (vehicle.width / 2 + (large ? 0.28 : 0.17)),
                camD: -(vehicle.length / 2 + mirrorAhead),
                // Bus/truck mirrors sit high (~2.6 m) on arms; steeper
                // pitch keeps the rear wheel in the glass.
                height: large ? 2.6 : 1.12,
                yaw: side * (large ? 13.0 : 16.0) * Double.pi / 180,
                pitch: (large ? 30.0 : 24.0) * Double.pi / 180,
                focalScale: large ? 0.95 : 0.85,
                cyFraction: 0.50, minDepth: 0.10,
                kind: .mirror(side: side))
        }

        var isReverse: Bool {
            if case .reverse = kind { return true }
            return false
        }
    }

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
        draw(context: context, size: size, snapshot: s,
             camera: .reverse(vehicle: s.vehicle))
    }

    static func draw(context: GraphicsContext, size: CGSize,
                     snapshot s: SceneSnapshot, camera: VirtualCamera) {
        let width = Double(size.width), height = Double(size.height)
        guard width > 40, height > 40 else { return }
        let focal = width * camera.focalScale
        let cx = width / 2, cy = height * camera.cyFraction
        let cosP = cos(camera.pitch), sinP = sin(camera.pitch)
        let cosY = cos(camera.yaw), sinY = sin(camera.yaw)
        let minDepth = camera.minDepth

        // Car frame: heading u, car's right r; (l, d) is measured
        // from the rear bumper centre, d behind the bumper face.
        // Articulated reverse camera sits on the trailer tail: the
        // frame follows the trailer, not the tractor.
        let onTrailer = camera.isReverse && s.trailerCentre != nil
        let theta = onTrailer ? s.trailerAngle : s.carAngle
        let frameCentre = onTrailer ? s.trailerCentre! : s.carCentre
        let frameLength = onTrailer
            ? (s.vehicle.trailer?.spriteLength ?? s.vehicle.length)
            : s.vehicle.length
        let ux = cos(theta), uy = sin(theta)
        let rx = -uy, ry = ux
        let bumperX = frameCentre.x - ux * frameLength / 2
        let bumperY = frameCentre.y - uy * frameLength / 2
        // Camera world position (for world-fixed ground detail).
        let camX = bumperX + rx * camera.camL - ux * camera.camD
        let camY = bumperY + ry * camera.camL - uy * camera.camD

        /// World point -> (lateral, metres behind bumper).
        func carFrame(_ p: Vec2) -> (l: Double, d: Double) {
            let dx = p.x - bumperX, dy = p.y - bumperY
            return (dx * rx + dy * ry, -(dx * ux + dy * uy))
        }
        /// (lateral, behind bumper) -> (screen lateral, horizontal
        /// depth) relative to the camera, yaw applied.
        func depthLat(_ l: Double, _ d: Double) -> (lat: Double, depth: Double) {
            let dl = l - camera.camL, dd = d - camera.camD
            return (dl * cosY - dd * sinY, dl * sinY + dd * cosY)
        }
        /// (lateral, behind bumper, height) -> camera space.
        func cam(_ l: Double, _ d: Double, _ z: Double) -> CamPoint {
            let (lat, depth) = depthLat(l, d)
            return CamPoint(x: lat,
                            y: depth * sinP + (z - camera.height) * cosP,
                            z: depth * cosP + (camera.height - z) * sinP)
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
        let horizonY = cy - focal * tan(camera.pitch)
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
        // Reverse-lamp pool of light on the ground behind the car
        // (reverse camera only; mirrors get no lamp pool).
        if camera.isReverse {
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
        }
        // World-fixed aggregate speckle: gives the ground motion parallax.
        let step = 0.55
        var speckles = Path()
        var gy = (camY / step).rounded(.down) * step - 16
        while gy < camY + 16 {
            var gx = (camX / step).rounded(.down) * step - 16
            while gx < camX + 16 {
                let h = hash(gx, gy)
                if h > 0.4 {
                    let point = carFrame(Vec2(x: gx + h * step * 0.6,
                                              y: gy + (1 - h) * step * 0.6))
                    let rel = depthLat(point.l, point.d)
                    if rel.depth > 0.25, rel.depth < 16, abs(rel.lat) < 13 {
                        let depth = cam(point.l, point.d, 0).z
                        let r = max(0.6, 1.5 / depth * width / 340)
                        let sx = cx + focal * rel.lat / depth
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
        // Darker aggregate flecks mixed in (two-tone asphalt).
        var darkSpeckles = Path()
        gy = (camY / step).rounded(.down) * step - 16
        while gy < camY + 16 {
            var gx = (camX / step).rounded(.down) * step - 16
            while gx < camX + 16 {
                let h = hash(gx * 1.7 + 3.1, gy * 1.7)
                if h > 0.55 {
                    let point = carFrame(Vec2(x: gx + (1 - h) * step * 0.6,
                                              y: gy + h * step * 0.6))
                    let rel = depthLat(point.l, point.d)
                    if rel.depth > 0.25, rel.depth < 16, abs(rel.lat) < 13 {
                        let depth = cam(point.l, point.d, 0).z
                        let r = max(0.6, 1.5 / depth * width / 340)
                        let sx = cx + focal * rel.lat / depth
                        let sy = cy - focal * cam(point.l, point.d, 0).y / depth
                        darkSpeckles.addEllipse(
                            in: CGRect(x: sx - r, y: sy - r * 0.6,
                                       width: r * 2, height: r * 1.2))
                    }
                }
                gx += step
            }
            gy += step
        }
        context.fill(darkSpeckles, with: .color(.black.opacity(0.10)))
        // Concrete expansion joints every 3 m (world-fixed): strong
        // motion parallax and a real sense of metres passing.
        let joint = 3.0
        var jx = (camX / joint).rounded(.down) * joint - 18
        while jx < camX + 18 {
            let a = carFrame(Vec2(x: jx, y: camY - 18))
            let bpt = carFrame(Vec2(x: jx, y: camY + 18))
            groundLine(a, bpt, width: 0.035, .black.opacity(0.16))
            jx += joint
        }
        var jy = (camY / joint).rounded(.down) * joint - 18
        while jy < camY + 18 {
            let a = carFrame(Vec2(x: camX - 18, y: jy))
            let bpt = carFrame(Vec2(x: camX + 18, y: jy))
            groundLine(a, bpt, width: 0.035, .black.opacity(0.16))
            jy += joint
        }

        // MARK: Ground paint (scenery, bays, target, curbs)

        for item in s.level.scenery ?? [] where (item.layer ?? "ground") == "ground" {
            // Cheap cull: scenery centred far behind/ahead never shows.
            if let ix = item.x, let iy = item.y {
                let c = carFrame(Vec2(x: ix, y: iy))
                let rel = depthLat(c.l, c.d)
                if rel.depth < -8 || rel.depth > 20 || abs(rel.lat) > 18 { continue }
            }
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
            let rel = depthLat(centre.l, centre.d)
            guard rel.depth > -6, rel.depth < 19, abs(rel.lat) < 16 else { continue }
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

        var drawList: [(obstacle: Obstacle, l: Double, d: Double,
                        lat: Double, depth: Double)] = []
        for obstacle in s.scenario.curbZones + s.scenario.obstacles {
            if obstacle.type == "bound", !s.level.custom { continue }
            let centre = carFrame(Vec2(x: obstacle.x, y: obstacle.y))
            let rel = depthLat(centre.l, centre.d)
            guard rel.depth > -3.5, rel.depth < 18, abs(rel.lat) < 16 else { continue }
            drawList.append((obstacle, centre.l, centre.d, rel.lat, rel.depth))
        }
        // All in-range obstacles, far to near (painter's order).
        drawList.sort { $0.depth < $1.depth }
        for entry in drawList.reversed() {
            drawObstacle(context: context, entry.obstacle,
                         centreL: entry.l, centreD: entry.d,
                         centreLat: entry.lat,
                         camL: camera.camL, camD: camera.camD,
                         minDepth: minDepth,
                         fill: fill, groundFill: groundFill,
                         footprint: footprint, cam: cam,
                         focal: focal, cx: cx, cy: cy)
        }

        // Own flank in the mirrors: the body side plane as the
        // side-distance reference, drawn over the scene like the
        // real flank occludes what's beside the car.
        if case .mirror(let side) = camera.kind {
            drawOwnFlank(side: side, snapshot: s, fill: fill,
                         carFrame: carFrame)
        }

        // MARK: Night dimming (guides stay bright on top)

        if s.night {
            if camera.isReverse {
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
            } else {
                // Mirrors at night: no lamp of their own, so darkness
                // deepens with distance like the main view — the top
                // of the glass (far behind) is near-black, the near
                // ground and flank at the bottom stay faintly readable.
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: Color(red: 0.01, green: 0.02,
                                                       blue: 0.05)
                                        .opacity(0.92), location: 0),
                                    .init(color: Color(red: 0.01, green: 0.03,
                                                       blue: 0.08)
                                        .opacity(0.62), location: 0.55),
                                    .init(color: Color(red: 0.02, green: 0.05,
                                                       blue: 0.13)
                                        .opacity(0.34), location: 1)]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: 0, y: size.height)))
            }
        }

        // MARK: Dynamic guide lines (reverse camera only; the
        // mirrors stay guide-free like real glass)

        if camera.isReverse {
        drawGuides(context: context, snapshot: s, carFrame: carFrame,
                   cam: cam, project: project, fill: fill,
                   focal: focal, cx: cx, cy: cy, minDepth: minDepth)

        // Own rear bumper, projected for real: the bumper face
        // (d = 0, full car width, up to 0.6 m) drawn through the same
        // camera, so an obstacle visually touching its top edge is
        // physically touching the car. Drawn after guides/obstacles,
        // it occludes their bases exactly like the real bumper does.
        let halfW = s.vehicle.judgedWidth / 2
        // Bus/truck rear faces are tall: drawing the face to 1.4 m
        // keeps its top edge in frame (~90% height) as the contact
        // reference; cars keep the 0.6 m bumper.
        let bumperTop = s.vehicle.vehicleClass == .large ? 1.4 : 0.6
        fill([(-halfW, 0, 0), (halfW, 0, 0),
              (halfW, 0, bumperTop), (-halfW, 0, bumperTop)],
             Color(red: 0.07, green: 0.08, blue: 0.09).opacity(0.96))
        fill([(-halfW, 0, bumperTop - 0.05), (halfW, 0, bumperTop - 0.05),
              (halfW, 0, bumperTop), (-halfW, 0, bumperTop)],
             .white.opacity(0.16))

        // Extreme close-up wash: something within 0.15 m behind the
        // bumper floods the lower picture red instead of clipping
        // through the camera.
        if s.showSensors, s.sensors.count >= 6,
           let nearest = s.sensors[3..<6].compactMap({ $0 }).min(),
           nearest < 0.15 {
            let strength = 0.10 + 0.22 * (1 - nearest / 0.15)
            context.fill(Path(CGRect(x: 0, y: height * 0.45,
                                     width: width, height: height * 0.55)),
                         with: .linearGradient(
                            Gradient(colors: [
                                Color(red: 0.96, green: 0.26, blue: 0.21)
                                    .opacity(0),
                                Color(red: 0.96, green: 0.26, blue: 0.21)
                                    .opacity(strength)]),
                            startPoint: CGPoint(x: 0, y: height * 0.45),
                            endPoint: CGPoint(x: 0, y: height)))
        }

        // Rear-sensor proximity strip: three segments mirroring the
        // rear L/C/R sensors, coloured like the top-down arcs.
        if s.showSensors, s.sensors.count >= 6 {
            let stripW = width * 0.34
            let segW = stripW / 3
            for i in 0..<3 {
                let rect = CGRect(x: cx - stripW / 2 + Double(i) * segW + 1.5,
                                  y: height - 24, width: segW - 3, height: 5)
                let color: Color
                if let d = s.sensors[3 + i],
                   d < (s.vehicle.vehicleClass == .large ? 2.5 : 1.5) {
                    color = d < 0.3 ? Color(red: 0.96, green: 0.26, blue: 0.21)
                        : d < 0.6 ? Color(red: 1.0, green: 0.60, blue: 0.0)
                        : d < 1.0 ? Color(red: 1.0, green: 0.92, blue: 0.23)
                        : Color(red: 0.55, green: 0.76, blue: 0.29)
                } else {
                    color = .white.opacity(0.18)
                }
                context.fill(Path(roundedRect: rect, cornerRadius: 2.5),
                             with: .color(color.opacity(0.95)))
            }
        }
        } // reverse-camera-only overlays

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
        case "car": return o.width >= 6 ? 3.2 : 1.42
        case "container": return 2.6
        case "platform": return 1.1
        case "shutter": return 3.4
        case "shelf": return 3.0
        case "tank": return 3.2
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
        centreL: Double, centreD: Double, centreLat: Double,
        camL: Double, camD: Double, minDepth: Double,
        fill: ([(l: Double, d: Double, z: Double)], Color) -> Void,
        groundFill: ([(l: Double, d: Double)], Color) -> Void,
        footprint: (Obstacle) -> [(l: Double, d: Double)],
        cam: (Double, Double, Double) -> CamPoint,
        focal: Double, cx: Double, cy: Double
    ) {
        if o.type == "cone" {
            drawCone(context: context, o, centreL: centreL, centreD: centreD,
                     centreLat: centreLat, minDepth: minDepth,
                     cam: cam, focal: focal, cx: cx, cy: cy)
            return
        }
        if o.type == "tree" {
            drawTree(context: context, centreL: centreL, centreD: centreD,
                     centreLat: centreLat, minDepth: minDepth,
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
            guard nl * (camL - midL) + nd * (camD - midD) > 0.01 else { continue }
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
            if o.type == "wall" || o.type == "bound" {
                // Panel seams + a lighter coping strip along the top.
                let edgeLen = hypot(b.l - a.l, b.d - a.d)
                let seams = max(1, Int(edgeLen / 1.6))
                for seam in 1..<seams {
                    let t = Double(seam) / Double(seams)
                    let px = a.l + (b.l - a.l) * t
                    let py = a.d + (b.d - a.d) * t
                    fill([(px, py, 0), (px, py, h),
                          (px + 0.03, py, h), (px + 0.03, py, 0)],
                         .black.opacity(0.18))
                }
                fill([(a.l, a.d, h * 0.92), (b.l, b.d, h * 0.92),
                      (b.l, b.d, h), (a.l, a.d, h)],
                     base.color(shade * 1.35))
            }
            if o.type == "post" {
                // Black hazard bands.
                for band in 0..<2 {
                    let z0 = h * (0.22 + Double(band) * 0.42)
                    fill([(a.l, a.d, z0), (b.l, b.d, z0),
                          (b.l, b.d, z0 + h * 0.20), (a.l, a.d, z0 + h * 0.20)],
                         Color(red: 0.10, green: 0.10, blue: 0.10))
                }
            }
            if o.type == "car" {
                // Dark lower skirt / wheel-arch shadow line.
                fill([(a.l, a.d, 0), (b.l, b.d, 0),
                      (b.l, b.d, h * 0.20), (a.l, a.d, h * 0.20)],
                     .black.opacity(0.35))
                // Glass band around the cabin; red tail strip on the
                // face pointing back at the camera.
                fill([(a.l, a.d, h * 0.60), (b.l, b.d, h * 0.60),
                      (b.l, b.d, h * 0.86), (a.l, a.d, h * 0.86)],
                     Color(red: 0.07, green: 0.09, blue: 0.13).opacity(0.95))
                if face.nd < -0.7 {
                    // Tail-light strip + number-plate hint on the
                    // face pointing back at the camera.
                    fill([(a.l, a.d, h * 0.44), (b.l, b.d, h * 0.44),
                          (b.l, b.d, h * 0.56), (a.l, a.d, h * 0.56)],
                         Color(red: 0.78, green: 0.16, blue: 0.16))
                    let midL = (a.l + b.l) / 2, midD = (a.d + b.d) / 2
                    let plateW = 0.22
                    let ex = b.l - a.l, ey = b.d - a.d
                    let el = max(0.001, hypot(ex, ey))
                    let ux2 = ex / el, uy2 = ey / el
                    fill([(midL - ux2 * plateW, midD - uy2 * plateW, h * 0.30),
                          (midL + ux2 * plateW, midD + uy2 * plateW, h * 0.30),
                          (midL + ux2 * plateW, midD + uy2 * plateW, h * 0.42),
                          (midL - ux2 * plateW, midD - uy2 * plateW, h * 0.42)],
                         Color(red: 0.92, green: 0.93, blue: 0.94).opacity(0.9))
                }
                if face.nd > 0.7 {
                    // Headlights on the far-facing end.
                    fill([(a.l, a.d, h * 0.42), (b.l, b.d, h * 0.42),
                          (b.l, b.d, h * 0.54), (a.l, a.d, h * 0.54)],
                         Color(red: 1, green: 0.95, blue: 0.80).opacity(0.9))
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
            // Wheels: dark blocks at the footprint corners, drawn
            // last so they read against body and ground alike.
            for corner in corners {
                let wl = centreL + (corner.l - centreL) * 0.86
                let wd = centreD + (corner.d - centreD) * 0.86
                let half = 0.16
                fill([(wl - half, wd - half, 0), (wl + half, wd - half, 0),
                      (wl + half, wd + half, 0), (wl - half, wd + half, 0)],
                     .black.opacity(0.45))
                fill([(wl - half, wd - half, 0.34), (wl + half, wd - half, 0.34),
                      (wl + half, wd + half, 0.34), (wl - half, wd + half, 0.34)],
                     Color(red: 0.08, green: 0.08, blue: 0.09))
            }
        } else if o.type == "hedge" {
            // Foliage blobs on top so it does not read as a green box.
            for i in 0..<5 {
                let t = Double(i) / 4
                let bl = corners[0].l + (corners[2].l - corners[0].l) * t
                let bd = corners[0].d + (corners[2].d - corners[0].d) * t
                let depth = cam(bl, bd, h).z
                guard depth >= minDepth else { continue }
                let blobCam = cam(bl, bd, h)
                let centre = CGPoint(x: cx + focal * blobCam.x / depth,
                                     y: cy - focal * blobCam.y / depth)
                let r = focal * 0.42 / depth
                context.fill(Path(ellipseIn: CGRect(
                    x: centre.x - r, y: centre.y - r * 0.8,
                    width: r * 2, height: r * 1.6)),
                    with: .color(RGB(r: 0.23, g: 0.44, b: 0.19).color()))
            }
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
        centreL: Double, centreD: Double, centreLat: Double,
        minDepth: Double,
        cam: (Double, Double, Double) -> CamPoint,
        focal: Double, cx: Double, cy: Double
    ) {
        // Screen-space cone at the projected base (preview-tuned):
        // a true extrusion of the 0.5 m footprint reads as a box.
        let depth = cam(centreL, centreD, 0).z
        guard depth >= minDepth else { return }
        let base = CGPoint(x: cx + focal * centreLat / depth,
                           y: cy - focal * cam(centreL, centreD, 0).y / depth)
        let scale = focal / depth // points per metre at this depth
        let hw = 0.17 * scale
        let h = 0.62 * scale
        context.fill(Path(ellipseIn: CGRect(x: base.x - hw * 1.5,
                                            y: base.y - h * 0.10,
                                            width: hw * 3, height: h * 0.2)),
                     with: .color(.black.opacity(0.30)))
        // Square base plate in perspective (trapezoid).
        var plate = Path()
        plate.move(to: CGPoint(x: base.x - hw * 1.45, y: base.y + h * 0.05))
        plate.addLine(to: CGPoint(x: base.x + hw * 1.45, y: base.y + h * 0.05))
        plate.addLine(to: CGPoint(x: base.x + hw * 1.05, y: base.y - h * 0.06))
        plate.addLine(to: CGPoint(x: base.x - hw * 1.05, y: base.y - h * 0.06))
        plate.closeSubpath()
        context.fill(plate, with: .color(baseColor(of: o).color(0.72)))
        var body = Path()
        body.move(to: CGPoint(x: base.x - hw, y: base.y))
        body.addLine(to: CGPoint(x: base.x + hw, y: base.y))
        body.addLine(to: CGPoint(x: base.x, y: base.y - h))
        body.closeSubpath()
        context.fill(body, with: .color(baseColor(of: o).color()))
        // Shaded right flank.
        var flank = Path()
        flank.move(to: CGPoint(x: base.x, y: base.y - h))
        flank.addLine(to: CGPoint(x: base.x + hw, y: base.y))
        flank.addLine(to: CGPoint(x: base.x, y: base.y))
        flank.closeSubpath()
        context.fill(flank, with: .color(.black.opacity(0.16)))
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
        centreLat: Double, minDepth: Double,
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
        let centre = CGPoint(x: cx + focal * centreLat / depth,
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

    // MARK: Own flank (mirrors)

    /// The car's own body side in a mirror: side plane at half width
    /// from front to rear bumper, glass band, lower skirt and the
    /// rear wheel, all through the same projection — the reference
    /// edge for judging side distance.
    private static func drawOwnFlank(
        side: Double, snapshot s: SceneSnapshot,
        fill: ([(l: Double, d: Double, z: Double)], Color) -> Void,
        carFrame: (Vec2) -> (l: Double, d: Double)
    ) {
        let vehicle = s.vehicle
        // Trailer side plane first (behind the tractor flank): the
        // mirror must show the trailer flank the driver is judging
        // against the bay lines.
        if let trailer = vehicle.trailer, let tc = s.trailerCentre {
            let ux = cos(s.trailerAngle), uy = sin(s.trailerAngle)
            let nx = -uy, ny = ux
            let halfL = trailer.spriteLength / 2
            let halfW = trailer.bodyWidth / 2
            func corner(_ along: Double) -> (l: Double, d: Double) {
                carFrame(Vec2(
                    x: tc.x + along * ux + side * halfW * nx,
                    y: tc.y + along * uy + side * halfW * ny))
            }
            let front = corner(halfL), rear = corner(-halfL)
            let top = vehicle.vehicleClass == .large ? 2.8 : 1.1
            fill([(front.l, front.d, 0.15), (rear.l, rear.d, 0.15),
                  (rear.l, rear.d, top), (front.l, front.d, top)],
                 Color(red: 0.82, green: 0.85, blue: 0.88).opacity(0.97))
            fill([(front.l, front.d, top - 0.12), (rear.l, rear.d, top - 0.12),
                  (rear.l, rear.d, top), (front.l, front.d, top)],
                 .white.opacity(0.35))
        }
        let l = side * vehicle.width / 2
        let front = -vehicle.length + 0.15
        let rear = 0.0
        let body = RGB(r: 0.13, g: 0.15, b: 0.18)
        // Main flank.
        fill([(l, front, 0.12), (l, rear, 0.12),
              (l, rear, 1.30), (l, front, 1.30)], body.color(1.15))
        // Glass band along the cabin (rear two-thirds).
        let cabinFront = front + vehicle.length * 0.34
        fill([(l, cabinFront, 0.88), (l, rear - 0.25, 0.88),
              (l, rear - 0.25, 1.26), (l, cabinFront, 1.26)],
             Color(red: 0.07, green: 0.10, blue: 0.15).opacity(0.96))
        // Lower skirt shadow + a bright shoulder line.
        fill([(l, front, 0.12), (l, rear, 0.12),
              (l, rear, 0.34), (l, front, 0.34)], .black.opacity(0.38))
        fill([(l, front, 0.82), (l, rear, 0.82),
              (l, rear, 0.88), (l, front, 0.88)], .white.opacity(0.20))
        // Rear wheel block at the rear axle.
        let wheelD = -(vehicle.length / 2 - vehicle.centerOffset)
        let half = vehicle.tireLen / 2
        fill([(l, wheelD - half, 0), (l, wheelD + half, 0),
              (l, wheelD + half, vehicle.tireWid * 2.6),
              (l, wheelD - half, vehicle.tireWid * 2.6)],
             Color(red: 0.05, green: 0.05, blue: 0.06))
        // Tail-light hint at the rear corner.
        fill([(l, rear - 0.30, 0.62), (l, rear, 0.62),
              (l, rear, 0.80), (l, rear - 0.30, 0.80)],
             Color(red: 0.78, green: 0.16, blue: 0.16).opacity(0.9))
    }

    // MARK: Guide lines

    private static func drawGuides(
        context: GraphicsContext, snapshot s: SceneSnapshot,
        carFrame: (Vec2) -> (l: Double, d: Double),
        cam: (Double, Double, Double) -> CamPoint,
        project: ([CamPoint]) -> [CGPoint],
        fill: ([(l: Double, d: Double, z: Double)], Color) -> Void,
        focal: Double, cx: Double, cy: Double, minDepth: Double
    ) {
        // Rear-corner trajectories: advance the rear axle backwards at
        // the current steer angle with the shared bicycle model.
        // Fine steps (0.08 m) keep the curve silky at full lock.
        let vehicle = s.vehicle
        var pose = Kinematics.centerToRear(x: s.carCentre.x, y: s.carCentre.y,
                                           angle: s.carAngle, vehicle: vehicle)
        let large = vehicle.vehicleClass == .large
        let step = 0.08
        let samples = large ? 84 : 60 // 6.72 m / 4.8 m of guide, filling the view
        var left: [(l: Double, d: Double)] = []
        var right: [(l: Double, d: Double)] = []
        if vehicle.isArticulated {
            // Guides follow the trailer tail corners under the
            // articulated model at current steer.
            var state = ArticulatedState(pose: pose,
                                         trailerTheta: s.trailerAngle)
            for _ in 0...samples {
                let tail = Articulated.trailerTail(state, vehicle: vehicle)
                let nx = -sin(state.trailerTheta), ny = cos(state.trailerTheta)
                let halfW = vehicle.judgedWidth / 2
                left.append(carFrame(Vec2(x: tail.x - nx * halfW,
                                          y: tail.y - ny * halfW)))
                right.append(carFrame(Vec2(x: tail.x + nx * halfW,
                                           y: tail.y + ny * halfW)))
                state = Articulated.advance(state, ds: -step, delta: s.steer,
                                            vehicle: vehicle)
            }
        } else {
            for _ in 0...samples {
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
        }

        // Faint fill between the guides.
        let fillPoints = (left + right.reversed())
            .map { (l: $0.l, d: $0.d, z: 0.01) }
        fill(fillPoints, .white.opacity(0.05))

        // Distance bands behind the bumper: red < 0.7 m (stop),
        // yellow 0.7-1.7 m (caution), green beyond.
        let redLimit = large ? 1.0 : 0.7
        let yellowLimit = large ? 2.6 : 1.7
        let bands: [(limit: Double, color: Color)] = [
            (redLimit, Color(red: 0.96, green: 0.26, blue: 0.21)),
            (yellowLimit, Color(red: 1.0, green: 0.76, blue: 0.03)),
            (.infinity, Color(red: 0.30, green: 0.80, blue: 0.36))]
        func bandIndex(travelled: Double) -> Int {
            travelled <= redLimit ? 0 : (travelled <= yellowLimit ? 1 : 2)
        }
        func screenPoint(_ p: (l: Double, d: Double)) -> CGPoint? {
            let pts = project([cam(p.l, p.d, 0.01)])
            return pts.count == 1 ? pts[0] : nil
        }
        // One path per band per side: fewer strokes, no segment seams,
        // and the dark underlay keeps lines readable on pale concrete.
        for points in [left, right] {
            for band in bands.indices {
                var path = Path()
                var started = false
                var midDepth = 1.0
                for i in 0..<(points.count - 1) {
                    let travelled = Double(i + 1) * step
                    guard bandIndex(travelled: travelled) == band,
                          let a = screenPoint(points[i]),
                          let b = screenPoint(points[i + 1]) else {
                        started = false
                        continue
                    }
                    if !started { path.move(to: a); started = true }
                    path.addLine(to: b)
                    midDepth = max(minDepth, cam(points[i + 1].l,
                                                 points[i + 1].d, 0.01).z)
                }
                guard started else { continue }
                let lineWidth = max(2.4, min(6.5, 0.055 * focal / midDepth))
                context.stroke(path, with: .color(.black.opacity(0.45)),
                               style: StrokeStyle(
                                   lineWidth: CGFloat(lineWidth + 2.2),
                                   lineCap: .round, lineJoin: .round))
                if s.night {
                    context.stroke(path,
                                   with: .color(bands[band].color.opacity(0.30)),
                                   style: StrokeStyle(
                                       lineWidth: CGFloat(lineWidth * 2.6),
                                       lineCap: .round, lineJoin: .round))
                }
                context.stroke(path,
                               with: .color(bands[band].color.opacity(0.97)),
                               style: StrokeStyle(
                                   lineWidth: CGFloat(lineWidth),
                                   lineCap: .round, lineJoin: .round))
            }
        }
        // Distance bars + labels at 0.7 / 1.7 / 3.1 m behind bumper.
        for (index, label) in (large
            ? [(13, "1.0m"), (33, "2.6m"), (63, "5.0m")]
            : [(9, "0.7m"), (21, "1.7m"), (39, "3.1m")])
        where index < left.count {
            guard let a = screenPoint(left[index]),
                  let b = screenPoint(right[index]) else { continue }
            var bar = Path()
            bar.move(to: a); bar.addLine(to: b)
            let color = bands[bandIndex(travelled: Double(index) * step)].color
            context.stroke(bar, with: .color(.black.opacity(0.45)),
                           style: StrokeStyle(lineWidth: 5.2, lineCap: .round))
            context.stroke(bar, with: .color(color.opacity(0.97)),
                           style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            // Label just outside the right guide, dark chip behind.
            let labelPoint = CGPoint(x: b.x + 16, y: b.y)
            let text = Text(label).font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
            let resolved = context.resolve(text)
            let textSize = resolved.measure(in: CGSize(width: 60, height: 20))
            let chip = CGRect(x: labelPoint.x - textSize.width / 2 - 4,
                              y: labelPoint.y - textSize.height / 2 - 2,
                              width: textSize.width + 8,
                              height: textSize.height + 4)
            context.fill(Path(roundedRect: chip, cornerRadius: 5),
                         with: .color(.black.opacity(0.45)))
            context.draw(resolved, at: labelPoint)
        }
    }

    private static func hash(_ x: Double, _ y: Double) -> Double {
        let v = sin(x * 12.9898 + y * 78.233) * 43758.5453
        return v - floor(v)
    }
}
