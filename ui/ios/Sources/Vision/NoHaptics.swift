#if os(visionOS)
import UIKit

// Apple Vision Pro has no haptic engine. These shadow UIKit's (unavailable there)
// so the many tap-feedback call sites stay platform-blind.

final class UIImpactFeedbackGenerator {
    enum FeedbackStyle { case light, medium, heavy, soft, rigid }
    init(style: FeedbackStyle = .medium) {}
    func prepare() {}
    func impactOccurred() {}
    func impactOccurred(intensity: CGFloat) {}
}

final class UISelectionFeedbackGenerator {
    func prepare() {}
    func selectionChanged() {}
}

final class UINotificationFeedbackGenerator {
    enum FeedbackType { case success, warning, error }
    func prepare() {}
    func notificationOccurred(_ type: FeedbackType) {}
}
#endif
