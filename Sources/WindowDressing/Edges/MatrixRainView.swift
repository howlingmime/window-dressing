import SwiftUI
import AppKit
import CoreText
import QuartzCore

/// Vertical column of falling glyphs, optimized for very narrow widths (≤9 px).
///
/// History: the original implementation used a SwiftUI `Canvas` and called
/// `GraphicsContext.resolve(Text(...))` per glyph per frame, which ran the
/// full Text → AttributedString → Typesetter pipeline tens of thousands of
/// times per second and burned ~25 % CPU. This version is an AppKit `NSView`
/// that owns a `CTLine` cache: every (glyph × opacity-tier) is resolved to a
/// `CTLine` exactly once and reused across frames. Drawing a row is then just
/// `CGContextSetTextPosition` + `CTLineDraw`.
struct MatrixRainView: NSViewRepresentable {
    var intensity: Double
    var color: Color
    var glyphs: [Character]
    var fontName: String

    func makeNSView(context: Context) -> MatrixRainNSView {
        let v = MatrixRainNSView()
        v.update(intensity: intensity,
                 color: NSColor(color),
                 glyphs: glyphs,
                 fontName: fontName)
        return v
    }

    func updateNSView(_ v: MatrixRainNSView, context: Context) {
        v.update(intensity: intensity,
                 color: NSColor(color),
                 glyphs: glyphs,
                 fontName: fontName)
    }
}

@MainActor
final class MatrixRainNSView: NSView {
    private var intensity: Double = 0.4
    private var cache: GlyphCache?
    private var timer: Timer?

    override var isFlipped: Bool { false }     // keep CoreText's natural y-up

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(intensity: Double, color: NSColor, glyphs: [Character], fontName: String) {
        self.intensity = intensity
        let key = GlyphCache.Key(colorHex: color.hexString,
                                 glyphs: String(glyphs),
                                 fontName: fontName,
                                 fontSize: max(7, bounds.width + 1))
        if cache?.key != key {
            cache = GlyphCache(key: key, baseColor: color)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { startTicking() } else { stopTicking() }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        // Invalidate cache when geometry changes meaningfully
        if let c = cache, abs(c.key.fontSize - max(7, bounds.width + 1)) > 0.5 {
            let newKey = GlyphCache.Key(colorHex: c.key.colorHex,
                                        glyphs: c.key.glyphs,
                                        fontName: c.key.fontName,
                                        fontSize: max(7, bounds.width + 1))
            if let base = NSColor(hex: c.key.colorHex) {
                cache = GlyphCache(key: newKey, baseColor: base)
            }
        }
    }

    private func startTicking() {
        guard timer == nil else { return }
        // 8 fps is the visual sweet spot — fast enough to feel alive on a
        // narrow column, slow enough to be invisible on the CPU graph.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 8.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.needsDisplay = true }
        }
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cache,
              let cg = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        let lh = cache.lineHeight
        let totalRows = max(1, Int(size.height / lh))

        let baseSpeed = 6.0 + 18.0 * intensity
        let now = CACurrentMediaTime()
        let headRow = Int((now * baseSpeed)
            .truncatingRemainder(dividingBy: Double(totalRows + 16))) - 8
        let tickFast = Int(now * 8)
        let tickSlow = Int(now * 1.5)

        let xCenter = (size.width - cache.maxAdv) / 2

        for row in 0..<totalRows {
            let dist = headRow - row
            let tier: Int
            switch dist {
            case 0: tier = 0
            case 1: tier = 1
            case 2: tier = 2
            case 3...5: tier = 3
            case 6...9: tier = 4
            default:
                if dist < 0 && dist > -22 && Self.staticHash(row, period: 7) {
                    tier = 5
                } else { continue }
            }
            let t = dist == 0 ? tickFast : tickSlow
            let glyphIdx = abs(row &* 2654435761 &+ t) % cache.glyphCount
            let line = cache.lines[glyphIdx][tier]
            // Row 0 is the topmost. Baseline of that row's glyph sits at
            //   y_top - ascent  (since y grows upward in unflipped view)
            let yTop = size.height - CGFloat(row) * lh
            let baseline = yTop - cache.ascent
            cg.textPosition = CGPoint(x: max(0, xCenter), y: baseline)
            CTLineDraw(line, cg)
        }
    }

    private static func staticHash(_ row: Int, period: Int) -> Bool {
        ((row &* 1103515245 &+ 12345) & 0xFFFF) % period == 0
    }
}

/// Pre-resolved CTLine per (glyph × opacity-tier). Re-used across frames.
private final class GlyphCache {
    struct Key: Hashable {
        let colorHex: String
        let glyphs: String
        let fontName: String
        let fontSize: CGFloat
    }

    let key: Key
    let lines: [[CTLine]]
    let lineHeight: CGFloat
    let ascent: CGFloat
    let maxAdv: CGFloat
    let glyphCount: Int

    init(key: Key, baseColor: NSColor) {
        self.key = key
        let font = NSFont(name: key.fontName, size: key.fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: key.fontSize, weight: .regular)
        self.lineHeight = font.ascender - font.descender + font.leading
        self.ascent = font.ascender
        self.maxAdv = font.maximumAdvancement.width

        let opacities: [CGFloat] = [1.0, 0.85, 0.65, 0.4, 0.22, 0.10]
        var rows: [[CTLine]] = []
        rows.reserveCapacity(key.glyphs.count)
        for ch in key.glyphs {
            var tiers: [CTLine] = []
            tiers.reserveCapacity(opacities.count)
            for op in opacities {
                let c = baseColor.withAlphaComponent(op)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: c]
                let s = NSAttributedString(string: String(ch), attributes: attrs)
                tiers.append(CTLineCreateWithAttributedString(s))
            }
            rows.append(tiers)
        }
        self.lines = rows
        self.glyphCount = rows.count
    }
}
