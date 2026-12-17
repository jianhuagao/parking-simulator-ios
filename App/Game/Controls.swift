import SwiftUI

/// Press-and-hold surface: reports held state for as long as a finger is down.
/// DragGesture(minimumDistance: 0) gives immediate touch-down/up without the
/// delay or cancellation behaviour of Button for driving controls.
/// simultaneousGesture so steering + pedals can be held by different fingers
/// at once; @GestureState resets on gesture cancellation (system gesture,
/// incoming call…) which onChange turns into a reliable release.
struct HoldButton<Content: View>: View {
    var accessibilityLabel: LocalizedStringKey
    var onHeldChange: (Bool) -> Void
    @ViewBuilder var content: (Bool) -> Content
    @State private var held = false
    @GestureState private var pressing = false

    var body: some View {
        content(held)
            .contentShape(.rect)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($pressing) { _, state, _ in state = true }
                    .onChanged { _ in
                        if !held { held = true; onHeldChange(true) }
                    }
                    .onEnded { _ in release() }
            )
            .onChange(of: pressing) { _, isPressing in
                if !isPressing { release() }
            }
            .onDisappear { release() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("a11y.holdHint")
            .accessibilityAddTraits(.isButton)
    }

    private func release() {
        if held { held = false; onHeldChange(false) }
    }
}

/// Draggable steering wheel. Rotation is accumulated from touch angle around
/// the hub and clamped to ±GameSession.wheelLock; the session springs it
/// back to centre on release.
struct SteeringWheel: View {
    @Bindable var session: GameSession
    var diameter: CGFloat = 148
    @State private var lastTouchAngle: Double?
    @GestureState private var dragging = false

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
            .rotationEffect(.radians(session.wheelAngle))
            Circle()
                .fill(Theme.paint.opacity(0.92))
                .frame(width: diameter * 0.30, height: diameter * 0.30)
            Image(systemName: "steeringwheel")
                .font(.system(size: diameter * 0.17, weight: .semibold))
                .foregroundStyle(Theme.asphaltDeep)
        }
        .frame(width: diameter, height: diameter)
        .glassPanel(cornerRadius: diameter / 2, interactive: true)
        .contentShape(.circle)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { value in
                    let centre = CGPoint(x: diameter / 2, y: diameter / 2)
                    let angle = atan2(value.location.y - centre.y,
                                      value.location.x - centre.x)
                    session.wheelDragging = true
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
                .onEnded { _ in endDrag() }
        )
        .onChange(of: dragging) { _, isDragging in
            if !isDragging { endDrag() } // gesture cancelled by the system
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
    var buttonSize: CGFloat = 76

    var body: some View {
        HStack(spacing: 14) {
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
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(held ? Theme.asphaltDeep : Theme.paint)
                .frame(width: buttonSize, height: buttonSize)
                .background(Circle().fill(held ? Theme.accent : .clear))
                .glassPanel(cornerRadius: buttonSize / 2, interactive: true,
                            tint: held ? Theme.accent : nil)
                .scaleEffect(held ? 0.94 : 1)
        }
    }
}

/// Vertical pedal (gas / brake-reverse), pressed state fills with its tint.
struct PedalButton: View {
    var titleKey: LocalizedStringKey
    var systemImage: String
    var tint: Color
    var accessibilityLabel: LocalizedStringKey
    var onHeldChange: (Bool) -> Void

    var body: some View {
        HoldButton(accessibilityLabel: accessibilityLabel, onHeldChange: onHeldChange) { held in
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.title2.weight(.bold))
                Text(titleKey)
                    .font(.subheadline.weight(.bold))
            }
            .foregroundStyle(held ? .white : Theme.paint)
            .frame(width: 76, height: 118)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(tint.opacity(held ? 0.85 : 0.22))
            )
            .glassPanel(cornerRadius: 22, interactive: true, tint: tint)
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
