import Foundation
import Observation

/// The church's stage display controller (a separate program on this Mac that drives the stage TV) can tell this app
/// where its stage page is and how the TV is doing, by writing `stage-display.json` into this app's support folder:
///
///     {"stage_url": "http://127.0.0.1:8787/stage?k=…", "events_url": "http://127.0.0.1:8786/api/events", "token": "…"}
///
/// With it, Show mode's Stage tile shows that page (exactly what the TV shows) and the TV's real state instead of this
/// app's own stage layout. Without it nothing changes. The link listens to the controller's push stream for status
/// events (sent only when something changes) and reconnects by itself.
@MainActor @Observable
public final class StageDisplayLink {
    public static let shared = StageDisplayLink()

    public enum Power: String, Sendable { case on, standby, unreachable, unknown }

    /// The stage page to show in the tile, or nil when no controller is set up.
    public private(set) var stageURL: URL?
    public private(set) var power: Power = .unknown
    /// The page the TV reports it is showing ("stage" for the stage page).
    private var showing: String?
    public private(set) var dark = false
    /// The push stream is connected (the controller is running).
    public private(set) var connected = false
    /// Counts connections to the controller, so the tile reloads its page after the controller restarts instead of
    /// keeping the error page it got while the controller was down.
    public private(set) var connection = 0

    public var configured: Bool { stageURL != nil }

    /// The TV is on and showing the stage page. Only while connected: a lost controller never leaves the tile LIVE.
    public var showingStage: Bool { Self.onAir(connected: connected, power: power, showing: showing) }

    /// A few words for the tile's label.
    public var label: String {
        guard connected else { return "controller off" }
        switch power {
        case .on: return dark ? "TV on · dark" : (showingStage ? "TV on" : "TV on · not showing")
        case .standby: return "TV off"
        case .unreachable: return "TV not found"
        case .unknown: return "checking…"
        }
    }

    private var task: Task<Void, Never>?
    private struct Config: Decodable { let stage_url: String; let events_url: String; let token: String }
    private struct Status: Decodable { let power: String; let showing: String?; let dark: Bool? }

    /// The controller's stream gets its own session: nothing cached or stored, and no cookies shared with the app.
    private static let session = URLSession(configuration: .ephemeral)

    private init() {}

    /// Reads the controller's file and starts listening. Safe to call more than once.
    public func start(supportFolder: URL) {
        guard task == nil else { return }
        let file = supportFolder.appendingPathComponent("stage-display.json")
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.cycle(file: file)
            }
        }
    }

    /// Stops listening and forgets the controller (the tile goes back to this app's own stage layout).
    public func stop() {
        task?.cancel()
        task = nil
        stageURL = nil
        lost()
    }

    /// One pass: read the file, listen until the stream ends, then wait before trying again.
    private func cycle(file: URL) async {
        guard let data = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Config.self, from: data),
              let stage = Self.loopbackURL(c.stage_url), let events = Self.loopbackURL(c.events_url) else {
            stageURL = nil
            lost()
            try? await Task.sleep(for: .seconds(10))   // the controller may be set up later
            return
        }
        if stageURL != stage { stageURL = stage }
        await listen(events, token: c.token)
        lost()
        try? await Task.sleep(for: .seconds(3))
    }

    private func lost() {
        connected = false
        power = .unknown
        showing = nil
        dark = false
    }

    private func listen(_ url: URL, token: String) async {
        var req = URLRequest(url: url)
        req.setValue(token, forHTTPHeaderField: "X-Local-Token")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 40   // the controller sends a heartbeat every 15 s
        do {
            let (bytes, response) = try await Self.session.bytes(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                bytes.task.cancel()   // don't leave the refused request open
                return
            }
            connected = true
            connection &+= 1
            var event = "message"
            for try await line in bytes.lines {
                guard let (field, value) = Self.eventField(line) else { continue }
                if field == "event" {
                    event = value
                } else if field == "data" {
                    if event == "status", let s = try? JSONDecoder().decode(Status.self, from: Data(value.utf8)) {
                        power = Power(rawValue: s.power) ?? .unknown
                        showing = s.showing
                        dark = s.dark ?? false
                    }
                    event = "message"
                }
            }
        } catch {}
    }

    // MARK: Rules (pure, for the self-tests)

    /// Whether the tile is LIVE: connected, TV on and showing the stage page.
    public static func onAir(connected: Bool, power: Power, showing: String?) -> Bool {
        connected && power == .on && showing == "stage"
    }

    /// The URL if it is http(s) on this Mac (127.0.0.1, ::1 or localhost), nil otherwise. The controller runs on the
    /// same Mac; anything else in the file is refused, so the token is never sent and no outside page is shown.
    public static func loopbackURL(_ s: String) -> URL? {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = u.host?.lowercased() else { return nil }
        return ["127.0.0.1", "::1", "[::1]", "localhost"].contains(host) ? u : nil
    }

    /// One line of an event stream as (field, value): "event: status" → ("event", "status"). A single space after
    /// the colon is optional, as the event-stream format allows; comments (":…") and blank lines give nil.
    public static func eventField(_ line: String) -> (String, String)? {
        guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return nil }
        var value = line[line.index(after: colon)...]
        if value.first == " " { value = value.dropFirst() }
        return (String(line[..<colon]), String(value))
    }
}
