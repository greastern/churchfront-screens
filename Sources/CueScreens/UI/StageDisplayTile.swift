import SwiftUI
import WebKit
import ChurchfrontKit

/// The stage display controller's own stage page, shown live in Show mode's Stage tile, so the tile is exactly what
/// the stage TV shows (lyrics, timer, messages). Display only: it takes no clicks, plays no sound, opens no windows,
/// stores nothing, and never leaves the controller on this Mac.
struct StageDisplayPage: NSViewRepresentable {
    let url: URL
    /// Changes when the controller (re)connects: the page is loaded again then, so a page that failed while the
    /// controller was down recovers without polling.
    var reloadKey: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all   // a monitor tile never makes sound
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = PassiveWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        view.underPageBackgroundColor = .black   // no white flash on the tile while the page loads
        context.coordinator.load(url, key: reloadKey, in: view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        // Compared with what was asked for, not with view.url: a page that redirects would otherwise reload on
        // every redraw of the tile.
        let c = context.coordinator
        if c.requested != url || c.key != reloadKey { c.load(url, key: reloadKey, in: view) }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private(set) var requested: URL?
        private(set) var key = 0

        func load(_ url: URL, key: Int, in view: WKWebView) {
            requested = url
            self.key = key
            view.load(URLRequest(url: url))
        }

        /// Only pages on this Mac load in the tile; a link or redirect anywhere else is refused.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            let allowed = url.map { StageDisplayLink.loopbackURL($0.absoluteString) != nil || $0.absoluteString == "about:blank" } ?? false
            decisionHandler(allowed ? .allow : .cancel)
        }

        /// The page's process can be ended by the system (memory pressure); load it again rather than show nothing.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if let requested { webView.load(URLRequest(url: requested)) }
        }
    }

    /// Lets clicks and scrolls fall through to the tile (its context menu), so the page never takes focus.
    final class PassiveWebView: WKWebView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
