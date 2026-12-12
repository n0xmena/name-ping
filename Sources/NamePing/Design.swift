import AppKit
import SwiftUI

/// Tokens from Design/spec.md §0.
enum Space {
    static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16
    static let s5: CGFloat = 20, s6: CGFloat = 24, s8: CGFloat = 32
}

extension Color {
    static let textTertiary = Color(nsColor: .tertiaryLabelColor)
    static let separatorToken = Color(nsColor: .separatorColor)
    static let groupFill = Color(nsColor: .controlBackgroundColor)
    static let statusOK = Color.green
    static let statusProblem = Color.red
    /// `ping`: light #E8590C, dark #FF8A4C. Only for the unread dot (and the app icon).
    static let ping = Color(nsColor: NSColor(name: "Ping") { appearance in
        appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil
            ? NSColor(srgbRed: 0xFF / 255, green: 0x8A / 255, blue: 0x4C / 255, alpha: 1)
            : NSColor(srgbRed: 0xE8 / 255, green: 0x59 / 255, blue: 0x0C / 255, alpha: 1)
    })
}

/// Grouped box used in onboarding and settings.
struct GroupedBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.groupFill))
    }
}

/// Menu-bar glyphs, drawn from the geometry of Design/assets/menubar-*.svg (18 × 18 pt template
/// images, 1.5 pt round strokes). Drawn in code because NSImage's SVG renderer rasterizes the
/// SVG masks at 1x, which blurs the paused slash and the mentioned knockout on Retina.
enum Glyph: Equatable {
    case listening, paused, mentioned

    var accessibilityLabel: String {
        switch self {
        case .listening: "NamePing, listening"
        case .paused: "NamePing, paused"
        case .mentioned: "NamePing, your name was just mentioned"
        }
    }

    func image(size: CGFloat = 18) -> NSImage {
        let glyph = self
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.scaleBy(x: rect.width / 18, y: rect.height / 18)
            cg.setStrokeColor(NSColor.black.cgColor)
            cg.setFillColor(NSColor.black.cgColor)
            cg.setLineWidth(1.5)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            switch glyph {
            case .listening:
                cg.addPath(Self.bubble)
                cg.strokePath()
                Self.strokeBars(cg, [(6.5, 6.5, 9), (9, 5, 10.5), (11.5, 6, 9.5)])
            case .paused:
                cg.addPath(Self.bubble)
                cg.strokePath()
                // Knock a 4 pt gap out of the bubble along the slash, then draw the slash.
                cg.setBlendMode(.clear)
                cg.setLineWidth(4)
                cg.setLineCap(.butt)
                Self.line(cg, from: (2.5, 1.5), to: (16, 16.5))
                cg.setBlendMode(.normal)
                cg.setLineWidth(1.5)
                cg.setLineCap(.round)
                Self.line(cg, from: (2.5, 1.5), to: (16, 16.5))
            case .mentioned:
                cg.addPath(Self.bubble)
                cg.fillPath()
                cg.addPath(Self.bubble)
                cg.strokePath()
                cg.setBlendMode(.clear)
                Self.strokeBars(cg, [(6.5, 6.25, 9.25), (9, 4.5, 11), (11.5, 5.5, 10)])
                cg.setBlendMode(.normal)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityLabel
        return image
    }

    private static func line(_ cg: CGContext, from a: (CGFloat, CGFloat), to b: (CGFloat, CGFloat)) {
        cg.move(to: CGPoint(x: a.0, y: a.1))
        cg.addLine(to: CGPoint(x: b.0, y: b.1))
        cg.strokePath()
    }

    private static func strokeBars(_ cg: CGContext, _ bars: [(x: CGFloat, top: CGFloat, bottom: CGFloat)]) {
        for bar in bars {
            cg.move(to: CGPoint(x: bar.x, y: bar.top))
            cg.addLine(to: CGPoint(x: bar.x, y: bar.bottom))
        }
        cg.strokePath()
    }

    /// `M5.5 2.75h7a3.25 3.25 0 0 1 3.25 3.25v3.5a3.25 3.25 0 0 1-3.25 3.25H8.25L5 15.5v-2.85
    ///  A3.25 3.25 0 0 1 2.25 9.5V6A3.25 3.25 0 0 1 5.5 2.75z` (y down).
    nonisolated(unsafe) private static let bubble: CGPath = { // immutable after creation
        let p = CGMutablePath()
        let r: CGFloat = 3.25
        p.move(to: CGPoint(x: 5.5, y: 2.75))
        p.addArc(tangent1End: CGPoint(x: 15.75, y: 2.75), tangent2End: CGPoint(x: 15.75, y: 12.75), radius: r)
        p.addArc(tangent1End: CGPoint(x: 15.75, y: 12.75), tangent2End: CGPoint(x: 2.25, y: 12.75), radius: r)
        p.addLine(to: CGPoint(x: 8.25, y: 12.75))
        p.addLine(to: CGPoint(x: 5, y: 15.5))
        p.addLine(to: CGPoint(x: 5, y: 12.65))
        // Bottom-left corner of the bubble, entered just right of its lowest point.
        p.addArc(center: CGPoint(x: 5.5, y: 9.5), radius: r, startAngle: atan2(12.65 - 9.5, 5 - 5.5), endAngle: .pi, clockwise: false)
        p.addLine(to: CGPoint(x: 2.25, y: 6))
        p.addArc(tangent1End: CGPoint(x: 2.25, y: 2.75), tangent2End: CGPoint(x: 5.5, y: 2.75), radius: r)
        p.closeSubpath()
        return p
    }()
}

/// App icon from the bundle's AppIcon.icns (generated from Design/assets/app-icon-1024.svg).
struct AppIconView: View {
    var size: CGFloat
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
