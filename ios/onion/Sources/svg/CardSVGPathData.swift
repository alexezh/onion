import Foundation
import CoreGraphics

public enum CardSVGPathData {
    private final class PathBox: NSObject {
        let path: CGPath
        init(_ path: CGPath) { self.path = path }
    }
    private static let clipCache = NSCache<NSString, PathBox>()

    /// Parses and caches SVG path data for ImageLayer clip paths.
    public static func cachedPath(_ string: String) -> CGPath? {
        if let cached = clipCache.object(forKey: string as NSString) { return cached.path }
        guard let path = try? path(string) else { return nil }
        clipCache.setObject(PathBox(path), forKey: string as NSString)
        return path
    }

    public static func clearCache() { clipCache.removeAllObjects() }

    /// Parses SVG path data (`d` attribute) into a CGPath in SVG user units.
    public static func path(_ string: String) throws -> CGPath {
        let path = CGMutablePath()
        let s = CardSVGValues.Scanner(string)
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCommand: Character? = nil
        var lastControl: CGPoint? = nil
        var lastWasQuadratic = false
        var command: Character? = nil

        func readPoint() throws -> CGPoint {
            guard let x = s.nextNumber(), let y = s.nextNumber() else {
                throw CardSVGValueError(message: "path data error at offset \(s.position)")
            }
            return CGPoint(x: x, y: y)
        }

        func read(_ count: Int) throws -> [CGFloat] {
            var out: [CGFloat] = []
            for _ in 0..<count {
                guard let v = s.nextNumber() else {
                    throw CardSVGValueError(message: "path data error at offset \(s.position)")
                }
                out.append(CGFloat(v))
            }
            return out
        }

        while true {
            s.skipSeparators()
            if s.index >= s.chars.count { break }
            let c = s.chars[s.index]
            if c.isLetter {
                s.index += 1
                guard "MmZzLlHhVvCcSsQqTtAa".contains(c) else {
                    throw CardSVGValueError(message: "path data unknown command \(c) at offset \(s.position - 1)")
                }
                command = c
            } else if command == nil {
                throw CardSVGValueError(message: "path data error: command expected at offset \(s.index)")
            } else if command == "Z" || command == "z" {
                throw CardSVGValueError(message: "path data error at offset \(s.index)")
            }

            guard let cmd = command else { continue }
            // After M/m the first pair is a move; further pairs are implicit L/l.
            if cmd == "M" || cmd == "m" {
                s.skipSeparators()
                let first = !s.atEnd
                if !first { throw CardSVGValueError(message: "path data error at offset \(s.index)") }
                var p = try readPoint()
                if cmd == "m" { p.x += current.x; p.y += current.y }
                path.move(to: p)
                current = p
                subpathStart = p
                lastControl = nil
                lastWasQuadratic = false
                lastCommand = "M"
                command = cmd == "m" ? "l" : "L"
                // loop continues reading implicit lineto pairs
                if s.atEnd { break }
                // If next token is a letter, let the main loop handle it.
                let save = s.index
                s.skipSeparators()
                if s.index < s.chars.count && s.chars[s.index].isLetter {
                    s.reset(at: save)
                    command = cmd
                    continue
                }
                s.reset(at: save)
                continue
            } else if cmd == "Z" || cmd == "z" {
                path.closeSubpath()
                current = subpathStart
                lastControl = nil
                lastWasQuadratic = false
                lastCommand = "Z"
                command = nil
                continue
            }

            // All non-move commands consume at least one parameter set; repeat while numbers follow.
            var firstSet = true
            while true {
                s.skipSeparators()
                if s.index >= s.chars.count { break }
                let ch = s.chars[s.index]
                if ch.isLetter { break }
                if !firstSet {
                    // repeat same command
                }
                firstSet = false
                switch cmd {
                case "L":
                    let p = try readPoint(); path.addLine(to: p); current = p
                    lastControl = nil; lastWasQuadratic = false; lastCommand = "L"
                case "l":
                    let p = try readPoint(); let q = CGPoint(x: current.x + p.x, y: current.y + p.y)
                    path.addLine(to: q); current = q
                    lastControl = nil; lastWasQuadratic = false; lastCommand = "L"
                case "H":
                    guard let v = s.nextNumber() else { throw CardSVGValueError(message: "path data error at offset \(s.position)") }
                    current.x = CGFloat(v); path.addLine(to: current)
                    lastControl = nil; lastWasQuadratic = false; lastCommand = "L"
                case "h":
                    guard let v = s.nextNumber() else { throw CardSVGValueError(message: "path data error at offset \(s.position)") }
                    current.x += CGFloat(v); path.addLine(to: current)
                    lastControl = nil; lastWasQuadratic = false; lastCommand = "L"
                case "V":
                    guard let v = s.nextNumber() else { throw CardSVGValueError(message: "path data error at offset \(s.position)") }
                    current.y = CGFloat(v); path.addLine(to: current)
                    lastControl = nil; lastWasQuadratic = false; lastCommand = "L"
                case "v":
                    guard let v = s.nextNumber() else { throw CardSVGValueError(message: "path data error at offset \(s.position)") }
                    current.y += CGFloat(v); path.addLine(to: current)
                    lastControl = nil; lastWasQuadratic = false; lastCommand = "L"
                case "C":
                    let v = try read(6)
                    let c1 = CGPoint(x: v[0], y: v[1]), c2 = CGPoint(x: v[2], y: v[3]), p = CGPoint(x: v[4], y: v[5])
                    path.addCurve(to: p, control1: c1, control2: c2)
                    current = p; lastControl = c2; lastWasQuadratic = false; lastCommand = "C"
                case "c":
                    let v = try read(6)
                    let c1 = CGPoint(x: current.x + v[0], y: current.y + v[1])
                    let c2 = CGPoint(x: current.x + v[2], y: current.y + v[3])
                    let p = CGPoint(x: current.x + v[4], y: current.y + v[5])
                    path.addCurve(to: p, control1: c1, control2: c2)
                    current = p; lastControl = c2; lastWasQuadratic = false; lastCommand = "C"
                case "S":
                    let v = try read(4)
                    let c1: CGPoint
                    if (lastCommand == "C" || lastCommand == "S"), let lc = lastControl {
                        c1 = CGPoint(x: 2 * current.x - lc.x, y: 2 * current.y - lc.y)
                    } else { c1 = current }
                    let c2 = CGPoint(x: v[0], y: v[1]), p = CGPoint(x: v[2], y: v[3])
                    path.addCurve(to: p, control1: c1, control2: c2)
                    current = p; lastControl = c2; lastWasQuadratic = false; lastCommand = "S"
                case "s":
                    let v = try read(4)
                    let c1: CGPoint
                    if (lastCommand == "C" || lastCommand == "S"), let lc = lastControl {
                        c1 = CGPoint(x: 2 * current.x - lc.x, y: 2 * current.y - lc.y)
                    } else { c1 = current }
                    let c2 = CGPoint(x: current.x + v[0], y: current.y + v[1])
                    let p = CGPoint(x: current.x + v[2], y: current.y + v[3])
                    path.addCurve(to: p, control1: c1, control2: c2)
                    current = p; lastControl = c2; lastWasQuadratic = false; lastCommand = "S"
                case "Q":
                    let v = try read(4)
                    let c = CGPoint(x: v[0], y: v[1]), p = CGPoint(x: v[2], y: v[3])
                    path.addQuadCurve(to: p, control: c)
                    current = p; lastControl = c; lastWasQuadratic = true; lastCommand = "Q"
                case "q":
                    let v = try read(4)
                    let c = CGPoint(x: current.x + v[0], y: current.y + v[1])
                    let p = CGPoint(x: current.x + v[2], y: current.y + v[3])
                    path.addQuadCurve(to: p, control: c)
                    current = p; lastControl = c; lastWasQuadratic = true; lastCommand = "Q"
                case "T":
                    let v = try read(2)
                    let c: CGPoint
                    if (lastCommand == "Q" || lastCommand == "T"), let lc = lastControl, lastWasQuadratic {
                        c = CGPoint(x: 2 * current.x - lc.x, y: 2 * current.y - lc.y)
                    } else { c = current }
                    let p = CGPoint(x: v[0], y: v[1])
                    path.addQuadCurve(to: p, control: c)
                    current = p; lastControl = c; lastWasQuadratic = true; lastCommand = "T"
                case "t":
                    let v = try read(2)
                    let c: CGPoint
                    if (lastCommand == "Q" || lastCommand == "T"), let lc = lastControl, lastWasQuadratic {
                        c = CGPoint(x: 2 * current.x - lc.x, y: 2 * current.y - lc.y)
                    } else { c = current }
                    let p = CGPoint(x: current.x + v[0], y: current.y + v[1])
                    path.addQuadCurve(to: p, control: c)
                    current = p; lastControl = c; lastWasQuadratic = true; lastCommand = "T"
                case "A", "a":
                    guard let rx0 = s.nextNumber(), let ry0 = s.nextNumber(), let rot = s.nextNumber(),
                          let large = s.nextFlag(), let sweep = s.nextFlag(),
                          let x0 = s.nextNumber(), let y0 = s.nextNumber() else {
                        throw CardSVGValueError(message: "path data arc error at offset \(s.position)")
                    }
                    var p = CGPoint(x: CGFloat(x0), y: CGFloat(y0))
                    if cmd == "a" { p.x += current.x; p.y += current.y }
                    appendArc(path: path, from: current, to: p, rx: CGFloat(rx0), ry: CGFloat(ry0),
                              rotation: CGFloat(rot), largeArc: large, sweep: sweep)
                    current = p; lastControl = nil; lastWasQuadratic = false; lastCommand = "A"
                default:
                    throw CardSVGValueError(message: "path data unexpected command \(cmd) at offset \(s.position)")
                }
                // implicit repeat: next loop checks whether number follows
                s.skipSeparators()
                if s.index < s.chars.count && s.chars[s.index].isLetter { break }
            }
            // If a letter follows, main loop reads it. If command was null for Z, main loop reads next.
            command = command.flatMap { c -> Character? in
                if c == "Z" || c == "z" { return nil }
                // preserve command for implicit repeats; but if a new letter is next main loop overwrites
                return c
            }
            if s.atEnd { break }
            s.skipSeparators()
            if s.index < s.chars.count && s.chars[s.index].isLetter {
                // leave command as whatever; the letter branch overwrites it
                continue
            }
        }
        return path
    }

    private static func appendArc(path: CGMutablePath, from p0: CGPoint, to p1: CGPoint,
                                  rx rxIn: CGFloat, ry ryIn: CGFloat,
                                  rotation: CGFloat, largeArc: Bool, sweep: Bool) {
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx < 1e-12 || ry < 1e-12 || (abs(p0.x - p1.x) < 1e-12 && abs(p0.y - p1.y) < 1e-12) {
            if abs(p0.x - p1.x) >= 1e-12 || abs(p0.y - p1.y) >= 1e-12 { path.addLine(to: p1) }
            return
        }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1p = cosPhi * dx + sinPhi * dy
        let y1p = -sinPhi * dx + cosPhi * dy
        // correct radii
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let scale = sqrt(lambda)
            rx *= scale; ry *= scale
        }
        let rx2 = rx * rx, ry2 = ry * ry
        let x1p2 = x1p * x1p, y1p2 = y1p * y1p
        let num = max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = rx2 * y1p2 + ry2 * x1p2
        let coef = (largeArc == sweep ? -1.0 : 1.0) * sqrt(den > 0 ? num / den : 0)
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)
        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            let cosA = len > 0 ? min(max(dot / len, -1), 1) : 1
            var a = acos(cosA)
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry
        let theta1 = angle(1, 0, ux, uy)
        var dTheta = angle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2))))
        let delta = dTheta / CGFloat(segments)
        let k = 4.0 / 3.0 * tan(delta / 4)
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let ex = rx * x, ey = ry * y
            return CGPoint(x: cosPhi * ex - sinPhi * ey + cx, y: sinPhi * ex + cosPhi * ey + cy)
        }
        for i in 0..<segments {
            let t1 = theta1 + CGFloat(i) * delta
            let t2 = t1 + delta
            let cos1 = cos(t1), sin1 = sin(t1), cos2 = cos(t2), sin2 = sin(t2)
            let c1 = map(cos1 - k * sin1, sin1 + k * cos1)
            let c2 = map(cos2 + k * sin2, sin2 - k * cos2)
            let end = map(cos2, sin2)
            path.addCurve(to: end, control1: c1, control2: c2)
        }
    }

    /// Encodes a CGPath as SVG path data (absolute commands).
    public static func encode(_ path: CGPath) -> String {
        var out: [String] = []
        func f(_ v: CGFloat) -> String {
            if abs(v - v.rounded()) < 0.0001 { return String(Int(v.rounded())) }
            var s = String(format: "%.4f", Double(v))
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
            return s
        }
        path.applyWithBlock { elementPtr in
            let e = elementPtr.pointee
            switch e.type {
            case .moveToPoint:
                let p = e.points[0]
                out.append("M \(f(p.x)) \(f(p.y))")
            case .addLineToPoint:
                let p = e.points[0]
                out.append("L \(f(p.x)) \(f(p.y))")
            case .addQuadCurveToPoint:
                let c = e.points[0], p = e.points[1]
                out.append("Q \(f(c.x)) \(f(c.y)) \(f(p.x)) \(f(p.y))")
            case .addCurveToPoint:
                let c1 = e.points[0], c2 = e.points[1], p = e.points[2]
                out.append("C \(f(c1.x)) \(f(c1.y)) \(f(c2.x)) \(f(c2.y)) \(f(p.x)) \(f(p.y))")
            case .closeSubpath:
                out.append("Z")
            @unknown default:
                break
            }
        }
        return out.joined(separator: " ")
    }

    public static func transformed(_ path: CGPath, by transform: CGAffineTransform) -> CGPath {
        var t = transform
        return path.copy(using: &t) ?? path
    }
}
