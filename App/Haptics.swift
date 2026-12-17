import UIKit

/// Button-press haptic strength, chosen in Settings. `off` silences
/// button feedback only; collision/sensor/success stay under the
/// master haptics switch.
enum ButtonHapticsLevel: String, CaseIterable, Identifiable {
    case off
    case light
    case medium
    case strong
    var id: String { rawValue }
}

/// Collision / sensor / success feedback. Intensity tiers mirror impact speed:
/// a gentle kerb kiss should not feel like a wall slam.
@MainActor
final class Haptics {
    static let shared = Haptics()

    var enabled = true
    /// Button-tap feedback strength; only matters while `enabled`.
    var buttonLevel: ButtonHapticsLevel = .medium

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

    /// Button press feedback, distinct from uiTap's selection tick.
    /// Gated by the master switch; the level picks both generator
    /// style and intensity so the four settings feel clearly apart:
    /// light = .light @ 0.35, medium = .medium @ 0.65,
    /// strong = .heavy @ 1.0.
    func buttonTap() {
        guard enabled else { return }
        switch buttonLevel {
        case .off:
            return
        case .light:
            light.impactOccurred(intensity: 0.35)
            light.prepare()
        case .medium:
            medium.impactOccurred(intensity: 0.65)
            medium.prepare()
        case .strong:
            heavy.impactOccurred(intensity: 1.0)
            heavy.prepare()
        }
    }

    func uiTap() {
        guard enabled else { return }
        selection.selectionChanged()
        selection.prepare()
    }
}
