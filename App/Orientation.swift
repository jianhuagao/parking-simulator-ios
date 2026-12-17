import SwiftUI
import UIKit

/// Interface-orientation control for screens that only work in one
/// orientation (the level editor is landscape-only on iPhone).
///
/// SwiftUI has no orientation API, so this uses the standard UIKit route:
/// an app delegate vends `supportedInterfaceOrientationsFor`, the editor
/// narrows the mask on appear and restores it on disappear, and
/// `UIWindowScene.requestGeometryUpdate` (iOS 16+) asks the system to
/// rotate now. Limits: if the user has rotation lock on, the geometry
/// request is refused and the interface stays portrait — the editor
/// detects that and shows a "rotate to edit" prompt instead of a
/// squeezed layout. On iPad we never force (portrait is roomy enough).
@MainActor
enum OrientationLock {
    /// Mask vended to UIKit; `.all` outside the editor.
    private(set) static var mask: UIInterfaceOrientationMask = .all

    static var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    /// Editor appeared: landscape only (iPhone), rotate now if allowed.
    static func lockLandscape() {
        guard isPhone else { return }
        mask = .landscape
        apply(preferred: .landscape)
    }

    /// Editor disappeared: back to every orientation. No geometry
    /// request — the next screen supports both, and forcing portrait
    /// would fight a user happily holding the phone sideways.
    static func unlock() {
        guard mask != .all else { return }
        mask = .all
        refreshSupportedOrientations()
    }

    private static func apply(preferred: UIInterfaceOrientationMask) {
        refreshSupportedOrientations()
        guard let scene = windowScene else { return }
        // iOS 16+; deployment target is iOS 26.
        scene.requestGeometryUpdate(
            UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: preferred)
        ) { _ in
            // Refused (rotation lock etc.): the editor's portrait
            // prompt covers this; nothing else to do.
        }
    }

    private static func refreshSupportedOrientations() {
        windowScene?.keyWindow?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    static var windowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first
    }

    /// Live safe-area insets of the key window. Full-screen screens
    /// (game, editor) ignore the safe area for their canvas but must
    /// keep controls clear of the Dynamic Island / status bar / home
    /// indicator; reading the window is reliable in both orientations,
    /// unlike GeometryProxy insets under `ignoresSafeArea()`.
    static var safeAreaInsets: EdgeInsets {
        guard let insets = windowScene?.keyWindow?.safeAreaInsets else {
            return EdgeInsets()
        }
        return EdgeInsets(top: insets.top, leading: insets.left,
                          bottom: insets.bottom, trailing: insets.right)
    }
}

/// Vends the current orientation mask to UIKit.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        // Called on the main thread by UIKit.
        MainActor.assumeIsolated { OrientationLock.mask }
    }
}
