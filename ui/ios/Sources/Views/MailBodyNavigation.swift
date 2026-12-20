import Foundation
import WebKit

/// What the mail body web view does with a navigation. The body is loaded once with
/// `loadHTMLString(_, baseURL: nil)` (about:blank) and never moves: a mail must not
/// take the view to another page by a form, a refresh tag or a redirect.
enum MailBodyNavigation {
    enum Decision: Equatable { case allow, cancel, openOutside }

    /// Schemes a tapped link hands to the system.
    private static let outside: Set<String> = ["http", "https", "mailto", "tel", "sms", "facetime"]

    static func decide(type: WKNavigationType, url: URL?) -> Decision {
        // The injected document itself, or an #anchor inside it.
        let own = url.map { $0.absoluteString.lowercased().split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first == "about:blank" } ?? false
        switch type {
        case .linkActivated:
            if let scheme = url?.scheme?.lowercased(), outside.contains(scheme) { return .openOutside }
            return own ? .allow : .cancel
        case .other:
            return own ? .allow : .cancel
        default:
            return .cancel   // form posts, reloads, back/forward
        }
    }
}
