import SwiftUI
import UIKit

// Canvas scene rendering, ported from web render.js (equivalent, simplified
// where the sprite replaces vector car art). World units are metres,
// x right / y down, angles clockwise-positive — same as the core engine.

struct CrashMarker: Identifiable {
    let id = UUID()
    var position: Vec2
    var age: Double = 0 // seconds since impact; fades out by 1.2 s
}

/// Everything one frame needs; built by GameSession (or the thumbnail).
struct SceneSnapshot {
    var level: Level
    var scenario: Scenario
    var vehicle: Vehicle
    var carCentre: Vec2
    var carAngle: Double
    var braking: Bool = false
    var reversing: Bool = false
    /// Front-wheel angle (rad, + = right); reverse-camera guide lines.
    var steer: Double = 0
    var sensors: [Double?] = []
    var showSensors: Bool = false
    var predictedPath: [[Vec2]] = []
    /// Articulated outfit: trailer sprite centre/heading, hitch
    /// point and trailer swept paths (nil/empty when rigid).
    var trailerCentre: Vec2? = nil
    var trailerAngle: Double = 0
    var hitchPoint: Vec2? = nil
    var predictedTrailerPath: [[Vec2]] = []
    var targets: [TargetSpec]? = nil // nil = scenario first-stage targets
    var holdProgress: Double = 0
    var inTarget: Bool = false
    var crashMarkers: [CrashMarker] = []
    /// Night lighting overlay (game only; editor/thumbnails stay day).
    var night: Bool = false
    /// Distance-falloff night (follow/near camera): darkness deepens
    /// with distance from the car until near-black. Fit mode keeps the
    /// uniform dim so the whole map stays readable.
    var nightFalloff: Bool = false
    var time: Double = 0
    var shake: CGSize = .zero
    // Editor overlays (same pipeline, extra guides).
    var editorMode: Bool = false
    var editorSelection: EditorSelection = .none
}

extension SceneSnapshot {
    /// Fill trailer fields from an articulated state (no-op rigid).
    mutating func setTrailer(state: ArticulatedState) {
        guard vehicle.isArticulated else { return }
        trailerCentre = Articulated.trailerSpriteCentre(state, vehicle: vehicle)
        trailerAngle = state.trailerTheta
        hitchPoint = Articulated.hitch(state, vehicle: vehicle)
    }

    /// Trailer aligned behind the level start pose (editor/thumbnail).
    mutating func setTrailerAtStart() {
        let pose = Kinematics.centerToRear(
            x: level.start.x, y: level.start.y,
            angle: level.start.angle, vehicle: vehicle)
        setTrailer(state: ArticulatedState(
            pose: pose, trailerTheta: level.start.angle))
    }
}

// MARK: - Tinted sprite cache (web tintedSprite/shadowedSprite equivalent)

final class SpriteCache: @unchecked Sendable {
    static let shared = SpriteCache()
    private var cache: [String: UIImage] = [:]
    private let lock = NSLock()

    /// Sprite for vehicle, multiply-tinted by "#rrggbb" when given
    /// (parked cars); black tint doubles as the drop shadow silhouette.
    func image(vehicleId: String, tintHex: String?) -> UIImage? {
        let key = vehicleId + "|" + (tintHex?.lowercased() ?? "")
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()

        guard let base = UIImage(named: "car-\(vehicleId)") else { return nil }
        var result = base
        if let tintHex, let tint = Self.uiColor(hex: tintHex) {
            // opaque must be false: the default fills the sprite's
            // transparent surround with black (the "black rectangle"
            // under every car, most visible for the shadow silhouette).
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: base.size, format: format)
            result = renderer.image { ctx in
                let rect = CGRect(origin: .zero, size: base.size)
                // Multiply-filling the whole rect paints the transparent
                // surround opaque (the black rectangle under every car);
                // cut it back with destinationIn drawn through CGContext
                // (UIImage.draw does not reliably honour the blend mode).
                base.draw(in: rect)
                ctx.cgContext.setBlendMode(.multiply)
                tint.setFill()
                ctx.cgContext.fill(rect)
                if let cg = base.cgImage {
                    ctx.cgContext.setBlendMode(.destinationIn)
                    // CGContext image drawing is bottom-up; flip to match.
                    ctx.cgContext.translateBy(x: 0, y: rect.height)
                    ctx.cgContext.scaleBy(x: 1, y: -1)
                    ctx.cgContext.draw(cg, in: rect)
                }
            }
        }
        lock.lock(); cache[key] = result; lock.unlock()
        return result
    }

    static func uiColor(hex: String) -> UIColor? {
        guard hex.count == 7, hex.hasPrefix("#"),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Nearest catalogue vehicle by size (web nearestVehicleId) for parked cars.
    static func nearestVehicleId(length: Double, width: Double) -> String {
        Vehicles.all.filter { !$0.isArticulated }.min {
            abs($0.length - length) + abs($0.width - width)
                < abs($1.length - length) + abs($1.width - width)
        }?.id ?? Vehicles.defaultId
    }
}

// MARK: - Camera

/// World→screen transform: world `centre` lands on `screenCentre`,
/// scaled by `ppm` points per metre and rotated by `rotation` radians
/// (follow mode rotates so the car nose points up, like the web version).
struct SceneCamera {
    var centre: Vec2
    var ppm: Double
    var rotation: Double = 0
    var screenCentre: CGPoint

    /// Web followZoom: clamp(min(W, H) / 21, 14, 42). Large
    /// vehicles pull the camera back: visible span grows with
    /// length^0.65, so a 12 m bus still shows its tail swing and
    /// the bay mouth (span ~40 m vs the car's 21 m).
    static func followPPM(size: CGSize, vehicle: Vehicle? = nil) -> Double {
        let base = Double(min(size.width, size.height)) / 21
        guard let vehicle, vehicle.vehicleClass == .large
                || vehicle.isArticulated else {
            return max(14, min(42, base))
        }
        let span = 21 * pow(vehicle.totalLength / 4.38, 0.65)
        return max(7, min(42, Double(min(size.width, size.height)) / span))
    }
}

// MARK: - Renderer

enum SceneRenderer {
    /// Margin (metres) around the bounds included in the static layer
    /// (boundary wall + its shadow live inside it).
    static let staticMargin: Double = 1.2

    /// Draw the whole scene fitted into `viewport` (points), level fully
    /// visible. Used by thumbnails; the game uses the layered path below.
    static func draw(context: GraphicsContext, size: CGSize,
                     snapshot s: SceneSnapshot, viewport: CGRect) {
        let b = s.level.bounds
        let margin = 0.55
        let ppm = min(Double(viewport.width) / (b.w + 2 * margin),
                      Double(viewport.height) / (b.h + 2 * margin))
        drawAll(context: context, size: size, snapshot: s,
                camera: SceneCamera(
                    centre: Vec2(x: b.x + b.w / 2, y: b.y + b.h / 2), ppm: ppm,
                    screenCentre: CGPoint(x: viewport.midX, y: viewport.midY)))
    }

    /// Editor camera variant: explicit world centre + pixels-per-metre.
    static func drawEditor(context: GraphicsContext, size: CGSize,
                           snapshot s: SceneSnapshot,
                           centre: Vec2, ppm: Double) {
        drawAll(context: context, size: size, snapshot: s,
                camera: SceneCamera(
                    centre: centre, ppm: ppm,
                    screenCentre: CGPoint(x: size.width / 2, y: size.height / 2)))
    }

    /// Game dynamic layer (targets, prediction, car, sensors, crash
    /// markers) drawn over the cached static layers. Transparent canvas.
    static func drawDynamic(context: GraphicsContext, snapshot s: SceneSnapshot,
                            camera: SceneCamera) {
        guard camera.ppm > 0, camera.ppm.isFinite else { return }
        let ctx = worldContext(context, snapshot: s, camera: camera)
        drawTargets(ctx: ctx, snapshot: s)
        drawPredicted(ctx: ctx, snapshot: s)
        drawPlayerCar(ctx: ctx, snapshot: s)
        if s.showSensors { drawSensorArcs(ctx: ctx, snapshot: s) }
        drawCrashMarkers(ctx: ctx, snapshot: s)
    }

    // MARK: Night lighting

    /// Deterministic street-lamp positions for a level: a jittered grid
    /// (~18 m spacing) inside the bounds, so lamps never move between
    /// frames or sessions. Glow only — no gameplay effect.
    static func streetLamps(bounds b: Bounds) -> [Vec2] {
        let cols = max(1, Int((b.w / 18).rounded()))
        let rows = max(1, Int((b.h / 18).rounded()))
        var lamps: [Vec2] = []
        for row in 0..<rows {
            for col in 0..<cols {
                let cx = b.x + b.w * (Double(col) + 0.5) / Double(cols)
                let cy = b.y + b.h * (Double(row) + 0.5) / Double(rows)
                let jx = (hash(cx, cy) - 0.5) * 6
                let jy = (hash(cy, cx) - 0.5) * 6
                lamps.append(Vec2(
                    x: min(max(cx + jx, b.x + 1.5), b.x + b.w - 1.5),
                    y: min(max(cy + jy, b.y + 1.5), b.y + b.h - 1.5)))
            }
        }
        return lamps
    }

    /// Night overlay, drawn over the whole daytime scene (static +
    /// dynamic + canopy) in its own Canvas.
    ///
    /// Two flavours:
    /// - Fit camera: a uniform deep-blue dim (alpha 0.68) with light
    ///   sources punched out, so the whole map stays readable.
    /// - Follow/near camera (`nightFalloff`): unlit ground is pure
    ///   black (alpha 1.0) — nothing shows through where no light
    ///   falls. The car's ambient disc is fully lit within ~3.5 m
    ///   and reaches pure black by ~14 m to the sides/rear;
    ///   headlight beams punch a longer bright wedge ahead, the
    ///   reverse lamp widens the lit area behind, and street lamps
    ///   become isolated pools. Targets are NOT redrawn above the
    ///   darkness at all: the bay only appears once your light
    ///   actually reaches it. Sensor arcs and the predicted path
    ///   hug the car, so they stay prominent.
    ///
    /// The static-layer raster is untouched — per frame this is a
    /// handful of gradient fills in a transparency layer
    /// (destinationOut punches the lights out of the darkness).
    static func drawNight(context: GraphicsContext, size: CGSize,
                          snapshot s: SceneSnapshot, camera: SceneCamera) {
        guard camera.ppm > 0, camera.ppm.isFinite else { return }
        let falloff = s.nightFalloff
        let v = s.vehicle
        let hl = v.length / 2, hw = v.width / 2
        let lamps = streetLamps(bounds: s.level.bounds)
        func carPoint(_ along: Double, _ across: Double) -> CGPoint {
            let c = cos(s.carAngle), sn = sin(s.carAngle)
            return CGPoint(x: s.carCentre.x + along * c - across * sn,
                           y: s.carCentre.y + along * sn + across * c)
        }
        let headLamps = [carPoint(hl - 0.08, -(hw - 0.30)),
                         carPoint(hl - 0.08, hw - 0.30)]
        let tailLamps = [carPoint(-hl + 0.02, -(hw - 0.30)),
                         carPoint(-hl + 0.02, hw - 0.30)]
        let car = CGPoint(x: s.carCentre.x, y: s.carCentre.y)

        context.drawLayer { layer in
            // Base darkness. In falloff mode this is pure black at
            // full alpha: wherever no light punch reaches, the scene
            // is completely invisible. Fit mode keeps the deep-blue
            // uniform dim.
            layer.fill(Path(CGRect(origin: .zero, size: size)),
                       with: .color(falloff
                           ? Color.black
                           : Color(red: 0.008, green: 0.02, blue: 0.07)
                               .opacity(0.68)))
            var w = worldContext(layer, snapshot: s, camera: camera)
            w.blendMode = .destinationOut

            if falloff {
                // Distance falloff disc, radius 14 m. Base darkness
                // is alpha 1.0, so remaining darkness = 1 - punch:
                // ~0.03 inside 2.5 m, ~0.24 at 5.5 m, ~0.45 at 7 m,
                // ~0.66 at 8.5 m, ~0.84 at 10 m, ~0.95 at 11.5 m,
                // pure black from 14 m out (sides/rear; the beams
                // below reach further ahead). Many stops, no banding.
                let radius = max(14.0, v.totalLength * 1.15)
                w.fill(Path(ellipseIn: CGRect(x: car.x - radius, y: car.y - radius,
                                              width: radius * 2, height: radius * 2)),
                       with: .radialGradient(
                           Gradient(stops: [
                               .init(color: .white.opacity(0.99), location: 0),
                               .init(color: .white.opacity(0.97), location: 0.18),
                               .init(color: .white.opacity(0.90), location: 0.29),
                               .init(color: .white.opacity(0.76), location: 0.39),
                               .init(color: .white.opacity(0.55), location: 0.50),
                               .init(color: .white.opacity(0.34), location: 0.61),
                               .init(color: .white.opacity(0.16), location: 0.71),
                               .init(color: .white.opacity(0.05), location: 0.82),
                               .init(color: .white.opacity(0.01), location: 0.93),
                               .init(color: .white.opacity(0), location: 1)]),
                           center: car, startRadius: 0,
                           endRadius: CGFloat(radius)))
            }

            // Street-lamp pools: isolated islands of light. In
            // falloff mode they punch less than the car's own disc,
            // so a distant lamp reads as a lit patch in the black
            // rather than a second daytime.
            let lampPunch = falloff ? 0.85 : 0.62
            for lamp in lamps {
                let centre = CGPoint(x: lamp.x, y: lamp.y)
                let r = falloff ? 4.6 : 6.0
                w.fill(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r,
                                              width: r * 2, height: r * 2)),
                       with: .radialGradient(
                           Gradient(stops: [
                               .init(color: .white.opacity(lampPunch), location: 0),
                               .init(color: .white.opacity(lampPunch * 0.55), location: 0.5),
                               .init(color: .white.opacity(lampPunch * 0.18), location: 0.8),
                               .init(color: .white.opacity(0), location: 1)]),
                           center: centre, startRadius: 0, endRadius: CGFloat(r)))
            }
            if !falloff {
                // Soft ambient pool around the player car so the body
                // itself stays readable outside its own beams. (In
                // falloff mode the disc already covers this.)
                let ambientR = v.length * 0.85
                w.fill(Path(ellipseIn: CGRect(x: car.x - ambientR, y: car.y - ambientR,
                                              width: ambientR * 2, height: ambientR * 2)),
                       with: .radialGradient(
                           Gradient(stops: [
                               .init(color: .white.opacity(0.55), location: 0),
                               .init(color: .white.opacity(0), location: 1)]),
                           center: car, startRadius: 0,
                           endRadius: CGFloat(ambientR)))
            }
            // Headlight beams. In falloff mode they reach well past
            // the ambient disc (16 m vs pure black at 14 m to the
            // sides), so the road ahead is visible further than the
            // sides or rear — like real headlights. The falloff
            // gradient is tighter: remaining darkness ~0.32 at 8 m,
            // ~0.62 at 11 m, ~0.86 at 13.5 m, pure black past 16 m.
            let beamRadius = falloff ? max(16.0, v.length * 1.9) : max(11.5, v.length * 1.4)
            let beamStops: [Gradient.Stop] = falloff
                ? [.init(color: .white.opacity(0.99), location: 0),
                   .init(color: .white.opacity(0.92), location: 0.25),
                   .init(color: .white.opacity(0.68), location: 0.50),
                   .init(color: .white.opacity(0.38), location: 0.70),
                   .init(color: .white.opacity(0.14), location: 0.85),
                   .init(color: .white.opacity(0.03), location: 0.95),
                   .init(color: .white.opacity(0), location: 1)]
                : [.init(color: .white.opacity(0.98), location: 0),
                   .init(color: .white.opacity(0.90), location: 0.30),
                   .init(color: .white.opacity(0.68), location: 0.55),
                   .init(color: .white.opacity(0.38), location: 0.78),
                   .init(color: .white.opacity(0.12), location: 0.92),
                   .init(color: .white.opacity(0), location: 1)]
            for lamp in headLamps {
                w.fill(sectorPath(apex: lamp, heading: s.carAngle,
                                  halfAngle: falloff ? 0.42 : 0.46,
                                  radius: beamRadius),
                       with: .radialGradient(
                           Gradient(stops: beamStops),
                           center: lamp, startRadius: 0,
                           endRadius: CGFloat(beamRadius)))
            }
            // Reverse lamp: in falloff mode a wider, longer pool
            // behind the car (you are backing into the dark, and the
            // reverse camera + sensors become the real tools).
            if s.reversing {
                let apex = carPoint(-hl, 0)
                let r = falloff ? max(8.5, v.length) : max(5.5, v.length * 0.7)
                let reverseStops: [Gradient.Stop] = falloff
                    ? [.init(color: .white.opacity(0.96), location: 0),
                       .init(color: .white.opacity(0.70), location: 0.40),
                       .init(color: .white.opacity(0.34), location: 0.65),
                       .init(color: .white.opacity(0.10), location: 0.85),
                       .init(color: .white.opacity(0), location: 1)]
                    : [.init(color: .white.opacity(0.94), location: 0),
                       .init(color: .white.opacity(0.72), location: 0.45),
                       .init(color: .white.opacity(0.34), location: 0.75),
                       .init(color: .white.opacity(0), location: 1)]
                w.fill(sectorPath(apex: apex, heading: s.carAngle + .pi,
                                  halfAngle: falloff ? 0.80 : 0.72, radius: r),
                       with: .radialGradient(
                           Gradient(stops: reverseStops),
                           center: apex, startRadius: 0, endRadius: CGFloat(r)))
            }
        }

        // Additive lamp glows on top of the darkness: warm street lamps
        // (visible as light points even in the far black), headlamp
        // cores, tail lamps (stronger red under braking).
        var glow = worldContext(context, snapshot: s, camera: camera)
        glow.blendMode = .plusLighter
        for lamp in lamps {
            let centre = CGPoint(x: lamp.x, y: lamp.y)
            glow.fill(Path(ellipseIn: CGRect(x: centre.x - 3.2, y: centre.y - 3.2,
                                             width: 6.4, height: 6.4)),
                      with: .radialGradient(
                          Gradient(stops: [
                              .init(color: Color(red: 1, green: 0.72, blue: 0.35)
                                  .opacity(falloff ? 0.42 : 0.30), location: 0),
                              .init(color: Color(red: 1, green: 0.72, blue: 0.35)
                                  .opacity(0), location: 1)]),
                          center: centre, startRadius: 0, endRadius: 3.2))
            glow.fill(Path(ellipseIn: CGRect(x: centre.x - 0.14, y: centre.y - 0.14,
                                             width: 0.28, height: 0.28)),
                      with: .color(Color(red: 1, green: 0.85, blue: 0.55)
                          .opacity(0.95)))
        }
        for lamp in headLamps {
            glow.fill(Path(ellipseIn: CGRect(x: lamp.x - 0.55, y: lamp.y - 0.55,
                                             width: 1.1, height: 1.1)),
                      with: .radialGradient(
                          Gradient(stops: [
                              .init(color: Color(red: 1, green: 0.96, blue: 0.85)
                                  .opacity(0.85), location: 0),
                              .init(color: Color(red: 1, green: 0.96, blue: 0.85)
                                  .opacity(0), location: 1)]),
                          center: lamp, startRadius: 0, endRadius: 0.55))
        }
        let tailAlpha = s.braking ? 0.85 : 0.38
        for lamp in tailLamps {
            let r = s.braking ? 1.5 : 0.9
            glow.fill(Path(ellipseIn: CGRect(x: lamp.x - r, y: lamp.y - r,
                                             width: r * 2, height: r * 2)),
                      with: .radialGradient(
                          Gradient(stops: [
                              .init(color: Color(red: 1, green: 0.12, blue: 0.12)
                                  .opacity(tailAlpha), location: 0),
                              .init(color: Color(red: 1, green: 0.12, blue: 0.12)
                                  .opacity(0), location: 1)]),
                          center: lamp, startRadius: 0, endRadius: CGFloat(r)))
        }
        if s.reversing {
            for lamp in tailLamps {
                glow.fill(Path(ellipseIn: CGRect(x: lamp.x - 0.3, y: lamp.y - 0.3,
                                                 width: 0.6, height: 0.6)),
                          with: .radialGradient(
                              Gradient(stops: [
                                  .init(color: .white.opacity(0.9), location: 0),
                                  .init(color: .white.opacity(0), location: 1)]),
                              center: lamp, startRadius: 0, endRadius: 0.3))
            }
        }

        // Guides above the darkness. Fit mode: everything prominent.
        // Falloff mode: predicted path + sensors hug the car and stay
        // prominent, but the target is NOT redrawn here at all — no
        // faint hint through the black. The dynamic layer already
        // drew it under the night overlay, so it appears exactly
        // where (and only where) your light reaches it.
        let ctx = worldContext(context, snapshot: s, camera: camera)
        if !falloff {
            drawTargets(ctx: ctx, snapshot: s)
        }
        drawPredicted(ctx: ctx, snapshot: s)
        if s.showSensors { drawSensorArcs(ctx: ctx, snapshot: s) }
        drawCrashMarkers(ctx: ctx, snapshot: s)
    }

    /// Fan/sector path from `apex` toward `heading` (world radians).
    private static func sectorPath(apex: CGPoint, heading: Double,
                                   halfAngle: Double, radius: Double) -> Path {
        var path = Path()
        path.move(to: apex)
        path.addArc(center: apex, radius: CGFloat(radius),
                    startAngle: .radians(heading - halfAngle),
                    endAngle: .radians(heading + halfAngle),
                    clockwise: false)
        path.closeSubpath()
        return path
    }

    /// Static layer content in its own canvas: bounds + staticMargin,
    /// rendered once at `ppm` and then only transformed by the view
    /// (drawingGroup raster), so per-frame cost is a texture transform.
    /// `canopy` selects the tree-top layer that hangs over the car.
    static func drawStatic(context: GraphicsContext, size: CGSize,
                           snapshot s: SceneSnapshot, ppm: Double,
                           canopy: Bool) {
        let b = s.level.bounds
        var ctx = context
        if !canopy {
            let bg = Theme.color(hex: s.level.background)
                ?? Color(red: 0.28, green: 0.30, blue: 0.33)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(bg.opacity(0.55)))
        }
        ctx.scaleBy(x: CGFloat(ppm), y: CGFloat(ppm))
        ctx.translateBy(x: CGFloat(-(b.x - staticMargin)),
                        y: CGFloat(-(b.y - staticMargin)))
        if canopy {
            drawCanopy(ctx: ctx, snapshot: s)
        } else {
            drawGround(ctx: ctx, snapshot: s)
            drawScenery(ctx: ctx, snapshot: s, layer: "ground")
            if s.level.custom { drawBoundaryWall(ctx: ctx, bounds: b) }
            for bay in s.scenario.bays { drawObstacle(ctx: ctx, obstacle: bay) }
            for zone in s.scenario.curbZones { drawObstacle(ctx: ctx, obstacle: zone) }
            for obstacle in s.scenario.obstacles where obstacle.type != "tree" {
                drawObstacle(ctx: ctx, obstacle: obstacle)
            }
        }
    }

    private static func drawAll(context: GraphicsContext, size: CGSize,
                                snapshot s: SceneSnapshot, camera: SceneCamera) {
        var base = context
        base.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.asphaltDeep))
        guard camera.ppm > 0, camera.ppm.isFinite else { return }
        let ctx = worldContext(context, snapshot: s, camera: camera)
        let b = s.level.bounds
        drawGround(ctx: ctx, snapshot: s)
        if s.editorMode { drawEditorGrid(ctx: ctx, bounds: b, ppm: camera.ppm) }
        drawScenery(ctx: ctx, snapshot: s, layer: "ground")
        if s.level.custom || s.editorMode { drawBoundaryWall(ctx: ctx, bounds: b) }
        for bay in s.scenario.bays { drawObstacle(ctx: ctx, obstacle: bay) }
        drawTargets(ctx: ctx, snapshot: s)
        for zone in s.scenario.curbZones { drawObstacle(ctx: ctx, obstacle: zone) }
        for obstacle in s.scenario.obstacles where obstacle.type != "tree" {
            drawObstacle(ctx: ctx, obstacle: obstacle)
        }
        drawPredicted(ctx: ctx, snapshot: s)
        drawPlayerCar(ctx: ctx, snapshot: s)
        if s.showSensors { drawSensorArcs(ctx: ctx, snapshot: s) }
        drawCanopy(ctx: ctx, snapshot: s)
        drawCrashMarkers(ctx: ctx, snapshot: s)
        if s.editorMode { drawEditorOverlays(ctx: ctx, snapshot: s, ppm: camera.ppm) }
    }

    private static func worldContext(_ context: GraphicsContext,
                                     snapshot s: SceneSnapshot,
                                     camera: SceneCamera) -> GraphicsContext {
        var ctx = context
        ctx.translateBy(x: camera.screenCentre.x + s.shake.width,
                        y: camera.screenCentre.y + s.shake.height)
        if camera.rotation != 0 { ctx.rotate(by: .radians(camera.rotation)) }
        ctx.scaleBy(x: CGFloat(camera.ppm), y: CGFloat(camera.ppm))
        ctx.translateBy(x: CGFloat(-camera.centre.x), y: CGFloat(-camera.centre.y))
        return ctx
    }

    /// Tree canopies hang over cars (web scenery 'top' layer + custom items).
    private static func drawCanopy(ctx: GraphicsContext, snapshot s: SceneSnapshot) {
        drawScenery(ctx: ctx, snapshot: s, layer: "top")
        for item in s.level.items where item.type == "tree" {
            drawTree(ctx: ctx, x: item.x, y: item.y, r: max(item.w, item.h) / 2)
        }
    }

    // MARK: Editor guides

    private static func drawEditorGrid(ctx: GraphicsContext, bounds b: Bounds,
                                       ppm: Double) {
        var minor = Path(), major = Path()
        let x0 = floor(b.x), x1 = ceil(b.x + b.w)
        let y0 = floor(b.y), y1 = ceil(b.y + b.h)
        var x = x0
        while x <= x1 {
            let isMajor = Int(x.rounded()) % 5 == 0
            if isMajor {
                major.move(to: CGPoint(x: x, y: b.y)); major.addLine(to: CGPoint(x: x, y: b.y + b.h))
            } else {
                minor.move(to: CGPoint(x: x, y: b.y)); minor.addLine(to: CGPoint(x: x, y: b.y + b.h))
            }
            x += 1
        }
        var y = y0
        while y <= y1 {
            let isMajor = Int(y.rounded()) % 5 == 0
            if isMajor {
                major.move(to: CGPoint(x: b.x, y: y)); major.addLine(to: CGPoint(x: b.x + b.w, y: y))
            } else {
                minor.move(to: CGPoint(x: b.x, y: y)); minor.addLine(to: CGPoint(x: b.x + b.w, y: y))
            }
            y += 1
        }
        ctx.stroke(minor, with: .color(.white.opacity(0.06)), lineWidth: CGFloat(1 / ppm))
        ctx.stroke(major, with: .color(.white.opacity(0.16)), lineWidth: CGFloat(1.2 / ppm))
        ctx.stroke(Path(CGRect(x: b.x, y: b.y, width: b.w, height: b.h)),
                   with: .color(.white.opacity(0.45)), lineWidth: CGFloat(1.6 / ppm))
    }

    private static func drawEditorOverlays(ctx: GraphicsContext,
                                           snapshot s: SceneSnapshot, ppm: Double) {
        // Start direction arrow + label.
        var start = ctx
        start.translateBy(x: CGFloat(s.level.start.x), y: CGFloat(s.level.start.y))
        start.rotate(by: .radians(s.level.start.angle))
        let nose = s.vehicle.length / 2
        var arrow = Path()
        arrow.move(to: CGPoint(x: nose + 0.15, y: -0.22))
        arrow.addLine(to: CGPoint(x: nose + 1.05, y: 0))
        arrow.addLine(to: CGPoint(x: nose + 0.15, y: 0.22))
        arrow.closeSubpath()
        start.fill(arrow, with: .color(Theme.go))
        start.draw(Text("START").font(.system(size: 0.55, weight: .bold))
                    .foregroundStyle(Theme.go),
                   at: CGPoint(x: 0, y: -s.vehicle.width / 2 - 0.55))
        // Target label.
        var target = ctx
        target.translateBy(x: CGFloat(s.level.target.x), y: CGFloat(s.level.target.y))
        target.rotate(by: .radians(s.level.target.angle))
        target.draw(Text("TARGET").font(.system(size: 0.5, weight: .bold))
                        .foregroundStyle(Theme.accent),
                    at: CGPoint(x: 0, y: -s.level.target.h / 2 - 0.5))

        // Selection outline + rotate handle (web editor geometry).
        let state = EditorState(level: s.level, selection: s.editorSelection)
        guard let frame = state.selectionFrame(vehicle: s.vehicle) else { return }
        var c = ctx
        c.translateBy(x: CGFloat(frame.centre.x), y: CGFloat(frame.centre.y))
        c.rotate(by: .radians(frame.angle))
        let pad = 0.18
        let rect = CGRect(x: -frame.width / 2 - pad, y: -frame.height / 2 - pad,
                          width: frame.width + 2 * pad,
                          height: frame.height + 2 * pad)
        let sky = Color(red: 0.31, green: 0.76, blue: 0.97)
        c.stroke(Path(rect), with: .color(sky),
                 style: StrokeStyle(lineWidth: CGFloat(2.5 / ppm), dash: [0.35, 0.22]))
        let handleY = -(frame.height / 2 + 1.0)
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: -frame.height / 2 - pad))
        stem.addLine(to: CGPoint(x: 0, y: handleY))
        c.stroke(stem, with: .color(sky), lineWidth: CGFloat(2 / ppm))
        let r = max(0.28, 11 / ppm)
        c.fill(Path(ellipseIn: CGRect(x: -r, y: handleY - r, width: 2 * r, height: 2 * r)),
               with: .color(Theme.asphaltDeep))
        c.stroke(Path(ellipseIn: CGRect(x: -r, y: handleY - r, width: 2 * r, height: 2 * r)),
                 with: .color(sky), lineWidth: CGFloat(2.5 / ppm))
        c.draw(Text("⟳").font(.system(size: CGFloat(r * 1.25), weight: .bold))
                .foregroundStyle(sky), at: CGPoint(x: 0, y: handleY))
    }

    // MARK: Ground

    private static func drawGround(ctx: GraphicsContext, snapshot s: SceneSnapshot) {
        let b = s.level.bounds
        let bg = Theme.color(hex: s.level.background) ?? Color(red: 0.28, green: 0.30, blue: 0.33)
        ctx.fill(Path(CGRect(x: b.x - 30, y: b.y - 30, width: b.w + 60, height: b.h + 60)),
                 with: .color(bg.opacity(0.55)))
        ctx.fill(Path(CGRect(x: b.x, y: b.y, width: b.w, height: b.h)), with: .color(bg))

        // Aggregate speckle, deterministic per grid cell so it never shimmers.
        var speckles = Path()
        let step = 0.65
        var gy = b.y
        while gy < b.y + b.h {
            var gx = b.x
            while gx < b.x + b.w {
                let h = hash(gx, gy)
                if h > 0.45 {
                    let r = 0.018 + h * 0.03
                    speckles.addEllipse(in: CGRect(x: gx + h * step, y: gy + (1 - h) * step,
                                                   width: r, height: r))
                }
                gx += step
            }
            gy += step
        }
        ctx.fill(speckles, with: .color(.white.opacity(0.045)))

        // Faint map edge so the drivable area reads at a glance.
        ctx.stroke(Path(CGRect(x: b.x, y: b.y, width: b.w, height: b.h)),
                   with: .color(Theme.paint.opacity(0.20)), lineWidth: 0.06)
    }

    private static func hash(_ x: Double, _ y: Double) -> Double {
        let v = sin(x * 12.9898 + y * 78.233) * 43758.5453
        return v - floor(v)
    }

    /// Perimeter wall for custom levels (web drawBoundaryWall): concrete ring
    /// outside the bounds, two guard rails, posts every ~2 m.
    private static func drawBoundaryWall(ctx: GraphicsContext, bounds b: Bounds) {
        let t = 0.45
        let x0 = b.x - t, y0 = b.y - t, x1 = b.x + b.w + t, y1 = b.y + b.h + t
        let concrete = Color(red: 0.55, green: 0.57, blue: 0.60)
        ctx.fill(Path(CGRect(x: x0 + 0.07, y: y1, width: x1 - x0, height: 0.16)),
                 with: .color(.black.opacity(0.28)))
        ctx.fill(Path(CGRect(x: x1, y: y0 + 0.07, width: 0.16, height: y1 - y0)),
                 with: .color(.black.opacity(0.28)))
        for rect in [CGRect(x: x0, y: y0, width: x1 - x0, height: t),
                     CGRect(x: x0, y: b.y + b.h, width: x1 - x0, height: t),
                     CGRect(x: x0, y: b.y, width: t, height: b.h),
                     CGRect(x: b.x + b.w, y: b.y, width: t, height: b.h)] {
            ctx.fill(Path(rect), with: .color(concrete))
        }
        ctx.stroke(Path(CGRect(x: b.x - 0.035, y: b.y - 0.035, width: b.w + 0.07, height: b.h + 0.07)),
                   with: .color(Color(red: 0.85, green: 0.87, blue: 0.89)), lineWidth: 0.07)
        ctx.stroke(Path(CGRect(x: x0 + 0.03, y: y0 + 0.03, width: x1 - x0 - 0.06, height: y1 - y0 - 0.06)),
                   with: .color(Color(red: 0.30, green: 0.32, blue: 0.35)), lineWidth: 0.06)
        for (off, wdt, color) in [(0.15, 0.11, Color(red: 0.34, green: 0.37, blue: 0.40)),
                                  (0.15, 0.07, Color(red: 0.83, green: 0.85, blue: 0.88)),
                                  (0.31, 0.09, Color(red: 0.34, green: 0.37, blue: 0.40)),
                                  (0.31, 0.055, Color(red: 0.73, green: 0.76, blue: 0.80))] {
            ctx.stroke(Path(CGRect(x: b.x - off, y: b.y - off, width: b.w + 2 * off, height: b.h + 2 * off)),
                       with: .color(color), lineWidth: CGFloat(wdt))
        }
        let mid = t / 2
        func post(_ x: Double, _ y: Double, _ size: Double) {
            let rect = CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
            ctx.fill(Path(rect), with: .color(Color(red: 0.36, green: 0.39, blue: 0.42)))
            ctx.stroke(Path(rect), with: .color(Color(red: 0.18, green: 0.21, blue: 0.23)), lineWidth: 0.035)
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: CGFloat(size), height: CGFloat(size * 0.32))),
                     with: .color(Color(red: 0.60, green: 0.64, blue: 0.67)))
        }
        let nx = max(1, Int((b.w / 2).rounded())), ny = max(1, Int((b.h / 2).rounded()))
        for i in 1..<nx {
            let x = b.x + b.w * Double(i) / Double(nx)
            post(x, b.y - mid, 0.18); post(x, b.y + b.h + mid, 0.18)
        }
        for i in 1..<ny {
            let y = b.y + b.h * Double(i) / Double(ny)
            post(b.x - mid, y, 0.18); post(b.x + b.w + mid, y, 0.18)
        }
        for (x, y) in [(b.x - mid, b.y - mid), (b.x + b.w + mid, b.y - mid),
                       (b.x - mid, b.y + b.h + mid), (b.x + b.w + mid, b.y + b.h + mid)] {
            post(x, y, 0.26)
        }
    }

    // MARK: Scenery (web drawScenery: rect / line / tree / arrow)

    private static func drawScenery(ctx: GraphicsContext, snapshot s: SceneSnapshot,
                                    layer: String) {
        for item in s.level.scenery ?? [] where (item.layer ?? "ground") == layer {
            switch item.type {
            case "rect":
                var c = ctx
                c.translateBy(x: CGFloat(item.x ?? 0), y: CGFloat(item.y ?? 0))
                c.rotate(by: .radians(item.angle ?? 0))
                let w = item.w ?? 0, h = item.h ?? 0
                c.fill(Path(CGRect(x: -w / 2, y: -h / 2, width: w, height: h)),
                       with: .color(Theme.color(hex: item.fill ?? item.color) ?? .gray))
            case "line":
                guard let pts = item.pts, pts.count > 1 else { continue }
                var path = Path()
                for (i, p) in pts.enumerated() where p.count >= 2 {
                    let point = CGPoint(x: p[0], y: p[1])
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                ctx.stroke(path,
                           with: .color(Theme.color(hex: item.color) ?? Theme.paint),
                           style: StrokeStyle(lineWidth: CGFloat(item.width ?? 0.12),
                                              lineCap: .butt,
                                              dash: (item.dash ?? []).map { CGFloat($0) }))
            case "tree":
                drawTree(ctx: ctx, x: item.x ?? 0, y: item.y ?? 0, r: item.r ?? 1.1)
            case "arrow":
                var c = ctx
                c.translateBy(x: CGFloat(item.x ?? 0), y: CGFloat(item.y ?? 0))
                c.rotate(by: .radians(item.angle ?? 0))
                let k = (item.len ?? 2.4) / 2.4
                let pts: [(Double, Double)] = [(-1.2, -0.12), (0.35, -0.12), (0.35, -0.4),
                                               (1.2, 0), (0.35, 0.4), (0.35, 0.12), (-1.2, 0.12)]
                var arrow = Path()
                arrow.move(to: CGPoint(x: pts[0].0 * k, y: pts[0].1 * k))
                for p in pts.dropFirst() { arrow.addLine(to: CGPoint(x: p.0 * k, y: p.1 * k)) }
                arrow.closeSubpath()
                c.fill(arrow, with: .color(Theme.paint.opacity(0.75)))
            case "label":
                // Painted ground text (exam item names).
                if let text = item.text, !text.isEmpty {
                    ctx.draw(Text(text).font(.system(size: 1.1, weight: .bold))
                                .foregroundStyle(
                                    (Theme.color(hex: item.color) ?? Theme.accent)
                                        .opacity(0.85)),
                             at: CGPoint(x: item.x ?? 0, y: item.y ?? 0))
                }
            default:
                break
            }
        }
    }

    // MARK: Targets

    private static func drawTargets(ctx: GraphicsContext, snapshot s: SceneSnapshot,
                                    alpha: Double = 1) {
        let pulse = 0.10 + 0.05 * (0.5 + 0.5 * sin(s.time * 2.4))
        for target in s.targets ?? s.scenario.targets {
            var c = ctx
            c.opacity = alpha
            c.translateBy(x: CGFloat(target.x), y: CGFloat(target.y))
            c.rotate(by: .radians(target.angle))
            let rect = CGRect(x: -target.w / 2, y: -target.h / 2, width: target.w, height: target.h)
            let tint = s.inTarget ? Theme.go : Theme.accent
            c.fill(Path(rect), with: .color(tint.opacity(s.inTarget ? 0.30 : pulse)))
            let inset = rect.insetBy(dx: 0.06, dy: 0.06)
            c.stroke(Path(inset), with: .color(tint),
                     style: StrokeStyle(lineWidth: 0.12, dash: [0.5, 0.3],
                                        dashPhase: CGFloat(-s.time * 0.6)))
            if let label = target.label, !label.isEmpty {
                c.draw(Text(label).font(.system(size: 0.9, weight: .bold))
                        .foregroundStyle(Theme.accent.opacity(0.85)), at: .zero)
            }
            if s.holdProgress > 0 {
                var ring = Path()
                ring.addArc(center: CGPoint(x: target.x, y: target.y), radius: 0.7,
                            startAngle: .radians(-.pi / 2),
                            endAngle: .radians(-.pi / 2 + 2 * .pi * s.holdProgress),
                            clockwise: false)
                var rc = ctx; rc.opacity = alpha
                rc.stroke(ring, with: .color(Theme.go), lineWidth: 0.22)
            }
            if target.label == nil, target.headings.count == 1 {
                // Required-heading chevrons in the heading frame.
                var h = ctx
                h.opacity = alpha
                h.translateBy(x: CGFloat(target.x), y: CGFloat(target.y))
                h.rotate(by: .radians(target.headings[0]))
                var chevrons = Path()
                for dx in [-0.35, 0.25] {
                    chevrons.move(to: CGPoint(x: dx - 0.3, y: -0.5))
                    chevrons.addLine(to: CGPoint(x: dx + 0.15, y: 0))
                    chevrons.addLine(to: CGPoint(x: dx - 0.3, y: 0.5))
                }
                h.stroke(chevrons, with: .color(Theme.accent.opacity(0.7)),
                         style: StrokeStyle(lineWidth: 0.14, lineCap: .round, lineJoin: .round))
            }
        }
    }

    // MARK: Obstacles

    private static func localContext(_ ctx: GraphicsContext, _ o: Obstacle) -> GraphicsContext {
        var c = ctx
        c.translateBy(x: CGFloat(o.x), y: CGFloat(o.y))
        c.rotate(by: .radians(o.angle))
        return c
    }

    private static func polygonPath(_ points: [Vec2]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: CGPoint(x: first.x, y: first.y))
        for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        path.closeSubpath()
        return path
    }

    private static func drawObstacle(ctx: GraphicsContext, obstacle o: Obstacle) {
        let hw = o.hw, hh = o.hh
        let rect = CGRect(x: -hw, y: -hh, width: hw * 2, height: hh * 2)
        switch o.type {
        case "car":
            drawCarSprite(ctx: ctx, centre: Vec2(x: o.x, y: o.y), angle: o.angle,
                          length: hw * 2, width: hh * 2,
                          vehicleId: o.vehicleId
                              ?? SpriteCache.nearestVehicleId(length: hw * 2, width: hh * 2),
                          tintHex: o.color, shadow: true)
        case "bay":
            drawBay(ctx: localContext(ctx, o), obstacle: o)
        case "curb":
            let c = localContext(ctx, o)
            c.fill(Path(rect), with: .color(Color(red: 0.81, green: 0.79, blue: 0.75)))
            c.stroke(Path(rect), with: .color(Color(red: 0.56, green: 0.54, blue: 0.50)), lineWidth: 0.04)
        case "wall":
            let c = localContext(ctx, o)
            let color = Theme.color(hex: o.color) ?? Color(red: 0.48, green: 0.49, blue: 0.51)
            if let polygon = o.polygon, polygon.count >= 3 {
                // Polygon is in the obstacle's local frame.
                c.fill(polygonPath(polygon), with: .color(color))
            } else {
                c.fill(Path(rect), with: .color(color))
                c.stroke(Path(rect.insetBy(dx: 0.03, dy: 0.03)),
                         with: .color(Theme.shade(hex: o.color, 0.35, fallback: .white)),
                         lineWidth: 0.06)
            }
        case "island":
            let c = localContext(ctx, o)
            c.fill(Path(roundedRect: rect, cornerRadius: 0.6),
                   with: .color(Color(red: 0.81, green: 0.79, blue: 0.75)))
            c.fill(Path(roundedRect: rect.insetBy(dx: 0.2, dy: 0.2), cornerRadius: 0.45),
                   with: .color(Color(red: 0.37, green: 0.54, blue: 0.26)))
        case "hedge":
            let c = localContext(ctx, o)
            let color = Theme.color(hex: o.color) ?? Color(red: 0.18, green: 0.36, blue: 0.15)
            let path = Path(roundedRect: rect, cornerRadius: 0.5)
            c.fill(path, with: .color(color))
            c.stroke(path, with: .color(Theme.shade(hex: o.color, 0.15, fallback: color)), lineWidth: 0.3)
        case "cone":
            drawCone(ctx: localContext(ctx, o), obstacle: o)
        case "barrier":
            drawBarrier(ctx: localContext(ctx, o), obstacle: o)
        case "post":
            let c = localContext(ctx, o)
            c.fill(Path(rect), with: .color(Color(red: 1.0, green: 0.79, blue: 0.16)))
            c.stroke(Path(rect), with: .color(Color(red: 0.13, green: 0.13, blue: 0.13)), lineWidth: 0.08)
            var diag = Path()
            diag.move(to: CGPoint(x: -hw, y: -hh))
            diag.addLine(to: CGPoint(x: hw, y: hh))
            c.stroke(diag, with: .color(Color(red: 0.13, green: 0.13, blue: 0.13)), lineWidth: 0.08)
        case "rect": // scenery passthrough, if the builder emits it
            let c = localContext(ctx, o)
            c.fill(Path(rect), with: .color(Theme.color(hex: o.color) ?? .gray))
        case "line":
            let c = localContext(ctx, o)
            var line = Path()
            line.move(to: CGPoint(x: -hw, y: 0))
            line.addLine(to: CGPoint(x: hw, y: 0))
            c.stroke(line, with: .color(Theme.color(hex: o.color) ?? Theme.paint),
                     style: StrokeStyle(lineWidth: CGFloat(max(0.05, hh * 2)), dash: [0.5, 0.4]))
        case "arrow":
            let c = localContext(ctx, o)
            let k = max(hw, 0.1) / 1.2
            var arrow = Path()
            let pts: [(Double, Double)] = [(-1.2, -0.12), (0.35, -0.12), (0.35, -0.4),
                                           (1.2, 0), (0.35, 0.4), (0.35, 0.12), (-1.2, 0.12)]
            arrow.move(to: CGPoint(x: pts[0].0 * k, y: pts[0].1 * k))
            for p in pts.dropFirst() { arrow.addLine(to: CGPoint(x: p.0 * k, y: p.1 * k)) }
            arrow.closeSubpath()
            c.fill(arrow, with: .color(Theme.paint.opacity(0.75)))
        case "container":
            let c = localContext(ctx, o)
            let color = Theme.color(hex: o.color) ?? Color(red: 0.08, green: 0.40, blue: 0.75)
            c.fill(Path(roundedRect: rect.offsetBy(dx: 0.08, dy: 0.10), cornerRadius: 0.12),
                   with: .color(.black.opacity(0.25)))
            c.fill(Path(rect), with: .color(color))
            // Corrugation ribs along the long axis.
            var ribs = Path()
            var x = -hw + 0.6
            while x < hw - 0.3 {
                ribs.move(to: CGPoint(x: x, y: -hh + 0.08))
                ribs.addLine(to: CGPoint(x: x, y: hh - 0.08))
                x += 0.61
            }
            c.stroke(ribs, with: .color(.black.opacity(0.22)), lineWidth: 0.09)
            c.stroke(Path(rect.insetBy(dx: 0.06, dy: 0.06)),
                     with: .color(.white.opacity(0.35)), lineWidth: 0.07)
        case "platform":
            let c = localContext(ctx, o)
            c.fill(Path(rect), with: .color(Color(red: 0.55, green: 0.57, blue: 0.60)))
            c.stroke(Path(rect.insetBy(dx: 0.08, dy: 0.08)),
                     with: .color(.black.opacity(0.30)), lineWidth: 0.08)
            // Yellow safety edge on the yard side (-y local).
            c.fill(Path(CGRect(x: -hw, y: -hh, width: hw * 2, height: 0.28)),
                   with: .color(Color(red: 0.96, green: 0.72, blue: 0.03)))
            var joints = Path()
            var jx = -hw + 4
            while jx < hw {
                joints.move(to: CGPoint(x: jx, y: -hh))
                joints.addLine(to: CGPoint(x: jx, y: hh))
                jx += 4
            }
            c.stroke(joints, with: .color(.black.opacity(0.18)), lineWidth: 0.06)
        case "shutter":
            let c = localContext(ctx, o)
            c.fill(Path(rect), with: .color(Color(red: 0.69, green: 0.75, blue: 0.78)))
            var slats = Path()
            var sx = -hw + 0.4
            while sx < hw {
                slats.move(to: CGPoint(x: sx, y: -hh))
                slats.addLine(to: CGPoint(x: sx, y: hh))
                sx += 0.4
            }
            c.stroke(slats, with: .color(.black.opacity(0.25)), lineWidth: 0.05)
        case "shelf":
            let c = localContext(ctx, o)
            let color = Theme.color(hex: o.color) ?? Color(red: 0.94, green: 0.42, blue: 0.0)
            c.fill(Path(rect), with: .color(color.opacity(0.85)))
            var uprights = Path()
            var ux = -hw + 1.25
            while ux < hw {
                uprights.move(to: CGPoint(x: ux, y: -hh))
                uprights.addLine(to: CGPoint(x: ux, y: hh))
                ux += 2.5
            }
            c.stroke(uprights, with: .color(.black.opacity(0.35)), lineWidth: 0.12)
            c.stroke(Path(rect), with: .color(.black.opacity(0.30)), lineWidth: 0.06)
        case "tank":
            let c = localContext(ctx, o)
            let r = min(hw, hh)
            c.fill(Path(ellipseIn: CGRect(x: -r + 0.1, y: -r + 0.12,
                                          width: r * 2, height: r * 2)),
                   with: .color(.black.opacity(0.25)))
            c.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
                   with: .color(Theme.color(hex: o.color)
                       ?? Color(red: 0.93, green: 0.94, blue: 0.95)))
            c.stroke(Path(ellipseIn: CGRect(x: -r * 0.72, y: -r * 0.72,
                                            width: r * 1.44, height: r * 1.44)),
                     with: .color(.black.opacity(0.20)), lineWidth: 0.08)
            c.fill(Path(ellipseIn: CGRect(x: -r * 0.16, y: -r * 0.16,
                                          width: r * 0.32, height: r * 0.32)),
                   with: .color(Color(red: 0.55, green: 0.57, blue: 0.60)))
        default:
            break // "bound" and unknown types stay invisible
        }
    }

    /// Painted bay lines: a U open at the aisle end (-x local, the car's
    /// tail side) with the back line at the deep end (+x). Adjacent bays
    /// share side lines, and a parallel column's back lines close the
    /// bay above, so rows read as one painted grid. Solid off-white,
    /// quieter than the dashed amber target.
    private static func drawBay(ctx c: GraphicsContext, obstacle o: Obstacle) {
        let hw = o.hw, hh = o.hh
        var path = Path()
        path.move(to: CGPoint(x: -hw, y: -hh))
        path.addLine(to: CGPoint(x: hw, y: -hh))
        path.addLine(to: CGPoint(x: hw, y: hh))
        path.addLine(to: CGPoint(x: -hw, y: hh))
        let color = Theme.color(hex: o.color) ?? Theme.paint
        c.stroke(path, with: .color(color.opacity(0.8)),
                 style: StrokeStyle(lineWidth: 0.12, lineCap: .square,
                                    lineJoin: .miter))
    }

    private static func drawCone(ctx c: GraphicsContext, obstacle o: Obstacle) {
        let hw = o.hw, hh = o.hh, r = min(hw, hh)
        let color = Theme.color(hex: o.color) ?? Color(red: 0.90, green: 0.32, blue: 0.0)
        let rect = CGRect(x: -hw, y: -hh, width: hw * 2, height: hh * 2)
        c.fill(Path(roundedRect: rect.offsetBy(dx: 0.03, dy: 0.04), cornerRadius: CGFloat(r * 0.25)),
               with: .color(.black.opacity(0.22)))
        c.fill(Path(roundedRect: rect, cornerRadius: CGFloat(r * 0.25)),
               with: .color(Theme.shade(hex: o.color, -0.32, fallback: color)))
        func disc(_ radius: Double, _ fill: Color) {
            c.fill(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
                   with: .color(fill))
        }
        disc(r * 0.8, color)
        disc(r * 0.6, Color(red: 0.96, green: 0.96, blue: 0.96))
        disc(r * 0.4, color)
        disc(r * 0.17, Theme.shade(hex: o.color, 0.3, fallback: color))
    }

    private static func drawBarrier(ctx c: GraphicsContext, obstacle o: Obstacle) {
        let hw = o.hw, hh = o.hh
        let color = Theme.color(hex: o.color) ?? Color(red: 0.78, green: 0.15, blue: 0.16)
        let rect = CGRect(x: -hw, y: -hh, width: hw * 2, height: hh * 2)
        c.fill(Path(roundedRect: rect.offsetBy(dx: 0.04, dy: 0.05), cornerRadius: 0.05),
               with: .color(.black.opacity(0.22)))
        let footW = min(0.22, hw * 0.6)
        let footX = max(0, hw - footW / 2 - 0.12)
        for sign in [-1.0, 1.0] {
            c.fill(Path(roundedRect: CGRect(x: sign * footX - footW / 2, y: -hh - 0.07,
                                            width: footW, height: hh * 2 + 0.14),
                        cornerRadius: 0.04),
                   with: .color(Color(red: 0.22, green: 0.28, blue: 0.31)))
        }
        var board = c
        board.clip(to: Path(roundedRect: rect, cornerRadius: 0.05))
        board.fill(Path(rect), with: .color(Color(red: 0.96, green: 0.96, blue: 0.96)))
        let stripe = 0.28, lean = hh * 2
        var x = -hw - lean
        while x < hw {
            var s = Path()
            s.move(to: CGPoint(x: x, y: hh))
            s.addLine(to: CGPoint(x: x + stripe, y: hh))
            s.addLine(to: CGPoint(x: x + stripe + lean, y: -hh))
            s.addLine(to: CGPoint(x: x + lean, y: -hh))
            s.closeSubpath()
            board.fill(s, with: .color(color))
            x += stripe * 2
        }
        c.stroke(Path(roundedRect: rect, cornerRadius: 0.05),
                 with: .color(Theme.shade(hex: o.color, -0.55, fallback: color)), lineWidth: 0.04)
    }

    private static func drawTree(ctx: GraphicsContext, x: Double, y: Double, r: Double) {
        ctx.fill(Path(ellipseIn: CGRect(x: x + r * 0.25 - r, y: y + r * 0.3 - r,
                                        width: r * 2, height: r * 2)),
                 with: .color(.black.opacity(0.22)))
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                 with: .color(Color(red: 0.18, green: 0.36, blue: 0.15)))
        let seed = abs(sin(x * 12.9898 + y * 78.233)) * 1000
        for i in 0..<5 {
            let a = seed + Double(i) * 1.3
            let cx = x + cos(a) * r * 0.45, cy = y + sin(a) * r * 0.45
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r * 0.45, y: cy - r * 0.45,
                                            width: r * 0.9, height: r * 0.9)),
                     with: .color(Color(red: 0.25, green: 0.48, blue: 0.20)))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.65, y: y - r * 0.65,
                                        width: r * 0.7, height: r * 0.7)),
                 with: .color(Color(red: 0.63, green: 0.82, blue: 0.47).opacity(0.35)))
    }

    // MARK: Cars

    /// Sprite nose points up in the asset; world angle 0 faces +x, so rotate
    /// by angle + 90°. Drawn length = car length, width = width/spriteBodyFrac
    /// (image includes mirrors) — identical to web spriteDrawSize.
    private static func drawCarSprite(ctx: GraphicsContext, centre: Vec2, angle: Double,
                                      length: Double, width: Double, vehicleId: String,
                                      tintHex: String?, shadow: Bool,
                                      fracOverride: Double? = nil,
                                      opacity: Double = 1) {
        let frac = fracOverride ?? Vehicles.byId(vehicleId).spriteBodyFrac
        let drawW = width / max(0.5, frac)
        var c = ctx
        c.opacity = opacity
        c.translateBy(x: CGFloat(centre.x), y: CGFloat(centre.y))
        c.rotate(by: .radians(angle + .pi / 2))
        let rect = CGRect(x: -drawW / 2, y: -length / 2, width: drawW, height: length)
        if shadow, let silhouette = SpriteCache.shared.image(vehicleId: vehicleId, tintHex: "#000000") {
            var sh = c
            sh.opacity = 0.32
            sh.draw(Image(uiImage: silhouette), in: rect.offsetBy(dx: 0.09, dy: 0.11))
        }
        if let sprite = SpriteCache.shared.image(vehicleId: vehicleId, tintHex: tintHex) {
            c.draw(Image(uiImage: sprite), in: rect)
        } else {
            drawVectorCar(ctx: c, length: length, width: width, tintHex: tintHex)
        }
    }

    /// Fallback when a sprite asset is missing (asset lane still generating).
    private static func drawVectorCar(ctx c: GraphicsContext, length: Double,
                                      width: Double, tintHex: String?) {
        // Local frame here: x across, y along (nose at -y).
        let body = Theme.color(hex: tintHex) ?? Color(red: 0.96, green: 0.96, blue: 0.97)
        let rect = CGRect(x: -width / 2, y: -length / 2, width: width, height: length)
        c.fill(Path(roundedRect: rect, cornerRadius: CGFloat(width * 0.22)), with: .color(body))
        c.stroke(Path(roundedRect: rect, cornerRadius: CGFloat(width * 0.22)),
                 with: .color(.black.opacity(0.35)), lineWidth: 0.04)
        let cabin = CGRect(x: -width * 0.38, y: -length * 0.18, width: width * 0.76, height: length * 0.42)
        c.fill(Path(roundedRect: cabin, cornerRadius: CGFloat(width * 0.16)),
               with: .color(Color(red: 0.10, green: 0.13, blue: 0.18)))
        for sign in [-1.0, 1.0] {
            c.fill(Path(ellipseIn: CGRect(x: sign * (width / 2 - 0.30) - 0.11,
                                          y: -length / 2 + 0.05, width: 0.22, height: 0.16)),
                   with: .color(Color(red: 1.0, green: 0.95, blue: 0.81)))
            c.fill(Path(roundedRect: CGRect(x: sign * (width / 2 - 0.42) - 0.14,
                                            y: length / 2 - 0.16, width: 0.28, height: 0.12),
                        cornerRadius: 0.04),
                   with: .color(Color(red: 0.65, green: 0.11, blue: 0.11)))
        }
    }

    private static func drawPlayerCar(ctx: GraphicsContext, snapshot s: SceneSnapshot) {
        let v = s.vehicle
        // Brake / reverse light glow behind the car (web lamp cues).
        if s.braking || s.reversing {
            var c = ctx
            c.translateBy(x: CGFloat(s.carCentre.x), y: CGFloat(s.carCentre.y))
            c.rotate(by: .radians(s.carAngle))
            let hl = v.length / 2, hw = v.width / 2
            for sign in [-1.0, 1.0] {
                let lamp = CGPoint(x: -hl - 0.05, y: sign * (hw - 0.30))
                let glow = s.braking ? Color(red: 1, green: 0.16, blue: 0.16).opacity(0.30)
                                     : Color.white.opacity(0.28)
                c.fill(Path(ellipseIn: CGRect(x: lamp.x - 0.45, y: lamp.y - 0.45,
                                              width: 0.9, height: 0.9)), with: .color(glow))
                c.fill(Path(ellipseIn: CGRect(x: lamp.x - 0.13, y: lamp.y - 0.13,
                                              width: 0.26, height: 0.26)),
                       with: .color(s.braking ? Color(red: 1, green: 0.18, blue: 0.18)
                                              : .white.opacity(0.92)))
            }
        }
        // Semi: the box overlaps the tractor's rear axles (kingpin
        // inset). Drawing the tractor on top put its rear tyres
        // over the box front, reading as wheels pasted on the
        // trailer. Instead the box goes on top at 92% opacity:
        // the overlap zone shows the tractor structure ghosting
        // through the box front, like the real fifth-wheel area
        // tucked under the trailer. Small trailer has no overlap
        // (drawbar gap) and keeps trailer-under-tractor order.
        let semiOverlap = (v.trailer?.frontAheadOfHitch ?? -1) >= 0
        if semiOverlap {
            drawCarSprite(ctx: ctx, centre: s.carCentre, angle: s.carAngle,
                          length: v.length, width: v.width,
                          vehicleId: v.spriteId, tintHex: nil, shadow: true)
        }
        if let trailer = v.trailer, let tc = s.trailerCentre {
            if let hitch = s.hitchPoint, trailer.frontAheadOfHitch < 0 {
                var bar = Path()
                bar.move(to: CGPoint(x: hitch.x, y: hitch.y))
                bar.addLine(to: CGPoint(
                    x: tc.x + trailer.spriteLength / 2 * cos(s.trailerAngle),
                    y: tc.y + trailer.spriteLength / 2 * sin(s.trailerAngle)))
                ctx.stroke(bar, with: .color(Color(white: 0.25)),
                           lineWidth: 0.09)
            }
            drawCarSprite(ctx: ctx, centre: tc, angle: s.trailerAngle,
                          length: trailer.spriteLength,
                          width: trailer.bodyWidth,
                          vehicleId: trailer.spriteId,
                          tintHex: nil, shadow: !semiOverlap,
                          fracOverride: trailer.spriteBodyFrac,
                          opacity: semiOverlap ? 0.92 : 1)
        }
        if !semiOverlap {
            drawCarSprite(ctx: ctx, centre: s.carCentre, angle: s.carAngle,
                          length: v.length, width: v.width,
                          vehicleId: v.spriteId, tintHex: nil, shadow: true)
        }
    }

    // MARK: Overlays

    private static func drawPredicted(ctx: GraphicsContext, snapshot s: SceneSnapshot) {
        // Trailer swept lines (tail corners + axle) in amber, under
        // the tractor tyre paths.
        if s.predictedTrailerPath.count > 1 {
            for wheel in 0..<4 {
                var path = Path()
                var started = false
                for sample in s.predictedTrailerPath where sample.count > wheel {
                    let p = CGPoint(x: sample[wheel].x, y: sample[wheel].y)
                    if started { path.addLine(to: p) } else { path.move(to: p); started = true }
                }
                ctx.stroke(path, with: .color(Color.orange.opacity(0.65)),
                           style: StrokeStyle(lineWidth: 0.08, lineCap: .round,
                                              lineJoin: .round,
                                              dash: [0.3, 0.18]))
            }
        }
        guard s.predictedPath.count > 1 else { return }
        for wheel in 0..<4 {
            var path = Path()
            var started = false
            for sample in s.predictedPath where sample.count > wheel {
                let p = CGPoint(x: sample[wheel].x, y: sample[wheel].y)
                if started { path.addLine(to: p) } else { path.move(to: p); started = true }
            }
            ctx.stroke(path, with: .color(Theme.accent.opacity(0.55)),
                       style: StrokeStyle(lineWidth: 0.07, lineCap: .round, lineJoin: .round,
                                          dash: [0.22, 0.16]))
        }
    }

    private static func sensorColor(_ d: Double) -> Color {
        if d < 0.3 { return Color(red: 0.96, green: 0.26, blue: 0.21) }
        if d < 0.6 { return Color(red: 1.0, green: 0.60, blue: 0.0) }
        if d < 1.0 { return Color(red: 1.0, green: 0.92, blue: 0.23) }
        return Color(red: 0.55, green: 0.76, blue: 0.29)
    }

    /// Sensor arcs (web drawSensorArcs): sensors = [front L/C/R, rear L/C/R],
    /// zone spans -62...-22 / -19...19 / 22...62 degrees, bars = level.
    private static func drawSensorArcs(ctx: GraphicsContext, snapshot s: SceneSnapshot) {
        guard s.sensors.count >= 6 else { return }
        let spans: [(Double, Double)] = [(-62, -22), (-19, 19), (22, 62)]
        for side in 0..<2 {
            // Rear arcs sit on the trailer tail when articulated.
            let rear = side == 1 && s.trailerCentre != nil
            var c = ctx
            let centre = rear ? s.trailerCentre! : s.carCentre
            c.translateBy(x: CGFloat(centre.x), y: CGFloat(centre.y))
            c.rotate(by: .radians(rear ? s.trailerAngle : s.carAngle))
            let hl = (rear ? s.vehicle.judgedLength : s.vehicle.length) / 2
            let dir = side == 0 ? 1.0 : -1.0
            let cx = dir * (hl - 1.2)
            for i in 0..<3 {
                let range = s.vehicle.vehicleClass == .large ? 2.5 : 1.5
                guard let d = s.sensors[side * 3 + i], d < range else { continue }
                var a0 = spans[i].0 * .pi / 180, a1 = spans[i].1 * .pi / 180
                if dir < 0 { (a0, a1) = (.pi - a1, .pi - a0) }
                let bars = SoundEngine.sensorLevel(d)
                for bar in 0..<bars {
                    var arc = Path()
                    arc.addArc(center: CGPoint(x: cx, y: 0), radius: CGFloat((s.vehicle.vehicleClass == .large ? 2.0 : 1.55) + Double(bar) * 0.18),
                               startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                    var cc = c
                    cc.opacity = 0.85
                    cc.stroke(arc, with: .color(sensorColor(d)), lineWidth: 0.12)
                }
            }
        }
    }

    private static func drawCrashMarkers(ctx: GraphicsContext, snapshot s: SceneSnapshot) {
        for marker in s.crashMarkers {
            let life = max(0, 1 - marker.age / 1.2)
            guard life > 0 else { continue }
            let pulse = 0.5 + 0.5 * sin((s.time - marker.age) * 8 + marker.age * 8)
            var c = ctx
            c.opacity = life
            let r1 = 0.45 + pulse * 0.15
            c.fill(Path(ellipseIn: CGRect(x: marker.position.x - r1, y: marker.position.y - r1,
                                          width: r1 * 2, height: r1 * 2)),
                   with: .color(Color(red: 0.96, green: 0.26, blue: 0.21).opacity(0.28)))
            for (r, w) in [(0.55 + pulse * 0.2, 0.12), (0.85 + pulse * 0.3, 0.05)] {
                c.stroke(Path(ellipseIn: CGRect(x: marker.position.x - r,
                                                y: marker.position.y - r,
                                                width: r * 2, height: r * 2)),
                         with: .color(Color(red: 0.96, green: 0.26, blue: 0.21)), lineWidth: CGFloat(w))
            }
        }
    }
}

// MARK: - Level thumbnail (static Canvas, web renderPreview equivalent)

/// Rendered-thumbnail cache. Drawing a thumbnail cold is the expensive
/// part of first entering level select: full scene Canvas + first-time
/// tinted parked-car sprites (full-size multiply renders) + first sprite
/// decode, times every visible card, all inside the navigation
/// transition. Rendering each thumbnail once to an image (prewarmed from
/// the home screen, see MainMenuView) makes level select a plain image
/// grid; re-entry and scrolling never redraw a scene.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 64
    }

    private func key(level: Level, vehicle: Vehicle) -> NSString {
        // updatedAt changes on every custom-level save; item count guards
        // same-timestamp edits. Built-ins are immutable.
        "\(level.id)|\(level.updatedAt ?? "")|\(level.items.count)|\(vehicle.id)" as NSString
    }

    func cached(level: Level, vehicle: Vehicle) -> UIImage? {
        cache.object(forKey: key(level: level, vehicle: vehicle))
    }

    /// Render (or fetch) the thumbnail image. 512×384 px matches the
    /// largest card at retina-ish density without paying full 3×.
    @discardableResult
    func render(level: Level, vehicle: Vehicle) -> UIImage? {
        let key = key(level: level, vehicle: vehicle)
        if let hit = cache.object(forKey: key) { return hit }
        let renderer = ImageRenderer(content:
            LevelThumbnailCanvas(level: level, vehicle: vehicle)
                .frame(width: 512, height: 384))
        renderer.scale = 1
        guard let image = renderer.uiImage else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Warm the sprite/tint caches a thumbnail (and the game) will need,
    /// so first decode + shadow silhouette don't land on a transition.
    func prewarmSprites(vehicle: Vehicle) {
        _ = SpriteCache.shared.image(vehicleId: vehicle.id, tintHex: nil)
        _ = SpriteCache.shared.image(vehicleId: vehicle.id, tintHex: "#000000")
    }
}

/// The raw scene Canvas; only built when a thumbnail actually renders,
/// so cached cards never pay ScenarioBuilder either.
private struct LevelThumbnailCanvas: View {
    let level: Level
    let vehicle: Vehicle

    var body: some View {
        Canvas { context, size in
            var snapshot = SceneSnapshot(
                level: level,
                scenario: ScenarioBuilder.build(level, vehicle: vehicle),
                vehicle: vehicle,
                carCentre: Vec2(x: level.start.x, y: level.start.y),
                carAngle: level.start.angle)
            snapshot.setTrailerAtStart()
            SceneRenderer.draw(context: context, size: size, snapshot: snapshot,
                               viewport: CGRect(origin: .zero, size: size))
        }
    }
}

struct LevelThumbnail: View {
    let level: Level
    let vehicle: Vehicle
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                // Not prewarmed (e.g. custom level): asphalt placeholder
                // for a frame, render off the transition, then swap in.
                Theme.asphaltDeep
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: "\(level.id)|\(level.updatedAt ?? "")|\(vehicle.id)") {
            if let hit = ThumbnailCache.shared.cached(level: level, vehicle: vehicle) {
                image = hit
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            image = ThumbnailCache.shared.render(level: level, vehicle: vehicle)
        }
    }
}
