import SwiftUI

// Liquid Glass for the control layer (toolbars, floating controls, panel headers, popovers) on macOS 26 and later.
// Content (slides, video, outputs, the stage display) never gets glass: it stays opaque and true to color.
// Before macOS 26 every modifier here draws the fallback, so older Macs keep the flat look and pay no blur cost.
// Screens adopt glass with one modifier at the call site, keeping changes to shared files small.

public enum SignalGlass {
    /// Whether this Mac draws Liquid Glass.
    public static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
}

public extension View {
    /// A group of controls on one glass capsule (or a rounded rectangle, given a corner radius).
    /// `tint` colors the glass (use it only for the one primary action); `interactive` makes it react to the pointer.
    @ViewBuilder
    func glassGroup(fallback: Color = .clear, cornerRadius: CGFloat? = nil, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let glass = Self.glass(tint: tint, interactive: interactive)
            if let r = cornerRadius {
                self.glassEffect(glass, in: RoundedRectangle(cornerRadius: r, style: .continuous))
            } else {
                self.glassEffect(glass, in: Capsule())
            }
        } else if let r = cornerRadius {
            self.background(fallback, in: RoundedRectangle(cornerRadius: r, style: .continuous))
        } else {
            self.background(fallback, in: Capsule())
        }
    }

    @available(macOS 26.0, *)
    private static func glass(tint: Color?, interactive: Bool) -> Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }
}

/// Glass groups placed close together blend and morph as one surface (a GlassEffectContainer); before macOS 26,
/// just the content.
public struct GlassCluster<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}
