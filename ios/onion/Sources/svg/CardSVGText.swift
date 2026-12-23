import Foundation
import UIKit
import CoreText
import CoreGraphics

public enum CardSVGTextAnchor {
    case start, middle, end
}

public struct CardSVGTextStyle {
    public var fontFamilies: [String] = []
    public var fontSize: CGFloat = 16
    public var fontWeight: CGFloat = 400
    public var italic: Bool = false
    public var letterSpacing: CGFloat = 0
    public var anchor: CardSVGTextAnchor = .start
    public var fill: CardSVGPaint? = .color(CardSVGValues.makeColor(0, 0, 0, 1))
    public var fillOpacity: CGFloat = 1
    public var stroke: CardSVGStroke? = nil
    public var strokeOpacity: CGFloat = 1
}

public struct CardSVGTextRun {
    public var text: String
    public var style: CardSVGTextStyle
    public var x: CGFloat
    public var y: CGFloat
    public var isCaption: Bool = false
    public var captionWidth: CGFloat? = nil
    public var isYear: Bool = false
}

public enum CardSVGTextEngine {
    private final class CacheEntry {
        let path: CGPath
        let width: CGFloat
        init(path: CGPath, width: CGFloat) { self.path = path; self.width = width }
    }
    private static let cache = NSCache<NSString, CacheEntry>()
    private static var warnedFonts = Set<String>()
    private static let lock = NSLock()
    private static var resolvedFontNames: [String: String] = [:]
    private static var measuredWidths: [String: CGFloat] = [:]
    public static let genericFamilies: [String: String] = [
        "serif": "Georgia",
        "sans-serif": "Helvetica Neue",
        "cursive": "Snell Roundhand"
    ]
    private static let familyMap: [String: String] = {
        var map: [String: String] = [:]
        for family in UIFont.familyNames {
            map[family.lowercased()] = family
        }
        return map
    }()
    private static let allFontNames: [String: String] = {
        var map: [String: String] = [:]
        for family in UIFont.familyNames {
            for name in UIFont.fontNames(forFamilyName: family) {
                map[name.lowercased()] = name
            }
        }
        return map
    }()
    private static func caseInsensitiveFontNames() -> [String: String] { allFontNames }

    public static func resolveFontName(_ families: [String], weight: CGFloat, italic: Bool) -> String? {
        let key = "\(families.joined(separator: ","))|\(weight)|\(italic)"
        lock.lock()
        if let cached = resolvedFontNames[key] { lock.unlock(); return cached }
        lock.unlock()

        let lowerFamilies = familyMap

        var chosen: String? = nil
        for raw in families {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let name = trimmed.lowercased()
            if name.isEmpty { continue }
            if let generic = genericFamilies[name] {
                if let direct = UIFont(name: generic, size: 12) {
                    chosen = styleFont(name: direct.fontName, weight: weight, italic: italic)
                    break
                }
                if lowerFamilies[generic.lowercased()] != nil {
                    chosen = genericFontName(generic, weight: weight, italic: italic)
                    break
                }
                continue
            }
            // Try the name directly first: PostScript and common family names resolve without listing every font.
            if let direct = UIFont(name: trimmed, size: 12) {
                chosen = styleFont(name: direct.fontName, weight: weight, italic: italic)
                break
            }
            if let family = lowerFamilies[name] {
                chosen = fontName(fromFamily: family, weight: weight, italic: italic)
                break
            }
            if let exact = caseInsensitiveFontNames()[name] {
                chosen = styleFont(name: exact, weight: weight, italic: italic)
                break
            }
        }

        if chosen == nil && !families.isEmpty {
            #if DEBUG
            let keyWarn = families.joined(separator: ",")
            lock.lock()
            let shouldPrint = !warnedFonts.contains(keyWarn)
            if shouldPrint { warnedFonts.insert(keyWarn) }
            lock.unlock()
            if shouldPrint {
                print("CardSVG: font family \(keyWarn) not found; using system font")
            }
            #endif
        }
        lock.lock()
        resolvedFontNames[key] = chosen ?? ""
        lock.unlock()
        return chosen
    }

    private static func genericFontName(_ family: String, weight: CGFloat, italic: Bool) -> String {
        if let familyName = familyMap[family.lowercased()] {
            return fontName(fromFamily: familyName, weight: weight, italic: italic)
        }
        return UIFont.systemFont(ofSize: 12, weight: weight >= 600 ? .bold : .regular).fontName
    }

    private static func fontName(fromFamily family: String, weight: CGFloat, italic: Bool) -> String {
        let names = UIFont.fontNames(forFamilyName: family)
        let desiredTraits = symbolicTraits(weight: weight, italic: italic)
        var best = names.first ?? family
        var bestScore = Int.max
        for name in names {
            let f = UIFont(name: name, size: 12)
            let traits = f?.fontDescriptor.symbolicTraits
            var distance = 0
            if desiredTraits.contains(.traitBold) != (traits?.contains(.traitBold) ?? false) { distance += 4 }
            if desiredTraits.contains(.traitItalic) != (traits?.contains(.traitItalic) ?? false) { distance += 2 }
            if distance < bestScore { bestScore = distance; best = name }
        }
        return styleFont(name: best, weight: weight, italic: italic)
    }

    private static func symbolicTraits(weight: CGFloat, italic: Bool) -> UIFontDescriptor.SymbolicTraits {
        var traits: UIFontDescriptor.SymbolicTraits = []
        if weight >= 600 { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        return traits
    }

    private static func styleFont(name: String, weight: CGFloat, italic: Bool) -> String {
        guard let base = UIFont(name: name, size: 12) else { return name }
        let desired = symbolicTraits(weight: weight, italic: italic)
        if desired.isEmpty { return base.fontName }
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(desired) else { return base.fontName }
        let styled = UIFont(descriptor: descriptor, size: 12)
        return styled.fontName
    }

    public static func font(for style: CardSVGTextStyle, size: CGFloat? = nil) -> UIFont {
        let sz = size ?? style.fontSize
        if let name = resolveFontName(style.fontFamilies, weight: style.fontWeight, italic: style.italic),
           !name.isEmpty, let f = UIFont(name: name, size: sz) {
            return f
        }
        let weight: UIFont.Weight
        switch style.fontWeight {
        case ..<250: weight = .ultraLight
        case ..<350: weight = .light
        case ..<450: weight = .regular
        case ..<550: weight = .medium
        case ..<650: weight = .semibold
        case ..<750: weight = .bold
        case ..<850: weight = .heavy
        default: weight = .black
        }
        var f = UIFont.systemFont(ofSize: sz, weight: weight)
        if style.italic {
            f = f.withTraits(.traitItalic) ?? f
        }
        return f
    }

    private static func line(for text: String, font: UIFont) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    /// Width (advance) of a string, including letter spacing after each glyph but the last.
    public static func width(text: String, font: UIFont, letterSpacing: CGFloat) -> CGFloat {
        if text.isEmpty { return 0 }
        let key = "\(text)|\(font.fontName)|\(font.pointSize)|\(letterSpacing)"
        lock.lock()
        if let cached = measuredWidths[key] { lock.unlock(); return cached }
        lock.unlock()
        let ctLine = line(for: text, font: font)
        let glyphCount = CTLineGetGlyphCount(ctLine)
        let base = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        let w = base + max(0, CGFloat(glyphCount - 1)) * letterSpacing
        lock.lock()
        measuredWidths[key] = w
        lock.unlock()
        return w
    }

    private static func baselinePath(text: String, font: UIFont, letterSpacing: CGFloat,
                                     anchor: CardSVGTextAnchor, x: CGFloat, y: CGFloat) -> (CGPath, CGFloat) {
        let widthValue = width(text: text, font: font, letterSpacing: letterSpacing)
        var originX = x
        switch anchor {
        case .start: break
        case .middle: originX -= widthValue / 2
        case .end: originX -= widthValue
        }
        let ctLine = line(for: text, font: font)
        let runs = CTLineGetGlyphRuns(ctLine) as NSArray
        let path = CGMutablePath()
        var glyphIndex = 0
        let totalGlyphs = CTLineGetGlyphCount(ctLine)
        for case let run as CTRun in runs {
            let count = CTRunGetGlyphCount(run)
            if count == 0 { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let runFont = (attrs[kCTFontAttributeName as String] as? UIFont) ?? font
            for i in 0..<count {
                let glyph = glyphs[i]
                let extra = CGFloat(glyphIndex) * letterSpacing
                let px = originX + positions[i].x + extra
                let py = y - positions[i].y
                if let glyphPath = CTFontCreatePathForGlyph(runFont, glyph, nil) {
                    var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: px, ty: py)
                    if let transformed = glyphPath.copy(using: &t) {
                        path.addPath(transformed)
                    }
                }
                glyphIndex += 1
            }
        }
        let _ = totalGlyphs
        return (path, widthValue)
    }

    private final class GlyphResult {
        let path: CGPath
        let width: CGFloat
        let text: String
        init(path: CGPath, width: CGFloat, text: String) { self.path = path; self.width = width; self.text = text }
    }

    /// Resolves caption and year substitutions for a run and returns its glyph outline path.
    public static func resolved(run: CardSVGTextRun, caption: String?, year: Int) -> (path: CGPath, width: CGFloat, text: String)? {
        var text = run.text
        var style = run.style
        var fontSize = run.style.fontSize
        if run.isYear {
            text = String(year)
        }
        if run.isCaption {
            let value = caption ?? ""
            if value.isEmpty { return nil }
            text = value
            if let maxWidth = run.captionWidth, maxWidth > 0 {
                let baseFont = font(for: style, size: fontSize)
                let baseWidth = width(text: text, font: baseFont, letterSpacing: style.letterSpacing)
                if baseWidth > maxWidth && baseWidth > 0 {
                    let minSize = fontSize * 0.6
                    var size = max(minSize, fontSize * maxWidth / baseWidth)
                    var fontNow = font(for: style, size: size)
                    var currentWidth = width(text: text, font: fontNow, letterSpacing: style.letterSpacing)
                    // Letter spacing does not scale with the font, so refine until it fits or the minimum size.
                    var steps = 0
                    while currentWidth > maxWidth && size > minSize + 0.001 && steps < 8 {
                        size = max(minSize, size * maxWidth / currentWidth)
                        fontNow = font(for: style, size: size)
                        currentWidth = width(text: text, font: fontNow, letterSpacing: style.letterSpacing)
                        steps += 1
                    }
                    fontSize = size
                    if currentWidth > maxWidth {
                        // Still too wide at the minimum size: cut off with an ellipsis.
                        let ellipsis = "…"
                        let chars = Array(text)
                        var keep = chars.count
                        var chosen = ""
                        while keep > 0 {
                            let candidate = String(chars.prefix(keep)) + ellipsis
                            let w = width(text: candidate, font: fontNow, letterSpacing: style.letterSpacing)
                            if w <= maxWidth { chosen = candidate; break }
                            keep -= 1
                        }
                        if chosen.isEmpty {
                            let w = width(text: ellipsis, font: fontNow, letterSpacing: style.letterSpacing)
                            chosen = w <= maxWidth ? ellipsis : ""
                        }
                        text = chosen
                    }
                    style.fontSize = fontSize
                }
            }
        }
        if text.isEmpty { return nil }
        let fontNow = font(for: style, size: fontSize)
        let key = "\(text)|\(fontNow.fontName)|\(fontSize)|\(style.letterSpacing)|\(style.anchor)|\(run.x)|\(run.y)"
        if let cached = cache.object(forKey: key as NSString) {
            return (cached.path, cached.width, text)
        }
        let (path, w) = baselinePath(text: text, font: fontNow, letterSpacing: style.letterSpacing,
                                     anchor: style.anchor, x: run.x, y: run.y)
        cache.setObject(CacheEntry(path: path, width: w), forKey: key as NSString)
        return (path, w, text)
    }

    public static func clearCaches() {
        cache.removeAllObjects()
        lock.lock()
        measuredWidths.removeAll()
        lock.unlock()
    }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont? {
        guard let d = fontDescriptor.withSymbolicTraits(traits) else { return nil }
        return UIFont(descriptor: d, size: pointSize)
    }
}
