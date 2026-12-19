import SwiftUI
import UIKit

/// Full-screen canvases ignore the safe area, but their controls must
/// still clear the camera cutout, status bar and home indicator.
@MainActor
enum WindowMetrics {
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
