import UIKit

/// Collision / sensor / success feedback. Intensity tiers mirror impact speed:
/// a gentle kerb kiss should not feel like a wall slam.
@MainActor
final class Haptics {
    static let shared = Haptics()

    var enabled = true
    /// Button-tap feedback sub-switch; only matters while `enabled`.
    var buttonEnabled = true

    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let notification = UINotificationFeedbackGenerator()
    private let selection = UISelectionFeedbackGenerator()
    private var lastSensorTick: Date = .distantPast

    private init() {}

    func prepare() {
        guard enabled else { return }
        light.prepare(); medium.prepare(); heavy.prepare(); notification.prepare()
    }

    /// intensity: impact speed in m/s (GameEvent.crash payload).
    func crash(intensity: Double) {
        guard enabled else { return }
        switch intensity {
        case ..<0.6:
            light.impactOccurred(intensity: 0.45)
        case ..<1.4:
            medium.impactOccurred(intensity: 0.7)
        case ..<2.6:
            heavy.impactOccurred(intensity: 0.9)
        default:
            rigid.impactOccurred(intensity: 1.0)
            heavy.impactOccurred(intensity: 1.0)
        }
        prepare()
    }

    /// Parking-sensor tick; only the urgent steps buzz, throttled so the
    /// continuous zone does not turn into a vibrator.
    func sensorTick(level: Int) {
        guard enabled, level >= 3 else { return }
        let now = Date()
        let minGap = level >= 4 ? 0.45 : 0.8
        guard now.timeIntervalSince(lastSensorTick) >= minGap else { return }
        lastSensorTick = now
        selection.selectionChanged()
        selection.prepare()
    }

    func stageComplete() {
        guard enabled else { return }
        medium.impactOccurred(intensity: 0.8)
        prepare()
    }

    func success() {
        guard enabled else { return }
        notification.notificationOccurred(.success)
        prepare()
    }

    /// Editor placement / snap feedback (light, respects the setting).
    func editorTick() {
        guard enabled else { return }
        light.impactOccurred(intensity: 0.35)
        light.prepare()
    }

    /// Button press feedback: a light impact, distinct from uiTap's
    /// selection tick. Gated by the master switch and the button
    /// sub-switch, so either one off silences buttons only / all.
    func buttonTap() {
        guard enabled, buttonEnabled else { return }
        light.impactOccurred(intensity: 0.55)
        light.prepare()
    }

    func uiTap() {
        guard enabled else { return }
        selection.selectionChanged()
        selection.prepare()
    }
}
