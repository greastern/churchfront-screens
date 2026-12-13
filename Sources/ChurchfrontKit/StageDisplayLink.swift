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
    /// The TV is on and showing the stage page.
    public private(set) var showingStage = false
    public private(set) var dark = false
    /// The push stream is connected (the controller is running).
    public private(set) var connected = false

    public var configured: Bool { stageURL != nil }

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

    private init() {}

    /// Reads the controller's file and starts listening. Safe to call more than once.
    public func start(supportFolder: URL) {
        guard task == nil else { return }
        task = Task { [weak self] in await self?.run(file: supportFolder.appendingPathComponent("stage-display.json")) }
    }

    private func run(file: URL) async {
        while !Task.isCancelled {
            guard let data = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Config.self, from: data),
                  let stage = URL(string: c.stage_url), let events = URL(string: c.events_url) else {
                stageURL = nil
                connected = false
                try? await Task.sleep(for: .seconds(10))   // the controller may start later
                continue
            }
            stageURL = stage
            await listen(events, token: c.token)
            connected = false
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func listen(_ url: URL, token: String) async {
        var req = URLRequest(url: url)
        req.setValue(token, forHTTPHeaderField: "X-Local-Token")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 40   // the controller sends a heartbeat every 15 s
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            connected = true
            var event = "message"
            for try await line in bytes.lines {
                if line.hasPrefix("event: ") {
                    event = String(line.dropFirst(7))
                } else if line.hasPrefix("data: ") {
                    if event == "status", let s = try? JSONDecoder().decode(Status.self, from: Data(line.dropFirst(6).utf8)) {
                        power = Power(rawValue: s.power) ?? .unknown
                        showingStage = power == .on && s.showing == "stage"
                        dark = s.dark ?? false
                    }
                    event = "message"
                }
            }
        } catch {}
    }
}
