//
//  GeometryLayer.swift
//  koukii
//
//  Created by alexezh on 8/18/25.
//


import Foundation
import UIKit
import CoreGraphics

public struct GeometryLayer: OnionLayer {
    public let id: UUID
    public var name: String
    public var transform: LayerTransform
    public var filters: [LayerFilter]
    public var isVisible: Bool
    public var zOrder: Int
    
    // Geometry-specific properties
    public var shape: GeometryShape
    public var fillColor: String? // hex color string, nil for no fill
    public var fillEndColor: String? // set for a gradient from fillColor at the top to this at the bottom
    public var strokeColor: String? // hex color string, nil for no stroke
    public var strokeWidth: CGFloat
    public var cornerRadius: CGFloat // for rectangles
    /// Cuts holes out of the path where subpaths overlap (a torn sheet of paper)
    public var evenOddFill: Bool?
    
    public let layerType: LayerType = .geometry
    
    public enum GeometryShape: String, Codable, CaseIterable {
        case rectangle = "rectangle"
        case circle = "circle"
        case ellipse = "ellipse"
        case triangle = "triangle"
        case star = "star"
        case polygon = "polygon"
        // Die cuts, also used to clip a photo
        case arch = "arch"
        case heart = "heart"
        case ticket = "ticket"
        case scallop = "scallop"
        case stamp = "stamp"
        case tree = "tree"
        case shield = "shield"
        case diamond = "diamond"
        case blob = "blob"
        case cloud = "cloud"
        case leaf = "leaf"
        case seal = "seal"
        case moon = "moon"
        case wave = "wave"
        // The revealed area and the curled paper of a peeled photo corner
        case peelTopLeft = "peelTopLeft"
        case peelTopRight = "peelTopRight"
        case peelBottomLeft = "peelBottomLeft"
        case peelBottomRight = "peelBottomRight"
        case foldTopLeft = "foldTopLeft"
        case foldTopRight = "foldTopRight"
        case foldBottomLeft = "foldBottomLeft"
        case foldBottomRight = "foldBottomRight"
        // Paper and illustration silhouettes
        case tornPaper = "tornPaper"
        case pumpkin = "pumpkin"
        case bat = "bat"
        case ghost = "ghost"
        case web = "web"
        case spider = "spider"
        case hat = "hat"
        case tombstone = "tombstone"
        case vine = "vine"
        case cat = "cat"
        case perforation = "perforation"
        case sun = "sun"
        case plane = "plane"
        case balloon = "balloon"
        case snowflake = "snowflake"

        public var displayName: String {
            switch self {
            case .rectangle: return "Rectangle"
            case .circle: return "Circle"
            case .ellipse: return "Ellipse"
            case .triangle: return "Triangle"
            case .star: return "Star"
            case .polygon: return "Polygon"
            case .arch: return "Arch"
            case .heart: return "Heart"
            case .ticket: return "Ticket"
            case .scallop: return "Scallop"
            case .stamp: return "Stamp"
            case .tree: return "Tree"
            case .shield: return "Shield"
            case .diamond: return "Diamond"
            case .blob: return "Blob"
            case .cloud: return "Cloud"
            case .leaf: return "Leaf"
            case .seal: return "Seal"
            case .moon: return "Moon"
            case .wave: return "Wave"
            case .peelTopLeft: return "Peel Top Left"
            case .peelTopRight: return "Peel Top Right"
            case .peelBottomLeft: return "Peel Bottom Left"
            case .peelBottomRight: return "Peel Bottom Right"
            case .foldTopLeft: return "Fold Top Left"
            case .foldTopRight: return "Fold Top Right"
            case .foldBottomLeft: return "Fold Bottom Left"
            case .foldBottomRight: return "Fold Bottom Right"
            case .tornPaper: return "Torn Paper"
            case .pumpkin: return "Pumpkin"
            case .bat: return "Bat"
            case .ghost: return "Ghost"
            case .web: return "Web"
            case .spider: return "Spider"
            case .hat: return "Witch Hat"
            case .tombstone: return "Tombstone"
            case .vine: return "Vine"
            case .cat: return "Cat"
            case .perforation: return "Perforation"
            case .sun: return "Sun"
            case .plane: return "Paper Plane"
            case .balloon: return "Balloon"
            case .snowflake: return "Snowflake"
            }
        }
    }
    
    public init(id: UUID = UUID(), name: String = "Shape Layer", transform: LayerTransform = LayerTransform()) {
        self.id = id
        self.name = name
        self.transform = transform
        self.filters = []
        self.isVisible = true
        self.zOrder = 0
        self.shape = .rectangle
        self.fillColor = "#FF0000"
        self.strokeColor = nil
        self.strokeWidth = 1.0
        self.cornerRadius = 0
    }
    
    public func render(in context: CGContext, bounds: CGRect) throws {
        guard isVisible else { return }
        
        context.saveGState()
        defer { context.restoreGState() }
        
        // Apply transform
        context.concatenate(transform.transformMatrix)
        
        // Apply opacity
        context.setAlpha(transform.opacity)

        // Create path based on shape
        let path = createPath()

        // A shadow falls from the shape as a whole, fill and stroke together
        var hasShadow = false
        if let shadow = filters.shadow, let color = UIColor(hex: shadow.color) {
            context.setShadow(offset: shadow.offset, blur: shadow.blur, color: color.cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            hasShadow = true
        }

        // Set fill color
        let fillRule: CGPathFillRule = evenOddFill == true ? .evenOdd : .winding
        if let fillColorHex = fillColor, let fillColor = UIColor(hex: fillColorHex) {
            if let endColor = fillEndColor.flatMap({ UIColor(hex: $0) }),
               let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [fillColor.cgColor, endColor.cgColor] as CFArray,
                locations: nil) {
                context.saveGState()
                context.addPath(path)
                context.clip(using: fillRule)
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: transform.size.height), options: [])
                context.restoreGState()
            } else {
                context.setFillColor(fillColor.cgColor)
                context.addPath(path)
                context.fillPath(using: fillRule)
            }
        }

        // Set stroke color
        if let strokeColorHex = strokeColor, let strokeColor = UIColor(hex: strokeColorHex) {
            context.setStrokeColor(strokeColor.cgColor)
            context.setLineWidth(strokeWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(path)
            context.strokePath()
        }

        if hasShadow {
            context.endTransparencyLayer()
        }
    }
    
    public func naturalSize() -> CGSize {
        return transform.size
    }
    
    public func copy() -> GeometryLayer {
        var copy = GeometryLayer(
            id: UUID(),
            name: name,
            transform: transform
        )
        copy.filters = filters
        copy.isVisible = isVisible
        copy.zOrder = zOrder
        copy.shape = shape
        copy.fillColor = fillColor
        copy.fillEndColor = fillEndColor
        copy.strokeColor = strokeColor
        copy.strokeWidth = strokeWidth
        copy.cornerRadius = cornerRadius
        copy.evenOddFill = evenOddFill
        return copy
    }
    
    private func createPath() -> CGPath {
        shape.path(in: CGRect(origin: .zero, size: transform.size), corner: cornerRadius)
    }
}

extension GeometryLayer.GeometryShape {
    /// This shape's path in `bounds`. `corner` rounds a rectangle, sets an arch's top radius,
    /// a ticket's notch size, or (with no value) sensible defaults for the other die cuts.
    public func path(in bounds: CGRect, corner: CGFloat = 0) -> CGPath {
        let corner = max(corner, 0)
        switch self {
        case .rectangle:
            return corner > 0
                ? CGPath(roundedRect: bounds, cornerWidth: corner, cornerHeight: corner, transform: nil)
                : CGPath(rect: bounds, transform: nil)

        case .circle:
            let radius = min(bounds.width, bounds.height) / 2
            return CGPath(
                ellipseIn: CGRect(x: bounds.midX - radius, y: bounds.midY - radius, width: radius * 2, height: radius * 2),
                transform: nil)

        case .ellipse:
            return CGPath(ellipseIn: bounds, transform: nil)

        case .triangle:
            return Self.polygon(in: [
                CGPoint(x: bounds.midX, y: bounds.minY),
                CGPoint(x: bounds.minX, y: bounds.maxY),
                CGPoint(x: bounds.maxX, y: bounds.maxY)
            ])

        case .star:
            return Self.polygon(in: Self.starPoints(in: bounds))

        case .polygon:
            return Self.polygon(in: Self.regularPolygonPoints(in: bounds, sides: 6))

        case .diamond:
            return Self.polygon(in: [
                CGPoint(x: bounds.midX, y: bounds.minY),
                CGPoint(x: bounds.maxX, y: bounds.midY),
                CGPoint(x: bounds.midX, y: bounds.maxY),
                CGPoint(x: bounds.minX, y: bounds.midY)
            ])

        case .arch:
            return Self.arch(in: bounds, corner: corner)

        case .heart:
            return Self.heart(in: bounds)

        case .ticket:
            return Self.ticket(in: bounds, corner: corner)

        case .scallop:
            return Self.scallop(in: bounds, bump: corner)

        case .stamp:
            return Self.stamp(in: bounds, notch: corner)

        case .tree:
            return Self.tree(in: bounds)

        case .shield:
            return Self.shield(in: bounds)

        case .blob:
            return Self.blob(in: bounds)

        case .cloud:
            return Self.cloud(in: bounds)

        case .leaf:
            return Self.leaf(in: bounds)

        case .seal:
            return Self.seal(in: bounds)

        case .moon:
            return Self.moon(in: bounds)

        case .wave:
            return Self.wave(in: bounds)

        case .peelTopLeft:
            return Self.peel(in: bounds, size: corner, corner: .topLeft, flap: false)

        case .peelTopRight:
            return Self.peel(in: bounds, size: corner, corner: .topRight, flap: false)

        case .peelBottomLeft:
            return Self.peel(in: bounds, size: corner, corner: .bottomLeft, flap: false)

        case .peelBottomRight:
            return Self.peel(in: bounds, size: corner, corner: .bottomRight, flap: false)

        case .foldTopLeft:
            return Self.peel(in: bounds, size: corner, corner: .topLeft, flap: true)

        case .foldTopRight:
            return Self.peel(in: bounds, size: corner, corner: .topRight, flap: true)

        case .foldBottomLeft:
            return Self.peel(in: bounds, size: corner, corner: .bottomLeft, flap: true)

        case .foldBottomRight:
            return Self.peel(in: bounds, size: corner, corner: .bottomRight, flap: true)

        case .tornPaper:
            return Self.tornPaper(in: bounds, corner: corner)

        case .pumpkin:
            return Self.pumpkin(in: bounds)

        case .bat:
            return Self.bat(in: bounds)

        case .ghost:
            return Self.ghost(in: bounds)

        case .web:
            return Self.web(in: bounds)

        case .spider:
            return Self.spider(in: bounds)

        case .hat:
            return Self.hat(in: bounds)

        case .tombstone:
            return Self.tombstone(in: bounds)

        case .vine:
            return Self.vine(in: bounds)

        case .cat:
            return Self.cat(in: bounds)

        case .perforation:
            return Self.perforation(in: bounds)

        case .sun:
            return Self.sun(in: bounds)

        case .plane:
            return Self.plane(in: bounds)

        case .balloon:
            return Self.balloon(in: bounds)

        case .snowflake:
            return Self.snowflake(in: bounds)
        }
    }

    private static func polygon(in points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    private static func starPoints(in bounds: CGRect) -> [CGPoint] {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let outerRadius = min(bounds.width, bounds.height) / 2
        let innerRadius = outerRadius * 0.4
        let points = 5
        return (0..<points * 2).map { i in
            let angle = CGFloat(i) * .pi / CGFloat(points)
            let radius = i % 2 == 0 ? outerRadius : innerRadius
            return CGPoint(x: center.x + cos(angle - .pi / 2) * radius, y: center.y + sin(angle - .pi / 2) * radius)
        }
    }

    private static func regularPolygonPoints(in bounds: CGRect, sides: Int) -> [CGPoint] {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2
        return (0..<sides).map { i in
            let angle = CGFloat(i) * 2 * .pi / CGFloat(sides)
            return CGPoint(x: center.x + cos(angle - .pi / 2) * radius, y: center.y + sin(angle - .pi / 2) * radius)
        }
    }

    /// A rectangle with a rounded top, like a doorway; the bottom stays square
    private static func arch(in bounds: CGRect, corner: CGFloat) -> CGPath {
        let radius = min(corner > 0 ? corner : bounds.width / 2, bounds.width / 2, bounds.height)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.minY + radius))
        path.addArc(
            withCenter: CGPoint(x: bounds.minX + radius, y: bounds.minY + radius), radius: radius,
            startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        path.addLine(to: CGPoint(x: bounds.maxX - radius, y: bounds.minY))
        path.addArc(
            withCenter: CGPoint(x: bounds.maxX - radius, y: bounds.minY + radius), radius: radius,
            startAngle: .pi * 1.5, endAngle: .pi * 2, clockwise: true)
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
        path.close()
        return path.cgPath
    }

    private static func heart(in bounds: CGRect) -> CGPath {
        let width = bounds.width, height = bounds.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.midX, y: bounds.maxY))
        path.addCurve(
            to: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.28),
            controlPoint1: CGPoint(x: bounds.midX - width * 0.5, y: bounds.maxY - height * 0.28),
            controlPoint2: CGPoint(x: bounds.minX, y: bounds.midY))
        path.addCurve(
            to: CGPoint(x: bounds.midX, y: bounds.minY + height * 0.2),
            controlPoint1: CGPoint(x: bounds.minX, y: bounds.minY),
            controlPoint2: CGPoint(x: bounds.midX - width * 0.18, y: bounds.minY))
        path.addCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.28),
            controlPoint1: CGPoint(x: bounds.midX + width * 0.18, y: bounds.minY),
            controlPoint2: CGPoint(x: bounds.maxX, y: bounds.minY))
        path.addCurve(
            to: CGPoint(x: bounds.midX, y: bounds.maxY),
            controlPoint1: CGPoint(x: bounds.maxX, y: bounds.midY),
            controlPoint2: CGPoint(x: bounds.midX + width * 0.5, y: bounds.maxY - height * 0.28))
        path.close()
        return path.cgPath
    }

    /// A ticket: a rectangle with a half-round notch in the middle of each side
    private static func ticket(in bounds: CGRect, corner: CGFloat) -> CGPath {
        let radius = min(
            corner > 0 ? corner : min(bounds.width, bounds.height) * 0.1, bounds.width / 2, bounds.height / 2)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.midY - radius))
        path.addArc(
            withCenter: CGPoint(x: bounds.maxX, y: bounds.midY), radius: radius,
            startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.midY + radius))
        path.addArc(
            withCenter: CGPoint(x: bounds.minX, y: bounds.midY), radius: radius,
            startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false)
        path.close()
        return path.cgPath
    }

    /// A seal: a rectangle whose edges are made of outward half-round scallops
    private static func scallop(in bounds: CGRect, bump: CGFloat) -> CGPath {
        let step = bump > 0 ? bump * 2 : min(bounds.width, bounds.height) / 4
        let across = max(Int((bounds.width / step).rounded()), 2)
        let down = max(Int((bounds.height / step).rounded()), 2)
        let stepX = bounds.width / CGFloat(across)
        let stepY = bounds.height / CGFloat(down)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY))
        for i in 0..<across {
            path.addArc(
                withCenter: CGPoint(x: bounds.minX + (CGFloat(i) + 0.5) * stepX, y: bounds.minY), radius: stepX / 2,
                startAngle: .pi, endAngle: .pi * 2, clockwise: true)
        }
        for i in 0..<down {
            path.addArc(
                withCenter: CGPoint(x: bounds.maxX, y: bounds.minY + (CGFloat(i) + 0.5) * stepY), radius: stepY / 2,
                startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
        }
        for i in 0..<across {
            path.addArc(
                withCenter: CGPoint(x: bounds.maxX - (CGFloat(i) + 0.5) * stepX, y: bounds.maxY), radius: stepX / 2,
                startAngle: 0, endAngle: .pi, clockwise: true)
        }
        for i in 0..<down {
            path.addArc(
                withCenter: CGPoint(x: bounds.minX, y: bounds.maxY - (CGFloat(i) + 0.5) * stepY), radius: stepY / 2,
                startAngle: .pi / 2, endAngle: .pi * 1.5, clockwise: true)
        }
        path.close()
        return path.cgPath
    }

    /// A postage stamp: a rectangle with half-round notches punched in along each edge
    private static func stamp(in bounds: CGRect, notch: CGFloat) -> CGPath {
        let step = notch > 0 ? notch * 2.6 : min(bounds.width, bounds.height) / 6
        let across = max(Int((bounds.width / step).rounded()), 3)
        let down = max(Int((bounds.height / step).rounded()), 3)
        let stepX = bounds.width / CGFloat(across)
        let stepY = bounds.height / CGFloat(down)
        let radiusX = stepX * 0.32
        let radiusY = stepY * 0.32
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY))

        func notchOnTop(_ center: CGPoint) {
            path.addLine(to: CGPoint(x: center.x - radiusX, y: bounds.minY))
            path.addArc(withCenter: center, radius: radiusX, startAngle: .pi, endAngle: 0, clockwise: false)
        }
        func notchOnRight(_ center: CGPoint) {
            path.addLine(to: CGPoint(x: bounds.maxX, y: center.y - radiusY))
            path.addArc(withCenter: center, radius: radiusY, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        }
        func notchOnBottom(_ center: CGPoint) {
            path.addLine(to: CGPoint(x: center.x + radiusX, y: bounds.maxY))
            path.addArc(withCenter: center, radius: radiusX, startAngle: 0, endAngle: .pi, clockwise: false)
        }
        func notchOnLeft(_ center: CGPoint) {
            path.addLine(to: CGPoint(x: bounds.minX, y: center.y + radiusY))
            path.addArc(withCenter: center, radius: radiusY, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false)
        }

        for i in 0..<across {
            notchOnTop(CGPoint(x: bounds.minX + (CGFloat(i) + 0.5) * stepX, y: bounds.minY))
        }
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY))
        for i in 0..<down {
            notchOnRight(CGPoint(x: bounds.maxX, y: bounds.minY + (CGFloat(i) + 0.5) * stepY))
        }
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
        for i in 0..<across {
            notchOnBottom(CGPoint(x: bounds.maxX - (CGFloat(i) + 0.5) * stepX, y: bounds.maxY))
        }
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        for i in 0..<down {
            notchOnLeft(CGPoint(x: bounds.minX, y: bounds.maxY - (CGFloat(i) + 0.5) * stepY))
        }
        path.close()
        return path.cgPath
    }

    /// A fir tree
    private static func tree(in bounds: CGRect) -> CGPath {
        let width = bounds.width, height = bounds.height
        let tier = height / 3.4
        let mid = bounds.midX
        return polygon(in: [
            CGPoint(x: mid, y: bounds.minY),
            CGPoint(x: mid + width * 0.22, y: bounds.minY + tier),
            CGPoint(x: mid + width * 0.12, y: bounds.minY + tier),
            CGPoint(x: mid + width * 0.32, y: bounds.minY + tier * 2),
            CGPoint(x: mid + width * 0.20, y: bounds.minY + tier * 2),
            CGPoint(x: mid + width * 0.42, y: bounds.minY + tier * 3),
            CGPoint(x: mid + width * 0.08, y: bounds.minY + tier * 3),
            CGPoint(x: mid + width * 0.08, y: bounds.maxY),
            CGPoint(x: mid - width * 0.08, y: bounds.maxY),
            CGPoint(x: mid - width * 0.08, y: bounds.minY + tier * 3),
            CGPoint(x: mid - width * 0.42, y: bounds.minY + tier * 3),
            CGPoint(x: mid - width * 0.20, y: bounds.minY + tier * 2),
            CGPoint(x: mid - width * 0.32, y: bounds.minY + tier * 2),
            CGPoint(x: mid - width * 0.12, y: bounds.minY + tier),
            CGPoint(x: mid - width * 0.22, y: bounds.minY + tier)
        ])
    }

    /// A shield: straight top, curved sides meeting at a point
    private static func shield(in bounds: CGRect) -> CGPath {
        let width = bounds.width, height = bounds.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.55))
        path.addCurve(
            to: CGPoint(x: bounds.midX, y: bounds.maxY),
            controlPoint1: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.82),
            controlPoint2: CGPoint(x: bounds.midX + width * 0.18, y: bounds.maxY - height * 0.06))
        path.addCurve(
            to: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.55),
            controlPoint1: CGPoint(x: bounds.midX - width * 0.18, y: bounds.maxY - height * 0.06),
            controlPoint2: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.82))
        path.close()
        return path.cgPath
    }

    /// An organic, rounded blob
    private static func blob(in bounds: CGRect) -> CGPath {
        let width = bounds.width, height = bounds.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.midX, y: bounds.minY))
        path.addCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.45),
            controlPoint1: CGPoint(x: bounds.minX + width * 0.78, y: bounds.minY),
            controlPoint2: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.18))
        path.addCurve(
            to: CGPoint(x: bounds.minX + width * 0.55, y: bounds.maxY),
            controlPoint1: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.75),
            controlPoint2: CGPoint(x: bounds.minX + width * 0.8, y: bounds.maxY))
        path.addCurve(
            to: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.6),
            controlPoint1: CGPoint(x: bounds.minX + width * 0.32, y: bounds.maxY),
            controlPoint2: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.82))
        path.addCurve(
            to: CGPoint(x: bounds.midX, y: bounds.minY),
            controlPoint1: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.3),
            controlPoint2: CGPoint(x: bounds.minX + width * 0.22, y: bounds.minY))
        path.close()
        return path.cgPath
    }

    /// A soft cloud: rounded base with three billows
    private static func cloud(in bounds: CGRect) -> CGPath {
        let width = bounds.width, height = bounds.height
        let parts: [UIBezierPath] = [
            UIBezierPath(
                roundedRect: CGRect(
                    x: bounds.minX + width * 0.08, y: bounds.minY + height * 0.46,
                    width: width * 0.84, height: height * 0.42),
                cornerRadius: height * 0.2),
            UIBezierPath(
                ovalIn: CGRect(
                    x: bounds.minX + width * 0.04, y: bounds.minY + height * 0.28,
                    width: width * 0.44, height: height * 0.5)),
            UIBezierPath(
                ovalIn: CGRect(
                    x: bounds.minX + width * 0.26, y: bounds.minY + height * 0.04,
                    width: width * 0.48, height: height * 0.62)),
            UIBezierPath(
                ovalIn: CGRect(
                    x: bounds.minX + width * 0.52, y: bounds.minY + height * 0.22,
                    width: width * 0.44, height: height * 0.52)),
        ]
        let path = UIBezierPath()
        parts.forEach { path.append($0) }
        return path.cgPath
    }

    /// A leaf, from the bottom left to the top right
    private static func leaf(in bounds: CGRect) -> CGPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        path.addQuadCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY),
            controlPoint: CGPoint(x: bounds.minX, y: bounds.minY))
        path.addQuadCurve(
            to: CGPoint(x: bounds.minX, y: bounds.maxY),
            controlPoint: CGPoint(x: bounds.maxX, y: bounds.maxY))
        path.close()
        return path.cgPath
    }

    /// A round wax seal with softly scalloped edges
    private static func seal(in bounds: CGRect) -> CGPath {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let outer = min(bounds.width, bounds.height) / 2
        let inner = outer * 0.86
        let bumps = 12
        let path = UIBezierPath()
        for index in 0..<bumps {
            let valley = CGFloat(index) * 2 * .pi / CGFloat(bumps) - .pi / 2
            let next = CGFloat(index + 1) * 2 * .pi / CGFloat(bumps) - .pi / 2
            let peak = (valley + next) / 2
            let point = CGPoint(x: center.x + cos(valley) * inner, y: center.y + sin(valley) * inner)
            let tip = CGPoint(x: center.x + cos(peak) * outer, y: center.y + sin(peak) * outer)
            let end = CGPoint(x: center.x + cos(next) * inner, y: center.y + sin(next) * inner)
            if index == 0 { path.move(to: point) }
            path.addQuadCurve(to: end, controlPoint: tip)
        }
        path.close()
        return path.cgPath
    }

    /// A crescent moon opening to the right
    private static func moon(in bounds: CGRect) -> CGPath {
        let width = bounds.width
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.midX, y: bounds.minY))
        path.addQuadCurve(
            to: CGPoint(x: bounds.midX, y: bounds.maxY),
            controlPoint: CGPoint(x: bounds.minX - width * 0.5, y: bounds.midY))
        path.addQuadCurve(
            to: CGPoint(x: bounds.midX, y: bounds.minY),
            controlPoint: CGPoint(x: bounds.minX + width * 0.78, y: bounds.midY))
        path.close()
        return path.cgPath
    }

    /// A band with a wavy top edge and a flat bottom
    private static func wave(in bounds: CGRect) -> CGPath {
        let width = bounds.width, height = bounds.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY + height * 0.35))
        path.addCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY + height * 0.35),
            controlPoint1: CGPoint(x: bounds.minX + width * 0.28, y: bounds.minY + height * 0.02),
            controlPoint2: CGPoint(x: bounds.minX + width * 0.72, y: bounds.minY + height * 0.85))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        path.close()
        return path.cgPath
    }

    private enum PeelCorner { case topLeft, topRight, bottomLeft, bottomRight }

    /// A photo corner peeled back: the revealed area, or the curled paper edge
    private static func peel(in bounds: CGRect, size: CGFloat, corner: PeelCorner, flap: Bool) -> CGPath {
        let shortest = min(bounds.width, bounds.height)
        let s = min(size > 0 ? size : shortest * 0.22, shortest)
        func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            switch corner {
            case .topRight: return CGPoint(x: bounds.maxX - s + u, y: bounds.minY + v)
            case .topLeft: return CGPoint(x: bounds.minX + s - u, y: bounds.minY + v)
            case .bottomRight: return CGPoint(x: bounds.maxX - s + u, y: bounds.maxY - v)
            case .bottomLeft: return CGPoint(x: bounds.minX + s - u, y: bounds.maxY - v)
            }
        }
        let path = UIBezierPath()
        if flap {
            path.move(to: point(0, 0))
            path.addQuadCurve(to: point(s, s), controlPoint: point(s * 0.42, s * 0.58))
            path.addQuadCurve(to: point(0, 0), controlPoint: point(s * 0.2, s * 0.8))
        } else {
            path.move(to: point(0, 0))
            path.addLine(to: point(s, 0))
            path.addLine(to: point(s, s))
            path.addQuadCurve(to: point(0, 0), controlPoint: point(s * 0.42, s * 0.58))
        }
        path.close()
        return path.cgPath
    }

    // MARK: Paper and illustration shapes

    /// A sheet with an irregular tear in the middle; fill it with the even-odd rule to leave the hole open
    private static func tornPaper(in bounds: CGRect, corner: CGFloat) -> CGPath {
        let radius = min(max(corner, 0), min(bounds.width, bounds.height) / 2)
        let sheet = CGMutablePath()
        if radius > 0 {
            sheet.addRoundedRect(in: bounds, cornerWidth: radius, cornerHeight: radius)
        } else {
            sheet.addRect(bounds)
        }
        let hole = CGMutablePath()
        let center = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.46)
        let rx = bounds.width * 0.34
        let ry = bounds.height * 0.31
        let count = 20
        var points: [CGPoint] = []
        for i in 0..<count {
            let angle = CGFloat(i) / CGFloat(count) * 2 * .pi
            let wobble = 1 + 0.10 * sin(CGFloat(i) * 2.7) + 0.07 * cos(CGFloat(i) * 1.9 + 0.7)
            let jitterX = sin(CGFloat(i) * 4.3) * bounds.width * 0.018
            let jitterY = cos(CGFloat(i) * 3.1) * bounds.height * 0.016
            points.append(CGPoint(
                x: center.x + cos(angle) * rx * wobble + jitterX,
                y: center.y + sin(angle) * ry * wobble + jitterY))
        }
        hole.move(to: points[0])
        hole.addLines(between: Array(points.dropFirst()))
        hole.closeSubpath()
        sheet.addPath(hole)
        return sheet
    }

    private static func pumpkin(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let midX = bounds.midX
        let path = UIBezierPath()
        // Stem, then the lobed body in one outline
        path.move(to: CGPoint(x: midX - w * 0.07, y: bounds.minY + h * 0.2))
        path.addLine(to: CGPoint(x: midX - w * 0.06, y: bounds.minY + h * 0.02))
        path.addQuadCurve(
            to: CGPoint(x: midX + w * 0.08, y: bounds.minY),
            controlPoint: CGPoint(x: midX + w * 0.02, y: bounds.minY - h * 0.04))
        path.addLine(to: CGPoint(x: midX + w * 0.07, y: bounds.minY + h * 0.2))
        path.addCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.55),
            controlPoint1: CGPoint(x: midX + w * 0.3, y: bounds.minY + h * 0.15),
            controlPoint2: CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.32))
        path.addCurve(
            to: CGPoint(x: midX, y: bounds.maxY),
            controlPoint1: CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.84),
            controlPoint2: CGPoint(x: midX + w * 0.26, y: bounds.maxY))
        path.addCurve(
            to: CGPoint(x: bounds.minX, y: bounds.minY + h * 0.55),
            controlPoint1: CGPoint(x: midX - w * 0.26, y: bounds.maxY),
            controlPoint2: CGPoint(x: bounds.minX, y: bounds.minY + h * 0.84))
        path.addCurve(
            to: CGPoint(x: midX - w * 0.07, y: bounds.minY + h * 0.2),
            controlPoint1: CGPoint(x: bounds.minX, y: bounds.minY + h * 0.32),
            controlPoint2: CGPoint(x: midX - w * 0.3, y: bounds.minY + h * 0.15))
        path.close()
        return path.cgPath
    }

    private static func bat(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let cx = bounds.midX, cy = bounds.midY
        let path = UIBezierPath()
        path.move(to: CGPoint(x: cx, y: cy - h * 0.18))
        // Left ear and wing
        path.addLine(to: CGPoint(x: cx - w * 0.04, y: cy - h * 0.3))
        path.addLine(to: CGPoint(x: cx - w * 0.08, y: cy - h * 0.16))
        path.addCurve(
            to: CGPoint(x: bounds.minX, y: bounds.minY + h * 0.3),
            controlPoint1: CGPoint(x: cx - w * 0.2, y: cy - h * 0.18),
            controlPoint2: CGPoint(x: cx - w * 0.32, y: bounds.minY + h * 0.08))
        path.addQuadCurve(
            to: CGPoint(x: cx - w * 0.24, y: cy + h * 0.08),
            controlPoint: CGPoint(x: bounds.minX + w * 0.08, y: bounds.minY + h * 0.46))
        path.addQuadCurve(
            to: CGPoint(x: cx - w * 0.1, y: cy + h * 0.22),
            controlPoint: CGPoint(x: cx - w * 0.24, y: cy + h * 0.12))
        path.addQuadCurve(
            to: CGPoint(x: cx, y: cy + h * 0.38),
            controlPoint: CGPoint(x: cx - w * 0.08, y: cy + h * 0.3))
        // Right wing, mirrored
        path.addQuadCurve(
            to: CGPoint(x: cx + w * 0.1, y: cy + h * 0.22),
            controlPoint: CGPoint(x: cx + w * 0.08, y: cy + h * 0.3))
        path.addQuadCurve(
            to: CGPoint(x: cx + w * 0.24, y: cy + h * 0.08),
            controlPoint: CGPoint(x: cx + w * 0.24, y: cy + h * 0.12))
        path.addQuadCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.3),
            controlPoint: CGPoint(x: bounds.maxX - w * 0.08, y: bounds.minY + h * 0.46))
        path.addCurve(
            to: CGPoint(x: cx + w * 0.08, y: cy - h * 0.16),
            controlPoint1: CGPoint(x: cx + w * 0.32, y: bounds.minY + h * 0.08),
            controlPoint2: CGPoint(x: cx + w * 0.2, y: cy - h * 0.18))
        path.addLine(to: CGPoint(x: cx + w * 0.04, y: cy - h * 0.3))
        path.close()
        return path.cgPath
    }

    private static func ghost(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let left = bounds.minX + w * 0.12
        let right = bounds.maxX - w * 0.12
        let cx = bounds.midX
        let top = bounds.minY + h * 0.04
        let shoulder = bounds.minY + h * 0.34
        let bottom = bounds.maxY - h * 0.02
        let path = UIBezierPath()
        path.move(to: CGPoint(x: left, y: shoulder))
        path.addCurve(
            to: CGPoint(x: cx, y: top),
            controlPoint1: CGPoint(x: left, y: top + h * 0.02),
            controlPoint2: CGPoint(x: cx - w * 0.2, y: top))
        path.addCurve(
            to: CGPoint(x: right, y: shoulder),
            controlPoint1: CGPoint(x: cx + w * 0.2, y: top),
            controlPoint2: CGPoint(x: right, y: top + h * 0.02))
        path.addLine(to: CGPoint(x: right, y: bottom))
        let stride = (right - left) / 4
        for index in 0..<4 {
            let targetX = right - stride * CGFloat(index + 1)
            let down = index % 2 == 0
            let control = CGPoint(x: targetX + stride * 0.5, y: bottom + (down ? h * 0.1 : -h * 0.08))
            path.addQuadCurve(to: CGPoint(x: targetX, y: bottom), controlPoint: control)
        }
        path.close()
        return path.cgPath
    }

    /// Fine web lines from the top right corner
    private static func web(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let origin = CGPoint(x: bounds.maxX, y: bounds.minY)
        let path = CGMutablePath()
        let spokes = 6
        var ends: [CGPoint] = []
        for index in 0...spokes {
            let angle = CGFloat.pi / 2 + CGFloat(index) / CGFloat(spokes) * CGFloat.pi / 2
            let dx = cos(angle), dy = sin(angle)
            let tx = abs(dx) > 0.001 ? w / abs(dx) : .greatestFiniteMagnitude
            let ty = abs(dy) > 0.001 ? h / abs(dy) : .greatestFiniteMagnitude
            let t = min(tx, ty)
            let end = CGPoint(x: origin.x + dx * t, y: origin.y + dy * t)
            ends.append(end)
            path.move(to: origin)
            path.addLine(to: end)
        }
        for ring in [0.28, 0.5, 0.72, 0.9] {
            for index in 0..<spokes {
                let a = CGPoint(
                    x: origin.x + (ends[index].x - origin.x) * ring,
                    y: origin.y + (ends[index].y - origin.y) * ring)
                let b = CGPoint(
                    x: origin.x + (ends[index + 1].x - origin.x) * ring,
                    y: origin.y + (ends[index + 1].y - origin.y) * ring)
                let mid = CGPoint(
                    x: origin.x + ((ends[index].x + ends[index + 1].x) / 2 - origin.x) * ring * 0.86,
                    y: origin.y + ((ends[index].y + ends[index + 1].y) / 2 - origin.y) * ring * 0.86)
                path.move(to: a)
                path.addQuadCurve(to: b, control: mid)
            }
        }
        return path
    }

    /// A small spider: body plus eight bent legs
    private static func spider(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let cx = bounds.midX, cy = bounds.midY
        let path = UIBezierPath()
        path.append(UIBezierPath(
            ovalIn: CGRect(x: cx - w * 0.16, y: cy - h * 0.02, width: w * 0.32, height: h * 0.34)))
        path.append(UIBezierPath(
            ovalIn: CGRect(x: cx - w * 0.11, y: cy - h * 0.24, width: w * 0.22, height: h * 0.24)))
        for side in [-1.0, 1.0] as [CGFloat] {
            for (index, y) in [0.02, 0.12, 0.24, 0.32].enumerated() {
                let start = CGPoint(x: cx + side * w * 0.12, y: cy + h * (CGFloat(y) - 0.04))
                let bend = CGPoint(x: cx + side * w * (0.34 + CGFloat(index % 2) * 0.04), y: cy + h * (CGFloat(y) - 0.12))
                let tip = CGPoint(x: cx + side * w * 0.42, y: cy + h * (CGFloat(y) + 0.12))
                path.move(to: start)
                path.addQuadCurve(to: tip, controlPoint: bend)
            }
        }
        return path.cgPath
    }

    private static func hat(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let midX = bounds.midX
        let path = UIBezierPath()
        // Wide brim
        path.append(UIBezierPath(ovalIn: CGRect(
            x: bounds.minX, y: bounds.maxY - h * 0.24, width: w, height: h * 0.22)))
        // Bent cone
        path.move(to: CGPoint(x: midX - w * 0.27, y: bounds.maxY - h * 0.17))
        path.addCurve(
            to: CGPoint(x: midX + w * 0.34, y: bounds.minY + h * 0.06),
            controlPoint1: CGPoint(x: midX - w * 0.12, y: bounds.minY + h * 0.52),
            controlPoint2: CGPoint(x: midX + w * 0.1, y: bounds.minY + h * 0.12))
        path.addCurve(
            to: CGPoint(x: midX + w * 0.29, y: bounds.maxY - h * 0.17),
            controlPoint1: CGPoint(x: midX + w * 0.22, y: bounds.minY + h * 0.5),
            controlPoint2: CGPoint(x: midX + w * 0.38, y: bounds.minY + h * 0.4))
        path.close()
        return path.cgPath
    }

    private static func tombstone(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let left = bounds.minX + w * 0.08
        let right = bounds.maxX - w * 0.08
        let shoulder = bounds.minY + h * 0.34
        let path = UIBezierPath()
        path.move(to: CGPoint(x: left, y: bounds.maxY))
        path.addLine(to: CGPoint(x: left, y: shoulder))
        path.addQuadCurve(
            to: CGPoint(x: bounds.midX, y: bounds.minY),
            controlPoint: CGPoint(x: left + w * 0.04, y: bounds.minY + h * 0.02))
        path.addQuadCurve(
            to: CGPoint(x: right, y: shoulder),
            controlPoint: CGPoint(x: right - w * 0.04, y: bounds.minY + h * 0.02))
        path.addLine(to: CGPoint(x: right, y: bounds.maxY))
        path.close()
        return path.cgPath
    }

    private static func vine(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY + h * 0.3))
        path.addCurve(
            to: CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.55),
            controlPoint1: CGPoint(x: bounds.minX + w * 0.35, y: bounds.minY - h * 0.12),
            controlPoint2: CGPoint(x: bounds.minX + w * 0.65, y: bounds.maxY + h * 0.12))
        return path.cgPath
    }

    /// A sitting cat silhouette
    private static func cat(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let path = UIBezierPath()
        // Body
        path.append(UIBezierPath(
            ovalIn: CGRect(x: bounds.minX + w * 0.18, y: bounds.minY + h * 0.36, width: w * 0.56, height: h * 0.62)))
        // Head
        path.append(UIBezierPath(
            ovalIn: CGRect(x: bounds.minX + w * 0.28, y: bounds.minY + h * 0.16, width: w * 0.38, height: h * 0.36)))
        // Ears
        let ears = UIBezierPath()
        ears.move(to: CGPoint(x: bounds.minX + w * 0.3, y: bounds.minY + h * 0.28))
        ears.addLine(to: CGPoint(x: bounds.minX + w * 0.3, y: bounds.minY))
        ears.addLine(to: CGPoint(x: bounds.minX + w * 0.48, y: bounds.minY + h * 0.2))
        ears.close()
        ears.move(to: CGPoint(x: bounds.maxX - w * 0.3, y: bounds.minY + h * 0.28))
        ears.addLine(to: CGPoint(x: bounds.maxX - w * 0.3, y: bounds.minY))
        ears.addLine(to: CGPoint(x: bounds.maxX - w * 0.48, y: bounds.minY + h * 0.2))
        ears.close()
        path.append(ears)
        // Tail curling up on the right
        let tail = UIBezierPath()
        tail.move(to: CGPoint(x: bounds.minX + w * 0.68, y: bounds.minY + h * 0.86))
        tail.addCurve(
            to: CGPoint(x: bounds.maxX - w * 0.04, y: bounds.minY + h * 0.36),
            controlPoint1: CGPoint(x: bounds.maxX - w * 0.02, y: bounds.minY + h * 0.86),
            controlPoint2: CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.55))
        tail.addCurve(
            to: CGPoint(x: bounds.minX + w * 0.68, y: bounds.minY + h * 0.86),
            controlPoint1: CGPoint(x: bounds.maxX - w * 0.12, y: bounds.minY + h * 0.55),
            controlPoint2: CGPoint(x: bounds.maxX - w * 0.14, y: bounds.minY + h * 0.86))
        tail.close()
        path.append(tail)
        return path.cgPath
    }

    /// A round sun with eight pointed rays
    private static func sun(in bounds: CGRect) -> CGPath {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let outer = min(bounds.width, bounds.height) / 2
        let inner = outer * 0.72
        let points = 16
        let vertices = (0..<points).map { index -> CGPoint in
            let angle = CGFloat(index) * 2 * .pi / CGFloat(points) - .pi / 2
            let radius = index % 2 == 0 ? outer : inner
            return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
        return polygon(in: vertices)
    }

    /// A paper plane pointing right
    private static func plane(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        return polygon(in: [
            CGPoint(x: bounds.minX, y: bounds.minY + h * 0.08),
            CGPoint(x: bounds.maxX, y: bounds.minY + h * 0.5),
            CGPoint(x: bounds.minX, y: bounds.maxY),
            CGPoint(x: bounds.minX + w * 0.38, y: bounds.minY + h * 0.58),
        ])
    }

    /// A balloon with its knot and string
    private static func balloon(in bounds: CGRect) -> CGPath {
        let w = bounds.width, h = bounds.height
        let path = UIBezierPath()
        path.append(UIBezierPath(
            ovalIn: CGRect(x: bounds.midX - w * 0.42, y: bounds.minY, width: w * 0.84, height: h * 0.62)))
        let knot = UIBezierPath()
        knot.move(to: CGPoint(x: bounds.midX - w * 0.12, y: bounds.minY + h * 0.62))
        knot.addLine(to: CGPoint(x: bounds.midX + w * 0.12, y: bounds.minY + h * 0.62))
        knot.addLine(to: CGPoint(x: bounds.midX, y: bounds.minY + h * 0.7))
        knot.close()
        path.append(knot)
        let string = UIBezierPath()
        string.move(to: CGPoint(x: bounds.midX, y: bounds.minY + h * 0.7))
        string.addCurve(
            to: CGPoint(x: bounds.midX + w * 0.08, y: bounds.maxY),
            controlPoint1: CGPoint(x: bounds.midX - w * 0.16, y: bounds.minY + h * 0.8),
            controlPoint2: CGPoint(x: bounds.midX + w * 0.18, y: bounds.minY + h * 0.9))
        path.append(string)
        return path.cgPath
    }

    /// A six-armed snowflake with little branches
    private static func snowflake(in bounds: CGRect) -> CGPath {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2
        let path = CGMutablePath()
        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3 - .pi / 2
            let dir = CGPoint(x: cos(angle), y: sin(angle))
            let tip = CGPoint(x: center.x + dir.x * radius, y: center.y + dir.y * radius)
            path.move(to: center)
            path.addLine(to: tip)
            for side in [-1.0, 1.0] as [CGFloat] {
                let branchAngle = angle + side * .pi / 3
                let branchDir = CGPoint(x: cos(branchAngle), y: sin(branchAngle))
                let base = CGPoint(
                    x: center.x + dir.x * radius * 0.58, y: center.y + dir.y * radius * 0.58)
                let branchTip = CGPoint(
                    x: base.x + branchDir.x * radius * 0.32, y: base.y + branchDir.y * radius * 0.32)
                path.move(to: base)
                path.addLine(to: branchTip)
            }
        }
        return path
    }

    /// A vertical line of small punched holes, as on a ticket stub
    private static func perforation(in bounds: CGRect) -> CGPath {
        let path = CGMutablePath()
        let count = 12
        let diameter = min(bounds.width, bounds.height / CGFloat(count) * 0.45)
        let step = bounds.height / CGFloat(count)
        for index in 0..<count {
            let center = CGPoint(
                x: bounds.midX, y: bounds.minY + step * (CGFloat(index) + 0.5))
            path.addEllipse(in: CGRect(
                x: center.x - diameter / 2, y: center.y - diameter / 2,
                width: diameter, height: diameter))
        }
        return path
    }
}