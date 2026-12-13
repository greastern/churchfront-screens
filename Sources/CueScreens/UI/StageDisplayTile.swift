import SwiftUI
import WebKit

/// The stage display controller's own stage page, shown live in Show mode's Stage tile, so the tile is exactly what
/// the stage TV shows (lyrics, timer, messages). Display only: it takes no clicks.
struct StageDisplayPage: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = PassiveWebView(frame: .zero, configuration: config)
        view.underPageBackgroundColor = .black   // no white flash on the tile while the page loads
        view.load(URLRequest(url: url))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if view.url?.absoluteString != url.absoluteString { view.load(URLRequest(url: url)) }
    }

    /// Lets clicks and scrolls fall through to the tile (its context menu), so the page never takes focus.
    final class PassiveWebView: WKWebView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
