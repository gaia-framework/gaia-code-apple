import SwiftUI

/// Keep one logical line anchor per editor. Scrolling counts only the lines
/// crossed since the previous draw. Both editors reset it when text changes.
struct GutterAnchor {
    private var offset = 0
    private var precedingLines = 0

    mutating func line(at start: Int, in text: NSString) -> Int {
        if offset > text.length { self = GutterAnchor() }
        if start == 0 {
            self = GutterAnchor()
            return 1
        }
        guard start != offset else { return precedingLines + 1 }
        let delta = start < offset ? -1 : 1
        let range = NSRange(location: min(start, offset), length: abs(start - offset))
        var count = 0
        text.enumerateSubstrings(in: range, options: [.byLines, .substringNotRequired]) {
            _, _, _, _ in count += 1
        }
        precedingLines += delta * count
        offset = start
        return precedingLines + 1
    }
}

/// The gutter uses the text layout manager's glyph positions. Wrapped visual
/// lines keep the number of their logical source line, even under dynamic type.
@MainActor func drawNumbers(_ text: NSString, anchor: inout GutterAnchor, manager: NSLayoutManager, container: NSTextContainer,
                           origin: CGPoint, visible: CGRect, attributes: [NSAttributedString.Key: Any],
                           ascender: CGFloat) {
    let bounds = visible.offsetBy(dx: -origin.x, dy: -origin.y)
    let visibleGlyphs = manager.glyphRange(forBoundingRect: bounds, in: container)
    guard visibleGlyphs.length > 0 else { return }
    let start = manager.characterIndexForGlyph(at: visibleGlyphs.location)
    var index = text.lineRange(for: NSRange(location: start, length: 0)).location
    var number = anchor.line(at: index, in: text)
    while index < text.length {
        let glyph = manager.glyphIndexForCharacter(at: index)
        guard glyph < NSMaxRange(visibleGlyphs) else { break }
        let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let label = "\(number)" as NSString
        let x = max(0, origin.x - label.size(withAttributes: attributes).width - 5)
        let baseline = rect.minY + manager.location(forGlyphAt: glyph).y
        label.draw(at: CGPoint(x: x, y: origin.y + baseline - ascender), withAttributes: attributes)
        let next = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
        guard next > index else { break }
        index = next
        number += 1
    }
}
