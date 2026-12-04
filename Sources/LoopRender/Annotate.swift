import CoreGraphics
import CoreText
import Foundation
import LoopCore

/// Things drawn over rendered frames for people and the assistant to look
/// at, never exported: sample lyrics, and filmstrips of frames with labels.
public enum Annotate {
    // MARK: Fonts

    /// The font for sample lyrics: a family name (in its semibold, or the
    /// nearest weight it has), a PostScript name for an exact face, or nil
    /// for the system font, semibold, as the app's preview draws it.
    /// Nil if no installed font has that name.
    public static func lyricsFont(_ name: String?, size: CGFloat) -> CTFont? {
        let semibold = [kCTFontTraitsAttribute: [kCTFontWeightTrait: 0.3]] as CFDictionary
        guard let name, !name.isEmpty else {
            let system = CTFontCreateUIFontForLanguage(.system, size, nil)!
            let d = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system), semibold)
            return CTFontCreateWithFontDescriptor(d, size, nil)
        }
        // A PostScript name: CoreText substitutes another font for one it doesn't
        // have, so check the one it gave.
        let exact = CTFontCreateWithName(name as CFString, size, nil)
        if (CTFontCopyPostScriptName(exact) as String).caseInsensitiveCompare(name) == .orderedSame { return exact }
        // A family, matched without regard to case.
        guard let family = installedFamilies.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        let attrs = [kCTFontFamilyNameAttribute: family, kCTFontTraitsAttribute: [kCTFontWeightTrait: 0.3]] as CFDictionary
        let d = CTFontDescriptorCreateWithAttributes(attrs)
        let mandatory: Set<String> = [kCTFontFamilyNameAttribute as String]
        let matched = CTFontDescriptorCreateMatchingFontDescriptor(d, mandatory as CFSet) ?? d
        return CTFontCreateWithFontDescriptor(matched, size, nil)
    }

    public static var installedFamilies: [String] {
        (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.hasPrefix(".") }
    }

    /// The family and face a font is, as "Avenir Next Demi Bold".
    public static func fontName(_ font: CTFont) -> String {
        CTFontCopyFullName(font) as String
    }

    // MARK: Lyrics

    /// Draws white sample lyrics with a soft shadow, as the app's preview
    /// does, centred across the frame at `centreY` (a fraction of the height
    /// from the top). Lines are separated by newlines; long ones wrap.
    public static func drawLyrics(_ text: String, font: CTFont, centreY: Double, in ctx: CGContext, width: Int, height: Int) {
        let h = CGFloat(height), w = CGFloat(width)
        var align = CTTextAlignment.center
        var spacing = CGFloat(LyricsLayout.lineSpacing) * h
        let style = withUnsafeBytes(of: &align) { a in
            withUnsafeBytes(of: &spacing) { s in
                CTParagraphStyleCreate([
                    CTParagraphStyleSetting(spec: .alignment, valueSize: a.count, value: a.baseAddress!),
                    CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: s.count, value: s.baseAddress!),
                ], 2)
            }
        }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ]
        let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let boxWidth = w * CGFloat(LyricsLayout.maxWidth)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: boxWidth, height: .greatestFiniteMagnitude), nil)
        // Core Graphics counts up from the bottom.
        let mid = h * (1 - CGFloat(centreY))
        let rect = CGRect(x: (w - boxWidth) / 2, y: mid - size.height / 2, width: boxWidth, height: ceil(size.height) + 1)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.003 * h), blur: 0.012 * h,
                      color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6))
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    /// An 8-bit sRGB context to draw into, with `image` in it if given.
    public static func context(width: Int, height: Int, image: CGImage? = nil) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let image { ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        return ctx
    }

    // MARK: Filmstrips

    /// Frames in a grid, left to right then down, each with a label in its
    /// top-left corner, separated by a thin dark line.
    public static func filmstrip(_ frames: [(image: CGImage, label: String)], columns: Int) -> CGImage? {
        guard let first = frames.first?.image else { return nil }
        let tw = first.width, th = first.height, gap = 2
        let cols = min(columns, frames.count), rows = (frames.count + cols - 1) / cols
        let width = cols * tw + (cols - 1) * gap, height = rows * th + (rows - 1) * gap
        guard let ctx = context(width: width, height: height) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateUIFontForLanguage(.label, max(10, CGFloat(th) * 0.075), nil)!
        for (i, f) in frames.enumerated() {
            let x = (i % cols) * (tw + gap)
            let top = (i / cols) * (th + gap)
            let y = height - top - th
            ctx.draw(f.image, in: CGRect(x: x, y: y, width: tw, height: th))
            label(f.label, font: font, at: CGPoint(x: x, y: y + th), in: ctx)
        }
        return ctx.makeImage()
    }

    /// A label on a dark box, hanging down from `topLeft`.
    static func label(_ text: String, font: CTFont, at topLeft: CGPoint, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let pad = ceil(CTFontGetSize(font) * 0.35)
        let box = CGRect(x: topLeft.x, y: topLeft.y - ascent - descent - 2 * pad, width: w + 2 * pad, height: ascent + descent + 2 * pad)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.65))
        ctx.fill(box)
        ctx.textPosition = CGPoint(x: box.minX + pad, y: box.minY + pad + descent)
        CTLineDraw(line, ctx)
    }
}
