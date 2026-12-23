import Foundation
import CoreGraphics

public struct CardSVGMotion {
    public enum Kind: String {
        case burst, twinkle, pulse, spin, tick, drift, shine, creep
    }

    public let kind: Kind
    public let period: CGFloat
    public let delay: CGFloat
    public let origin: CGPoint?
    public let from: CGFloat?
    public let to: CGFloat?
    public let steps: CGFloat

    public struct State {
        public let transform: CGAffineTransform
        public let opacity: CGFloat
    }

    public static func parse(attributes raw: [String: String], line: Int, element: String,
                      loop: CGFloat?, warnings: inout [String]) throws -> CardSVGMotion {
        guard let animName = raw["data-anim"] else {
            throw CardSVGError(line: line, element: element, message: "motion attribute without data-anim")
        }
        guard let kind = Kind(rawValue: animName) else {
            throw CardSVGError(line: line, element: element, message: "unknown data-anim \(animName)")
        }
        var period: CGFloat = 1
        if let p = raw["data-period"] {
            guard let value = CardSVGValues.number(p), value > 0 else {
                throw CardSVGError(line: line, element: element, message: "invalid data-period \(p)")
            }
            period = value
        }
        guard let loopValue = loop, loopValue > 0 else {
            throw CardSVGError(line: line, element: element, message: "data-anim requires data-loop on the root svg")
        }
        if abs(period - loopValue) > 0.001 && loopValue > 0 {
            let cycles = max(1, (loopValue / period).rounded())
            let fitted = loopValue / cycles
            if abs(fitted - period) > 0.001 {
                warnings.append("line \(line): period \(formatNumber(period)) does not divide loop \(formatNumber(loopValue)); rounded to \(formatNumber(fitted))")
            }
            period = fitted
        }
        var delay: CGFloat = 0
        if let d = raw["data-delay"] {
            guard let value = CardSVGValues.number(d) else {
                throw CardSVGError(line: line, element: element, message: "invalid data-delay \(d)")
            }
            delay = value
        }
        var origin: CGPoint? = nil
        if let o = raw["data-origin"] {
            let nums: [CGFloat]
            do { nums = try CardSVGValues.numbers(o) } catch {
                throw CardSVGError(line: line, element: element, message: "invalid data-origin \(o)")
            }
            guard nums.count == 2 else {
                throw CardSVGError(line: line, element: element, message: "data-origin needs two numbers")
            }
            origin = CGPoint(x: nums[0], y: nums[1])
        }
        func optNumber(_ key: String) throws -> CGFloat? {
            guard let s = raw[key] else { return nil }
            guard let v = CardSVGValues.number(s), v.isFinite else {
                throw CardSVGError(line: line, element: element, message: "invalid \(key) \(s)")
            }
            return v
        }
        let from = try optNumber("data-from")
        let to = try optNumber("data-to")
        var steps: CGFloat = 60
        if let s = raw["data-steps"] {
            guard let v = CardSVGValues.number(s), v >= 1, v.rounded() == v else {
                throw CardSVGError(line: line, element: element, message: "invalid data-steps \(s)")
            }
            steps = v
        }
        return CardSVGMotion(kind: kind, period: period, delay: delay, origin: origin,
                             from: from, to: to, steps: steps)
    }

    public static func formatNumber(_ v: CGFloat) -> String {
        if abs(v - v.rounded()) < 0.0001 { return String(Int(v.rounded())) }
        return String(format: "%.4g", Double(v))
    }

    private static func easeOut(_ x: CGFloat) -> CGFloat {
        let k = 1 - x
        return 1 - k * k * k
    }

    private static func easeInOut(_ x: CGFloat) -> CGFloat {
        if x < 0.5 { return 4 * x * x * x }
        let k = -2 * x + 2
        return 1 - k * k * k / 2
    }

    private static func tri(_ p: CGFloat) -> CGFloat {
        p < 0.5 ? 2 * p : 2 - 2 * p
    }

    public func state(time t: CGFloat, origin defaultOrigin: CGPoint) -> State {
        let q = (t - delay) / period
        let p = q - floor(q)
        let o = origin ?? defaultOrigin
        switch kind {
        case .burst:
            let s: CGFloat
            let op: CGFloat
            if p < 0.55 {
                s = 0.1 + 0.9 * Self.easeOut(p / 0.55)
            } else {
                s = 1 + 0.18 * (p - 0.55) / 0.45
            }
            if p < 0.08 {
                op = p / 0.08
            } else if p < 0.55 {
                op = 1 - 0.1 * (p - 0.08) / 0.47
            } else {
                op = 0.9 * (1 - (p - 0.55) / 0.45)
            }
            return State(transform: CardSVGValues.scale(s, around: o), opacity: op)
        case .twinkle:
            let w = 0.5 - 0.5 * cos(2 * .pi * p)
            let s = 0.5 + 0.6 * w
            return State(transform: CardSVGValues.scale(s, around: o), opacity: 0.15 + 0.85 * w)
        case .pulse:
            let w = 0.5 - 0.5 * cos(2 * .pi * p)
            let f = from ?? 0.55
            let tv = to ?? 1
            return State(transform: .identity, opacity: f + (tv - f) * w)
        case .spin:
            let f = from ?? 0
            let tv = to ?? 360
            let angle = f + (tv - f) * p
            return State(transform: CardSVGValues.rotation(degrees: angle, around: o), opacity: 1)
        case .creep:
            let f = from ?? -6
            let tv = to ?? 0
            let angle = f + (tv - f) * p
            return State(transform: CardSVGValues.rotation(degrees: angle, around: o), opacity: 1)
        case .tick:
            let f = from ?? 0
            let tv = to ?? 360
            let stepIndex = floor(p * steps)
            let angle = f + (tv - f) * stepIndex / steps
            return State(transform: CardSVGValues.rotation(degrees: angle, around: o), opacity: 1)
        case .drift:
            let f = from ?? 0
            let tv = to ?? -26
            let dy = (tv - f) * Self.easeInOut(Self.tri(p)) + f
            return State(transform: CardSVGValues.translation(0, dy), opacity: 1)
        case .shine:
            let f = from ?? -700
            let tv = to ?? 900
            let dx: CGFloat
            if p < 0.6 {
                dx = f + (tv - f) * Self.easeInOut(p / 0.6)
            } else {
                dx = tv
            }
            return State(transform: CardSVGValues.translation(dx, 0), opacity: 1)
        }
    }
}
