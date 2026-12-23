import Foundation
import CoreGraphics
import UIKit

public struct CardSVGError: Error, LocalizedError, Equatable {
    public let line: Int
    public let element: String
    public let message: String

    public var errorDescription: String? {
        "line \(line) <\(element)>: \(message)"
    }
}

public struct CardSVGGradient {
    public enum Units {
        case objectBoundingBox
        case userSpaceOnUse
    }

    public enum Coordinate {
        case number(CGFloat)
        case percent(CGFloat) // fraction, e.g. 50% = 0.5
    }

    public struct Stop {
        public let offset: CGFloat
        public let color: CGColor
    }

    public var units: Units = .objectBoundingBox
    public var transform: CGAffineTransform = .identity
    public var stops: [Stop] = []
    // linear
    public var x1: Coordinate? = nil
    public var y1: Coordinate? = nil
    public var x2: Coordinate? = nil
    public var y2: Coordinate? = nil
    // radial
    public var cx: Coordinate? = nil
    public var cy: Coordinate? = nil
    public var r: Coordinate? = nil
    public var fx: Coordinate? = nil
    public var fy: Coordinate? = nil
}

public enum CardSVGPaint {
    case color(CGColor)
    case linear(CardSVGGradient)
    case radial(CardSVGGradient)
}

public struct CardSVGStroke {
    public var paint: CardSVGPaint
    public var width: CGFloat
    public var cap: CGLineCap
    public var join: CGLineJoin
    public var miterLimit: CGFloat
    public var dash: [CGFloat]
    public var dashOffset: CGFloat
    /// From `paint-order: stroke`: the stroke goes under the fill.
    public var strokeFirst: Bool = false
}

public final class CardSVGNode {
    public enum Kind {
        case group([CardSVGNode])
        case shape(CGPath)
        case text(CardSVGTextRun)
        case photoSlot(CGPath)
    }

    public enum Role: Equatable {
        case background
        case caption(CGFloat?)
        case year
    }

    public let kind: Kind
    /// Full transform to card units, parents included (without motion).
    public let ctm: CGAffineTransform
    /// The node's own transform relative to its parent, used while drawing.
    public let localTransform: CGAffineTransform
    public let fill: CardSVGPaint?
    public let fillOpacity: CGFloat
    public let stroke: CardSVGStroke?
    public let strokeOpacity: CGFloat
    public let opacity: CGFloat
    public let clip: CGPath?
    public let blur: CGFloat?
    public let motion: CardSVGMotion?
    public let variant: (set: String, name: String)?
    public let role: Role?
    public let order: Int
    public let fillRule: CGPathFillRule
    public let localBounds: CGRect
    public let line: Int
    public let element: String

    public init(kind: Kind, ctm: CGAffineTransform, localTransform: CGAffineTransform,
         fill: CardSVGPaint?, fillOpacity: CGFloat, stroke: CardSVGStroke?, strokeOpacity: CGFloat, opacity: CGFloat, clip: CGPath?,
         blur: CGFloat?, motion: CardSVGMotion?, variant: (set: String, name: String)?,
         role: Role?, order: Int, fillRule: CGPathFillRule, localBounds: CGRect,
         line: Int, element: String) {
        self.kind = kind
        self.ctm = ctm
        self.localTransform = localTransform
        self.fill = fill
        self.fillOpacity = fillOpacity
        self.stroke = stroke
        self.strokeOpacity = strokeOpacity
        self.opacity = opacity
        self.clip = clip
        self.blur = blur
        self.motion = motion
        self.variant = variant
        self.role = role
        self.order = order
        self.fillRule = fillRule
        self.localBounds = localBounds
        self.line = line
        self.element = element
    }

    public var isMoving: Bool { motion != nil }

    public func containsPhotoSlot() -> Bool {
        switch kind {
        case .photoSlot: return true
        case .group(let children): return children.contains { $0.containsPhotoSlot() }
        default: return false
        }
    }

    public func containsMoving() -> Bool {
        if motion != nil { return true }
        if case .group(let children) = kind { return children.contains { $0.containsMoving() } }
        return false
    }

    public func withLocalTransform(_ transform: CGAffineTransform) -> CardSVGNode {
        CardSVGNode(kind: kind, ctm: ctm, localTransform: transform, fill: fill, fillOpacity: fillOpacity,
                    stroke: stroke, strokeOpacity: strokeOpacity, opacity: opacity, clip: clip, blur: blur, motion: motion, variant: variant,
                    role: role, order: order, fillRule: fillRule, localBounds: localBounds,
                    line: line, element: element)
    }

    public func withVariant(_ newVariant: (set: String, name: String)?) -> CardSVGNode {
        CardSVGNode(kind: kind, ctm: ctm, localTransform: localTransform, fill: fill, fillOpacity: fillOpacity,
                    stroke: stroke, strokeOpacity: strokeOpacity, opacity: opacity, clip: clip, blur: blur, motion: motion, variant: newVariant,
                    role: role, order: order, fillRule: fillRule, localBounds: localBounds,
                    line: line, element: element)
    }
}

public struct CardSVGVariantSet {
    public let name: String
    public let options: [String]
}

public final class CardSVG {
    public let file: String
    public let viewBox: CGRect
    public let loop: CGFloat?
    public let topLevel: [CardSVGNode]
    public let slotIndex: Int
    public let slotPath: CGPath
    public let slotBounds: CGRect
    public let backgroundColors: [String]
    public let variantSets: [CardSVGVariantSet]
    public let hasMotion: Bool
    public let hasBackgroundNode: Bool
    public let dataName: String?
    public let dataCategory: String?
    public let dataTags: [String]
    public let warnings: [String]

    private static let cache = NSCache<NSString, CardSVG>()

    public init(file: String, viewBox: CGRect, loop: CGFloat?, topLevel: [CardSVGNode], slotIndex: Int,
         slotPath: CGPath, slotBounds: CGRect, backgroundColors: [String],
         variantSets: [CardSVGVariantSet], hasMotion: Bool, hasBackgroundNode: Bool,
         dataName: String?, dataCategory: String?, dataTags: [String], warnings: [String]) {
        self.file = file
        self.viewBox = viewBox
        self.loop = loop
        self.topLevel = topLevel
        self.slotIndex = slotIndex
        self.slotPath = slotPath
        self.slotBounds = slotBounds
        self.backgroundColors = backgroundColors
        self.variantSets = variantSets
        self.hasMotion = hasMotion
        self.hasBackgroundNode = hasBackgroundNode
        self.dataName = dataName
        self.dataCategory = dataCategory
        self.dataTags = dataTags
        self.warnings = warnings
    }

    public static func clearCache() {
        cache.removeAllObjects()
        CardSVGTextEngine.clearCaches()
        CardSVGPathData.clearCache()
    }

    public static func load(named name: String) throws -> CardSVG {
        let stem = name.hasSuffix(".svg") ? String(name.dropLast(4)) : name
        if let cached = cache.object(forKey: stem as NSString) { return cached }
        guard let url = resourceURL(named: stem) else {
            throw CardSVGError(line: 0, element: "svg", message: "design file \(stem).svg not found in the bundle")
        }
        let document = try load(url: url, name: stem)
        cache.setObject(document, forKey: stem as NSString)
        return document
    }

    public static func load(url: URL, name: String? = nil) throws -> CardSVG {
        let data = try Data(contentsOf: url)
        let stem = name ?? url.deletingPathExtension().lastPathComponent
        return try parse(data: data, name: stem)
    }

    public static func parse(data: Data, name: String = "test") throws -> CardSVG {
        try CardSVGParser(name: name, data: data).parse()
    }

    public static func parseString(_ string: String, name: String = "test") throws -> CardSVG {
        try parse(data: Data(string.utf8), name: name)
    }

    private static func resourceURL(named stem: String) -> URL? {
        var bundles: [Bundle] = [Bundle.main]
        for bundle in Bundle.allBundles where bundle !== Bundle.main {
            bundles.append(bundle)
        }
        let subdirectories: [String?] = [
            nil, "ecard/designs/svg", "designs/svg", "svg",
            "koukii/ecard/designs/svg", "ecard/designs"
        ]
        for bundle in bundles {
            for sub in subdirectories {
                if let url = bundle.url(forResource: stem, withExtension: "svg", subdirectory: sub) {
                    return url
                }
            }
        }
        // The test bundle may hold resources next to the test executable.
        if let testBundle = Bundle.allBundles.first(where: { $0.bundleURL.pathExtension == "xctest" }),
           let url = testBundle.url(forResource: stem, withExtension: "svg") {
            return url
        }
        return nil
    }

    public func variantSelection(for values: [String: CGFloat]) -> [String: String] {
        var result: [String: String] = [:]
        for set in variantSets where !set.options.isEmpty {
            let raw = values[set.name] ?? 0
            let index = min(max(Int(raw.rounded()), 0), set.options.count - 1)
            result[set.name] = set.options[index]
        }
        return result
    }

    public func chosenBackground(values: [String: CGFloat]) -> String? {
        guard let raw = values["background"] else { return nil }
        guard !backgroundColors.isEmpty else { return nil }
        let index = min(max(Int(raw.rounded()), 0), backgroundColors.count - 1)
        return backgroundColors[index]
    }

    public func defaultBackground() -> String? {
        backgroundColors.first
    }

    /// Where the photo goes on a card of this size: the slot, scaled.
    public func photoFrame(size: CGSize) -> CGRect {
        let k = viewBox.width > 0 ? size.width / viewBox.width : 0
        return CGRect(x: slotBounds.minX * k, y: slotBounds.minY * k,
                      width: slotBounds.width * k, height: slotBounds.height * k)
    }

    /// Onion layers for one frame, in draw order.
    /// The photo is made by the caller for the frame `photoFrame(size:)` gives (an empty image layer when nil).
    public func layers(size: CGSize, values: [String: CGFloat] = [:], photoLayer makePhoto: ((CGRect) -> ImageLayer)? = nil,
                caption: String? = nil, thumbnail: Bool = false) -> [AnyOnionLayer] {
        let k = viewBox.width > 0 ? size.width / viewBox.width : 0
        let frame = photoFrame(size: size)
        let chosen = chosenBackground(values: values)

        // Clip path in the photo layer's own coordinates.
        var localTransform = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: -frame.minX, ty: -frame.minY)
        let localSlotPath = slotPath.copy(using: &localTransform) ?? slotPath
        let clipData = CardSVGPathData.encode(localSlotPath)

        var photoLayer: ImageLayer
        if let makePhoto {
            photoLayer = makePhoto(frame)
        } else {
            photoLayer = ImageLayer(name: "Photo", transform: LayerTransform(position: frame.origin, size: frame.size))
            photoLayer.contentMode = .scaleAspectFill
        }
        photoLayer.clipPathData = clipData

        var layers: [AnyOnionLayer] = []
        var order = 0
        func addBand(_ indices: [Int], moving: Bool, name: String, frozenTime: CGFloat? = nil) {
            guard !indices.isEmpty else { return }
            var bandValues = values
            if moving {
                // moving bands carry the frame time (already in values)
            } else {
                bandValues.removeValue(forKey: "_time")
            }
            if let frozenTime {
                bandValues["_time"] = frozenTime
            }
            // Keep only the colour and variant keys this band can use.
            var used: Set<String> = ["background"]
            var bandHasMotion = false
            for index in indices where index >= 0 && index < topLevel.count {
                let node = topLevel[index]
                if node.motion != nil { bandHasMotion = true }
                var sets = Set<String>()
                collectVariantSets(in: node, into: &sets)
                used.formUnion(sets)
            }
            var filtered = bandValues.filter { used.contains($0.key) || $0.key == "_time" }
            if !moving && frozenTime == nil {
                filtered.removeValue(forKey: "_time")
            }
            _ = bandHasMotion
            let layer = SvgLayer(name: name, transform: LayerTransform(position: .zero, size: size),
                                 file: file, band: indices, values: filtered, caption: caption,
                                 background: chosen)
            layers.append(.svg(layer))
            order += 1
        }

        let before = Array(topLevel.indices.prefix(slotIndex))
        let after = Array(topLevel.indices.dropFirst(slotIndex + 1))

        if thumbnail {
            // Thumbnails are still: draw every node, with moving nodes frozen at 0.5,
            // in the same above/below bands so the picture matches the frame at 0.5.
            addBand(before, moving: false, name: "Below", frozenTime: 0.5)
            addPhoto(photoLayer, to: &layers)
            addBand(after, moving: false, name: "Above", frozenTime: 0.5)
            return layers
        }

        // Cut each side at moving runs; adjacent still nodes form one still band.
        func addSide(_ indices: [Int], below: Bool) {
            var run: [Int] = []
            var runMoving: Bool? = nil
            func flush() {
                guard let moving = runMoving, !run.isEmpty else { run.removeAll(); return }
                let name: String
                if moving { name = below ? "Motion Below" : "Motion" }
                else { name = below ? "Below" : "Above" }
                addBand(run, moving: moving, name: name)
                run.removeAll()
                runMoving = nil
            }
            for index in indices {
                let moving = topLevel[index].motion != nil
                if runMoving != moving { flush(); runMoving = moving }
                run.append(index)
            }
            flush()
        }

        addSide(before, below: true)
        addPhoto(photoLayer, to: &layers)
        addSide(after, below: false)
        return layers
    }

    private func addPhoto(_ layer: ImageLayer, to layers: inout [AnyOnionLayer]) {
        layers.append(.image(layer))
    }

    private func collectVariantSets(in node: CardSVGNode, into sets: inout Set<String>) {
        if let variant = node.variant { sets.insert(variant.set) }
        if case .group(let children) = node.kind {
            for child in children { collectVariantSets(in: child, into: &sets) }
        }
    }
}

public func cardSVGScale(_ transform: CGAffineTransform) -> CGFloat {
    let det = abs(transform.a * transform.d - transform.b * transform.c)
    return sqrt(det)
}
