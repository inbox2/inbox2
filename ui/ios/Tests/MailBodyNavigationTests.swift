import XCTest
import WebKit

/// The mail body web view stays on its injected document
/// (Sources/Views/MailBodyNavigation.swift).
final class MailBodyNavigationTests: XCTestCase {
    private func decide(_ type: WKNavigationType, _ url: String?) -> MailBodyNavigation.Decision {
        MailBodyNavigation.decide(type: type, url: url.flatMap(URL.init(string:)))
    }

    func testTheInjectedDocumentLoads() {
        XCTAssertEqual(decide(.other, "about:blank"), .allow)
        XCTAssertEqual(decide(.linkActivated, "about:blank#terms"), .allow)
    }

    func testATappedLinkOpensOutside() {
        XCTAssertEqual(decide(.linkActivated, "https://orchard.example/offer"), .openOutside)
        XCTAssertEqual(decide(.linkActivated, "mailto:info@orchard.example"), .openOutside)
    }

    func testEverythingElseIsCancelled() {
        XCTAssertEqual(decide(.other, "https://lantern.example/refresh"), .cancel)       // meta refresh, redirect, sub-frame
        XCTAssertEqual(decide(.formSubmitted, "https://lantern.example/post"), .cancel)
        XCTAssertEqual(decide(.formSubmitted, "about:blank"), .cancel)
        XCTAssertEqual(decide(.reload, "about:blank"), .cancel)
        XCTAssertEqual(decide(.backForward, "about:blank"), .cancel)
        XCTAssertEqual(decide(.linkActivated, "data:text/html,<p>x</p>"), .cancel)
        XCTAssertEqual(decide(.linkActivated, "file:///etc/hosts"), .cancel)
        XCTAssertEqual(decide(.other, "about:blankx"), .cancel)
        XCTAssertEqual(decide(.other, nil), .cancel)
    }
}
