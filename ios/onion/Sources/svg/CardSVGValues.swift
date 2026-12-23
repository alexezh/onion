import Foundation
import CoreGraphics
import UIKit

/// Small value parsers for the card SVG dialect (SPEC.md §2).
public struct CardSVGValueError: Error, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

public enum CardSVGValues {
    // MARK: - Matrix helpers (SVG composition order: a list is composed left to right)

    public static func multiply(_ m1: CGAffineTransform, _ m2: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(
            a: m1.a * m2.a + m1.c * m2.b,
            b: m1.b * m2.a + m1.d * m2.b,
            c: m1.a * m2.c + m1.c * m2.d,
            d: m1.b * m2.c + m1.d * m2.d,
            tx: m1.a * m2.tx + m1.c * m2.ty + m1.tx,
            ty: m1.b * m2.tx + m1.d * m2.ty + m1.ty)
    }

    public static func translation(_ x: CGFloat, _ y: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: x, y: y)
    }

    public static func rotation(degrees: CGFloat) -> CGAffineTransform {
        CGAffineTransform(rotationAngle: degrees * .pi / 180)
    }

    public static func rotation(degrees: CGFloat, around point: CGPoint) -> CGAffineTransform {
        multiply(multiply(translation(point.x, point.y), rotation(degrees: degrees)), translation(-point.x, -point.y))
    }

    public static func scale(_ x: CGFloat, _ y: CGFloat) -> CGAffineTransform {
        CGAffineTransform(scaleX: x, y: y)
    }

    public static func scale(_ value: CGFloat, around point: CGPoint) -> CGAffineTransform {
        multiply(multiply(translation(point.x, point.y), scale(value, value)), translation(-point.x, -point.y))
    }

    public static func around(_ point: CGPoint, _ matrix: CGAffineTransform) -> CGAffineTransform {
        multiply(multiply(translation(point.x, point.y), matrix), translation(-point.x, -point.y))
    }

    // MARK: - Numbers

    /// A small scanner that reads SVG numbers compactly: `1.5.5` is 1.5 then .5, `1-2` is 1 then -2.
    public final class Scanner {
        public let chars: [Character]
        public var index = 0

        public init(_ string: String) { chars = Array(string) }

        public var atEnd: Bool {
            skipSeparators()
            return index >= chars.count
        }

        public var position: Int { index }

        public func skipSeparators() {
            while index < chars.count {
                let c = chars[index]
                if c == "," || c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{0B}" || c == "\u{0C}" {
                    index += 1
                } else { break }
            }
        }

        public func nextNumber() -> Double? {
            skipSeparators()
            guard index < chars.count else { return nil }
            let start = index
            var i = index
            if i < chars.count && (chars[i] == "+" || chars[i] == "-") { i += 1 }
            var digits = 0
            while i < chars.count && chars[i].isNumber { i += 1; digits += 1 }
            if i < chars.count && chars[i] == "." {
                i += 1
                while i < chars.count && chars[i].isNumber { i += 1; digits += 1 }
            }
            guard digits > 0 else { return nil }
            if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
                var j = i + 1
                if j < chars.count && (chars[j] == "+" || chars[j] == "-") { j += 1 }
                var expDigits = 0
                while j < chars.count && chars[j].isNumber { j += 1; expDigits += 1 }
                if expDigits > 0 { i = j }
            }
            let text = String(chars[start..<i])
            guard let value = Double(text), value.isFinite else { return nil }
            index = i
            return value
        }

        /// Arc flags: a single 0 or 1, which may be adjacent to the next argument (`0 01 1 1`).
        public func nextFlag() -> Bool? {
            skipSeparators()
            guard index < chars.count else { return nil }
            let c = chars[index]
            guard c == "0" || c == "1" else { return nil }
            index += 1
            return c == "1"
        }

        public func reset(at position: Int) { index = position }
    }

    public static func number(_ string: String) -> CGFloat? {
        let s = Scanner(string)
        guard let value = s.nextNumber(), s.atEnd else { return nil }
        return CGFloat(value)
    }

    public static func numbers(_ string: String) throws -> [CGFloat] {
        let s = Scanner(string)
        var out: [CGFloat] = []
        while !s.atEnd {
            guard let value = s.nextNumber() else {
                throw CardSVGValueError(message: "invalid number list near offset \(s.position)")
            }
            out.append(CGFloat(value))
        }
        return out
    }

    public static func numbers(_ string: String, count: Int) throws -> [CGFloat] {
        let values = try numbers(string)
        guard values.count == count else {
            throw CardSVGValueError(message: "expected \(count) numbers")
        }
        return values
    }

    // MARK: - Lengths

    public enum LengthValue {
        case absolute(CGFloat)
        case percent(CGFloat)
    }

    public static func lengthValue(_ raw: String) throws -> LengthValue {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw CardSVGValueError(message: "empty length") }
        if s.hasSuffix("%") {
            guard let number = number(String(s.dropLast())) else {
                throw CardSVGValueError(message: "invalid percentage \(raw)")
            }
            return .percent(number / 100)
        }
        if s.hasSuffix("px") {
            guard let number = number(String(s.dropLast(2))) else {
                throw CardSVGValueError(message: "invalid length \(raw)")
            }
            return .absolute(number)
        }
        guard let number = number(s), number >= -1_000_000, number <= 1_000_000 else {
            throw CardSVGValueError(message: "invalid length \(raw)")
        }
        return .absolute(number)
    }

    public static func length(_ raw: String, percentBase: CGFloat? = nil) throws -> CGFloat {
        switch try lengthValue(raw) {
        case .absolute(let v): return v
        case .percent(let p):
            guard let percentBase else {
                throw CardSVGValueError(message: "percentage not allowed in \(raw)")
            }
            return p * percentBase
        }
    }

    // MARK: - Colours

    private static let namedColors: [String: UInt32] = [
        "aqua": 0x00FFFF, "black": 0x000000, "blue": 0x0000FF, "fuchsia": 0xFF00FF,
        "gray": 0x808080, "green": 0x008000, "lime": 0x00FF00, "maroon": 0x800000,
        "navy": 0x000080, "olive": 0x808000, "purple": 0x800080, "red": 0xFF0000,
        "silver": 0xC0C0C0, "teal": 0x008080, "white": 0xFFFFFF, "yellow": 0xFFFF00
    ]

    public static func color(_ raw: String) -> CGColor? {
        do { return try parseColor(raw) } catch { return nil }
    }

    public static func parseColor(_ raw: String) throws -> CGColor {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { throw CardSVGValueError(message: "empty colour") }
        if s == "currentcolor" { throw CardSVGValueError(message: "currentColor is not supported") }
        if s == "transparent" {
            return makeColor(0, 0, 0, 0)
        }
        if let rgb = namedColors[s] {
            return makeColor(CGFloat((rgb >> 16) & 0xFF) / 255, CGFloat((rgb >> 8) & 0xFF) / 255,
                             CGFloat(rgb & 0xFF) / 255, 1)
        }
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            if hex.count == 3 || hex.count == 4 || hex.count == 6 || hex.count == 8 {
                var vals: [CGFloat] = []
                if hex.count == 3 || hex.count == 4 {
                    for c in hex {
                        guard let v = Int(String(c), radix: 16) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                        vals.append(CGFloat(v * 17) / 255)
                    }
                    if hex.count == 3 { vals.append(1) }
                } else {
                    var i = hex.startIndex
                    while i < hex.endIndex {
                        let j = hex.index(i, offsetBy: 2)
                        guard let v = Int(hex[i..<j], radix: 16) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                        vals.append(CGFloat(v) / 255)
                        i = j
                    }
                    if hex.count == 6 { vals.append(1) }
                    if hex.count == 4 { vals.insert(1, at: 3) }
                }
                guard vals.count == 4 else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                return makeColor(vals[0], vals[1], vals[2], vals[3])
            }
            throw CardSVGValueError(message: "invalid colour \(raw)")
        }
        if s.hasPrefix("rgb(") || s.hasPrefix("rgba(") {
            let isRGBA = s.hasPrefix("rgba(")
            guard s.hasSuffix(")") else { throw CardSVGValueError(message: "invalid colour \(raw)") }
            let inner = String(s.dropFirst(isRGBA ? 5 : 4).dropLast())
            let parts = inner.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count == (isRGBA ? 4 : 3) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
            func channel(_ value: String) throws -> CGFloat {
                if value.hasSuffix("%") {
                    guard let n = number(String(value.dropLast())) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                    return min(max(n / 100, 0), 1)
                }
                guard let n = number(value) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                return min(max(n / 255, 0), 1)
            }
            let r = try channel(parts[0]), g = try channel(parts[1]), b = try channel(parts[2])
            let a: CGFloat
            if isRGBA {
                if parts[3].hasSuffix("%") {
                    guard let n = number(String(parts[3].dropLast())) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                    a = min(max(n / 100, 0), 1)
                } else {
                    guard let n = number(parts[3]) else { throw CardSVGValueError(message: "invalid colour \(raw)") }
                    a = min(max(n, 0), 1)
                }
            } else { a = 1 }
            return makeColor(r, g, b, a)
        }
        throw CardSVGValueError(message: "invalid colour \(raw)")
    }

    public static func makeColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1), min(max(a, 0), 1)])!
    }

    public static func colorHex(_ color: CGColor) -> String {
        let comps = color.components ?? [0, 0, 0, 1]
        let r = comps.count > 0 ? comps[0] : 0
        let g = comps.count > 1 ? comps[1] : 0
        let b = comps.count > 2 ? comps[2] : 0
        let a = comps.count > 3 ? comps[3] : 1
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        if a < 0.999 {
            return String(format: "#%02X%02X%02X%02X", byte(r), byte(g), byte(b), byte(a))
        }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    public static func colorComponents(_ color: CGColor) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        let comps = color.components ?? [0, 0, 0, 1]
        if comps.count == 2 { return (comps[0], comps[0], comps[0], comps[1]) }
        return (comps.count > 0 ? comps[0] : 0, comps.count > 1 ? comps[1] : 0,
                comps.count > 2 ? comps[2] : 0, comps.count > 3 ? comps[3] : 1)
    }

    public static func color(_ color: CGColor, alpha: CGFloat) -> CGColor {
        let (r, g, b, a) = colorComponents(color)
        return makeColor(r, g, b, a * alpha)
    }

    // MARK: - Transforms

    public static func transform(_ raw: String) throws -> CGAffineTransform {
        let s = Scanner(raw)
        var result = CGAffineTransform.identity
        while !s.atEnd {
            s.skipSeparators()
            guard s.index < s.chars.count else { break }
            let start = s.index
            while s.index < s.chars.count && (s.chars[s.index].isLetter || s.chars[s.index] == "_" || s.chars[s.index].isNumber) {
                s.index += 1
            }
            let name = String(s.chars[start..<s.index])
            guard !name.isEmpty else { throw CardSVGValueError(message: "invalid transform near offset \(s.index)") }
            s.skipSeparators()
            guard s.index < s.chars.count, s.chars[s.index] == "(" else {
                throw CardSVGValueError(message: "expected ( after transform \(name)")
            }
            s.index += 1
            var args: [CGFloat] = []
            while true {
                s.skipSeparators()
                if s.index < s.chars.count && s.chars[s.index] == ")" { s.index += 1; break }
                guard let value = s.nextNumber() else {
                    throw CardSVGValueError(message: "invalid argument in transform \(name)")
                }
                args.append(CGFloat(value))
            }
            let m: CGAffineTransform
            switch name {
            case "matrix":
                guard args.count == 6 else { throw CardSVGValueError(message: "matrix needs 6 numbers") }
                m = CGAffineTransform(a: args[0], b: args[1], c: args[2], d: args[3], tx: args[4], ty: args[5])
            case "translate":
                guard args.count == 1 || args.count == 2 else { throw CardSVGValueError(message: "translate needs 1 or 2 numbers") }
                m = translation(args[0], args.count == 2 ? args[1] : 0)
            case "scale":
                guard args.count == 1 || args.count == 2 else { throw CardSVGValueError(message: "scale needs 1 or 2 numbers") }
                m = scale(args[0], args.count == 2 ? args[1] : args[0])
            case "rotate":
                guard args.count == 1 || args.count == 3 else { throw CardSVGValueError(message: "rotate needs 1 or 3 numbers") }
                if args.count == 3 {
                    m = rotation(degrees: args[0], around: CGPoint(x: args[1], y: args[2]))
                } else { m = rotation(degrees: args[0]) }
            case "skewX":
                guard args.count == 1 else { throw CardSVGValueError(message: "skewX needs 1 number") }
                m = CGAffineTransform(a: 1, b: 0, c: tan(args[0] * .pi / 180), d: 1, tx: 0, ty: 0)
            case "skewY":
                guard args.count == 1 else { throw CardSVGValueError(message: "skewY needs 1 number") }
                m = CGAffineTransform(a: 1, b: tan(args[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default:
                throw CardSVGValueError(message: "unsupported transform \(name)")
            }
            result = multiply(result, m)
        }
        return result
    }
}
