import SwiftUI

/// The gutter uses the text layout manager's glyph positions. Wrapped visual
/// lines keep the number of their logical source line, even under dynamic type.
@MainActor func drawNumbers(_ text: NSString, manager: NSLayoutManager, container: NSTextContainer,
                                    origin: CGPoint, visible: CGRect, attributes: [NSAttributedString.Key: Any]) {
    let bounds = visible.offsetBy(dx: -origin.x, dy: -origin.y)
    let visibleGlyphs = manager.glyphRange(forBoundingRect: bounds, in: container)
    guard visibleGlyphs.length > 0 else { return }
    let start = manager.characterIndexForGlyph(at: visibleGlyphs.location)
    var index = text.lineRange(for: NSRange(location: start, length: 0)).location
    var number = 1
    text.enumerateSubstrings(in: NSRange(location: 0, length: index), options: [.byLines, .substringNotRequired]) {
        _, _, _, _ in number += 1
    }
    while index < text.length {
        let glyph = manager.glyphIndexForCharacter(at: index)
        guard glyph < NSMaxRange(visibleGlyphs) else { break }
        let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let label = "\(number)" as NSString
        let x = max(0, origin.x - label.size(withAttributes: attributes).width - 5)
        label.draw(at: CGPoint(x: x, y: origin.y + rect.minY), withAttributes: attributes)
        let next = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
        guard next > index else { break }
        index = next
        number += 1
    }
}
