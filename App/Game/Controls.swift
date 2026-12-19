import SwiftUI
import UIKit

// MARK: - UIKit multi-touch capture

/// Raw UIKit touch surface for driving controls.
///
/// SwiftUI `DragGesture` proved unreliable here: a single finger holding
/// one pedal (or the wheel) produced no movement — the gesture was
/// swallowed in this overlay/navigation structure, and only a second
/// finger on another control woke input up. UIKit touch delivery has no
/// gesture-recognizer arbitration: each control owns a `TouchCaptureView`,
/// tracks its own touches, and reports down/move/up directly, so gas +
/// steering held by different fingers work independently.
///
/// Behaviour choices:
/// - A touch that slides outside the control keeps holding (UIKit keeps
///   delivering it to the view it started in) until the finger lifts —
///   like a real pedal, no accidental release mid-corner.
/// - Extra fingers on the same control are tracked as a set; the control
///   releases only when the last one lifts or is cancelled.
@MainActor
final class TouchCaptureView: UIView {
    /// Touch location in view coordinates, or nil when released.
    var onTouch: ((CGPoint?) -> Void)?
    private var tracked: [UITouch] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        tracked.append(contentsOf: touches.filter { !tracked.contains($0) })
        report()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let primary = tracked.first, touches.contains(primary) { report() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        tracked.removeAll { touches.contains($0) }
        report()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        tracked.removeAll { touches.contains($0) }
        report()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, !tracked.isEmpty {
            tracked.removeAll()
            onTouch?(nil)
        }
    }

    private func report() {
        if let touch = tracked.first {
            onTouch?(touch.location(in: self))
        } else {
            onTouch?(nil)
        }
    }
}

/// SwiftUI wrapper placing the touch surface over the (non-interactive)
/// visual content of a control.
struct TouchCapture: UIViewRepresentable {
    var onTouch: (CGPoint?) -> Void

    func makeUIView(context: Context) -> TouchCaptureView {
        let view = TouchCaptureView()
        view.onTouch = onTouch
        return view
    }

    func updateUIView(_ view: TouchCaptureView, context: Context) {
        view.onTouch = onTouch
    }

    static func dismantleUIView(_ view: TouchCaptureView, coordinator: ()) {
        view.onTouch?(nil) // never leave a pedal stuck down
        view.onTouch = nil
    }
}

/// Press-and-hold surface: reports held state for as long as a finger is
/// down, via the UIKit touch layer (no DragGesture).
struct HoldButton<Content: View>: View {
    var accessibilityLabel: LocalizedStringKey
    var onHeldChange: (Bool) -> Void
    @ViewBuilder var content: (Bool) -> Content
    @State private var held = false

    var body: some View {
        // Overlay (not ZStack) so the touch layer is sized exactly to
        // the visual content and cannot expand into neighbouring controls.
        content(held)
            .overlay {
                TouchCapture { point in
                    setHeld(point != nil)
                }
            }
        .onDisappear { setHeld(false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("a11y.holdHint")
        .accessibilityAddTraits(.isButton)
    }

    private func setHeld(_ value: Bool) {
        guard held != value else { return }
        held = value
        // One buzz on press (gas / reverse / steer buttons); holding
        // does not repeat, and release stays silent so a quick
        // press-release is a single tap, not a double buzz.
        if value { Haptics.shared.buttonTap() }
        onHeldChange(value)
    }
}

/// Pure steering-wheel visual (rim, spokes, top marker, hub) shared by the
/// draggable control and the small top-right indicator, so both always
/// look identical. `angle` is the wheel rotation in radians.
struct SteeringWheelVisual: View {
    var angle: Double
    var diameter: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Theme.paint.opacity(0.85), lineWidth: diameter * 0.075)
                .background(Circle().fill(.black.opacity(0.18)))
            // Spokes + top marker rotate with the wheel.
            ZStack {
                Capsule()
                    .fill(Theme.paint.opacity(0.85))
                    .frame(width: diameter * 0.86, height: diameter * 0.07)
                Capsule()
                    .fill(Theme.paint.opacity(0.85))
                    .frame(width: diameter * 0.07, height: diameter * 0.46)
                    .offset(y: diameter * 0.23)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: diameter * 0.09, height: diameter * 0.09)
                    .offset(y: -diameter * 0.44)
            }
            .rotationEffect(.radians(angle))
            Circle()
                .fill(Theme.paint.opacity(0.92))
                .frame(width: diameter * 0.30, height: diameter * 0.30)
            Image(systemName: "steeringwheel")
                .font(.system(size: diameter * 0.17, weight: .semibold))
                .foregroundStyle(Theme.asphaltDeep)
        }
        .frame(width: diameter, height: diameter)
        .glassPanel(cornerRadius: diameter / 2)
    }
}

/// Small non-interactive steering-wheel indicator for the HUD top-right.
/// Its own view so per-frame angle changes redraw only this 56pt wheel,
/// not the whole HUD: the angle is read here, never in the parent body.
/// Simple mode: wheel input mirrors the control wheel exactly, buttons
/// map the front-wheel angle onto the same ±wheelLock (±135°) travel.
/// Real mode: both inputs map the steer fraction onto ±486° (1.35 turns
/// each way, 2.7 turns lock-to-lock like a typical family car), so the
/// top marker laps the wheel — display only, the control wheel's own
/// angle mapping is untouched.
struct SteeringWheelIndicator: View {
    var session: GameSession
    var steeringMode: SteeringMode
    var indicatorMode: WheelIndicatorMode = .simple
    var diameter: CGFloat = 56
    /// Extra rotation aligning the wheel with the car body when the
    /// indicator sits on the windshield (near view); 0 top-right.
    var baseRotation: Double = 0

    /// Real-car travel each way from centre: 486° in radians.
    private static let realLock: Double = 2.7 * .pi

    /// Steer as a fraction of full lock, -1...1. Wheel input reads the
    /// control wheel directly (immediate, no steer-rate lag); buttons
    /// read the actual front-wheel angle.
    private var steerFraction: Double {
        switch steeringMode {
        case .wheel:
            return min(1, max(-1, session.wheelAngle / GameSession.wheelLock))
        case .buttons:
            return session.maxSteer > 0
                ? min(1, max(-1, session.displaySteer / session.maxSteer)) : 0
        }
    }

    private var angle: Double {
        switch indicatorMode {
        case .simple:
            // Keep the exact pre-existing behaviour: wheel input shows
            // the control wheel's own angle verbatim.
            return steeringMode == .wheel
                ? session.wheelAngle
                : steerFraction * GameSession.wheelLock
        case .real:
            return steerFraction * Self.realLock
        }
    }

    private var displayAngle: Double { angle + baseRotation }

    var body: some View {
        SteeringWheelVisual(angle: displayAngle, diameter: diameter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Draggable steering wheel. Rotation is accumulated from touch angle around
/// the hub and clamped to ±GameSession.wheelLock; the session springs it
/// back to centre on release.
struct SteeringWheel: View {
    @Bindable var session: GameSession
    var diameter: CGFloat = 148
    @State private var lastTouchAngle: Double?

    var body: some View {
        SteeringWheelVisual(angle: session.wheelAngle, diameter: diameter)
        .overlay {
            // Touch layer covers the whole wheel square, above the visual.
            TouchCapture { point in
                guard let point else { endDrag(); return }
                // Same press feedback as the driving buttons, once at
                // drag start (extra fingers find lastTouchAngle set).
                if !session.wheelDragging { Haptics.shared.buttonTap() }
                let centre = CGPoint(x: diameter / 2, y: diameter / 2)
                session.wheelDragging = true
                // Moving through the hub must not turn a tiny drag into
                // half a revolution. Re-anchor on leaving the dead zone.
                guard hypot(point.x - centre.x, point.y - centre.y) > diameter * 0.10 else {
                    lastTouchAngle = nil
                    return
                }
                let angle = atan2(point.y - centre.y, point.x - centre.x)
                if let last = lastTouchAngle {
                    var delta = angle - last
                    while delta > .pi { delta -= 2 * .pi }
                    while delta < -.pi { delta += 2 * .pi }
                    session.wheelAngle = min(GameSession.wheelLock,
                                             max(-GameSession.wheelLock,
                                                 session.wheelAngle + delta))
                }
                lastTouchAngle = angle
            }
        }
        .onDisappear { endDrag() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("a11y.steeringWheel")
        .accessibilityValue(String(format: String(localized: "a11y.steerDegrees"),
                                   Int((session.wheelAngle / GameSession.wheelLock
                                        * session.vehicle.maxSteerDeg).rounded())))
        .accessibilityAdjustableAction { direction in
            let step = GameSession.wheelLock / 6
            switch direction {
            case .increment:
                session.wheelAngle = min(GameSession.wheelLock, session.wheelAngle + step)
            case .decrement:
                session.wheelAngle = max(-GameSession.wheelLock, session.wheelAngle - step)
            @unknown default:
                break
            }
        }
    }
}

extension SteeringWheel {
    fileprivate func endDrag() {
        lastTouchAngle = nil
        session.wheelDragging = false
    }
}

struct SteerButtons: View {
    @Bindable var session: GameSession
    /// Visual disc diameter. The touch surface is 8pt wider (4pt a
    /// side) than the disc — thumbs kept missing the old 62/72pt
    /// buttons — and the HStack spacing shrinks by the same 8pt, so
    /// the visible gap between discs is unchanged and the row only
    /// grows by the visual enlargement, not the touch margin.
    var buttonSize: CGFloat = 78

    var body: some View {
        HStack(spacing: 6) {
            steerButton(systemImage: "chevron.left", label: "a11y.steerLeft") {
                session.steerLeftHeld = $0
            }
            steerButton(systemImage: "chevron.right", label: "a11y.steerRight") {
                session.steerRightHeld = $0
            }
        }
    }

    private func steerButton(systemImage: String, label: LocalizedStringKey,
                             onHeldChange: @escaping (Bool) -> Void) -> some View {
        HoldButton(accessibilityLabel: label, onHeldChange: onHeldChange) { held in
            Image(systemName: systemImage)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(held ? Theme.asphaltDeep : Theme.paint)
                .frame(width: buttonSize, height: buttonSize)
                .background(Circle().fill(held ? Theme.accent : .clear))
                .glassPanel(cornerRadius: buttonSize / 2,
                            tint: held ? Theme.accent : nil)
                .scaleEffect(held ? 0.94 : 1)
                // Layout/touch frame: HoldButton's touch layer overlays
                // this whole frame, so taps 4pt outside the disc still
                // register. Included in layout (not an overlay spill)
                // so UIKit hit-testing reliably reaches it.
                .frame(width: buttonSize + 8, height: buttonSize + 8)
        }
    }
}

/// Vertical pedal (gas / brake-reverse), pressed state fills with its tint.
struct PedalButton: View {
    var titleKey: LocalizedStringKey
    var systemImage: String
    var tint: Color
    var accessibilityLabel: LocalizedStringKey
    var width: CGFloat = 76
    var onHeldChange: (Bool) -> Void

    var body: some View {
        HoldButton(accessibilityLabel: accessibilityLabel, onHeldChange: onHeldChange) { held in
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.title2.weight(.bold))
                Text(titleKey)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(held ? .white : Theme.paint)
            .frame(width: width, height: 118)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(tint.opacity(held ? 0.85 : 0.22))
            )
            .glassPanel(cornerRadius: 22, tint: tint)
            .scaleEffect(held ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: held)
        }
    }
}

/// Steering angle indicator bar (web HUD): needle position = front-wheel angle.
struct SteerIndicator: View {
    var steer: Double // radians, + = right
    var maxSteer: Double

    var body: some View {
        GeometryReader { geo in
            let frac = maxSteer > 0 ? min(1, max(-1, steer / maxSteer)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.paint.opacity(0.18))
                Capsule().fill(Theme.paint.opacity(0.45))
                    .frame(width: 2)
                    .offset(x: geo.size.width / 2 - 1)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 12, height: 12)
                    .offset(x: (geo.size.width - 12) * CGFloat((frac + 1) / 2))
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
