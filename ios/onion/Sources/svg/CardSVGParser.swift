import Foundation
import UIKit
import CoreGraphics
import CoreText

public final class SVGRawElement {
    public let name: String
    public let attributes: [String: String]
    public let line: Int
    public var children: [SVGRawElement] = []
    public var text: String = ""

    public init(name: String, attributes: [String: String], line: Int) {
        self.name = name
        self.attributes = attributes
        self.line = line
    }
}

private final class SVGXMLDelegate: NSObject, XMLParserDelegate {
    var root: SVGRawElement?
    var stack: [SVGRawElement] = []
    var parseError: String?
    var parseErrorLine: Int = 1

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let element = SVGRawElement(name: qName ?? elementName, attributes: attributeDict, line: parser.lineNumber)
        if let parent = stack.last {
            parent.children.append(element)
        } else {
            if root == nil { root = element }
        }
        stack.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            stack.last?.text += text
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError.localizedDescription
        self.parseErrorLine = parser.lineNumber
    }
}

private struct CardSVGStyle {
    var fill: CardSVGPaint? = .color(CardSVGValues.makeColor(0, 0, 0, 1))
    var stroke: CardSVGPaint? = nil
    var fillOpacity: CGFloat = 1
    var strokeOpacity: CGFloat = 1
    var strokeWidth: CGFloat = 1
    var strokeLineCap: CGLineCap = .butt
    var strokeLineJoin: CGLineJoin = .miter
    var strokeMiterLimit: CGFloat = 4
    var strokeDashArray: [CGFloat] = []
    var strokeDashOffset: CGFloat = 0
    var fillRule: CGPathFillRule = .winding
    var fontFamilies: [String] = []
    var fontSize: CGFloat = 16
    var fontWeight: CGFloat = 400
    var fontItalic: Bool = false
    var letterSpacing: CGFloat = 0
    var textAnchor: CardSVGTextAnchor = .start
    /// `paint-order: stroke`: the stroke is drawn under the fill (outlined lettering).
    var strokeFirst: Bool = false

    func textStyle(fill: CardSVGPaint?, stroke: CardSVGStroke?) -> CardSVGTextStyle {
        CardSVGTextStyle(fontFamilies: fontFamilies, fontSize: fontSize, fontWeight: fontWeight,
                         italic: fontItalic, letterSpacing: letterSpacing, anchor: textAnchor,
                         fill: fill, fillOpacity: fillOpacity, stroke: stroke, strokeOpacity: strokeOpacity)
    }
}

public final class CardSVGParser {
    private let name: String
    private let data: Data
    private var root: SVGRawElement!
    private var ids: [String: SVGRawElement] = [:]
    private var gradients: [String: CardSVGGradient] = [:]
    private var clipPaths: [String: CGPath] = [:]
    private var filters: [String: CGFloat] = [:]
    private var gradientElements: [SVGRawElement] = []
    private var clipElements: [SVGRawElement] = []
    private var maskElements: [SVGRawElement] = []
    private var filterElements: [SVGRawElement] = []
    private var warnings: [String] = []
    private var nodeOrder = 0
    private var slotCount = 0
    private var variantSets: [CardSVGVariantSet] = []
    private var variantOptions: [String: [String]] = [:]
    private var variantSetOrder: [String] = []
    private var hasMotion = false
    private var hasBackgroundNode = false
    private var backgroundFill: CardSVGPaint? = nil
    private var rootLoop: CGFloat? = nil
    private var rootIsRoot = false
    private var gradientVisiting: Set<String> = []
    private var clipVisiting: Set<String> = []
    private var mergedAttributeCache: [ObjectIdentifier: [String: String]] = [:]
    private var shapePathCache: [ObjectIdentifier: CGPath] = [:]
    /// The rules of the design's `<style>` elements, in file order: `.name { property: value; }`.
    private var classRules: [(name: String, line: Int, declarations: [(String, String)])] = []

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    // MARK: - Attribute sets

    private static let presentationAttrs: Set<String> = [
        "fill", "stroke", "fill-opacity", "stroke-opacity", "opacity",
        "stroke-width", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit",
        "stroke-dasharray", "stroke-dashoffset", "fill-rule", "transform",
        "clip-path", "mask", "filter", "display",
        "font-family", "font-size", "font-weight", "font-style", "letter-spacing", "text-anchor",
        "paint-order"
    ]
    private static let motionAttrs: Set<String> = [
        "data-anim", "data-period", "data-delay", "data-origin", "data-from", "data-to", "data-steps"
    ]
    private static let geometryNames: Set<String> = ["path", "rect", "circle", "ellipse", "line", "polyline", "polygon"]
    private static let shapeSlotNames: Set<String> = ["rect", "path", "circle", "ellipse"]
    private static let allElements: Set<String> = [
        "svg", "g", "defs", "symbol", "use", "path", "rect", "circle", "ellipse", "line",
        "polyline", "polygon", "text", "linearGradient", "radialGradient", "stop",
        "clipPath", "mask", "filter", "feGaussianBlur", "image", "title", "desc", "style"
    ]
    /// Elements that are read but never drawn. A `style` holds the design's classes.
    private static let notDrawn: Set<String> = ["title", "desc", "style"]
    private static let definitionOnly: Set<String> = [
        "linearGradient", "radialGradient", "stop", "clipPath", "mask", "filter",
        "feGaussianBlur", "symbol"
    ]

    private func allowedAttributes(for element: SVGRawElement) -> Set<String>? {
        var allowed = Self.presentationAttrs
        allowed.formUnion(["id", "class"])
        switch element.name {
        case "svg":
            allowed.formUnion(["viewBox", "width", "height", "data-loop", "data-name", "data-category", "data-tags", "data-colors"])
            // Root accepts only the attributes in §2.2; presentation attributes are accepted for convenience.
            return allowed
        case "g":
            allowed.formUnion(Self.motionAttrs)
            allowed.formUnion(["data-variant"])
            return allowed
        case "symbol":
            allowed.formUnion(["data-variant"])
            return allowed
        case "defs", "clipPath":
            allowed = ["id", "class"]
            if element.name == "clipPath" { allowed.formUnion(["clipPathUnits", "transform"]) }
            return allowed
        case "use":
            allowed.formUnion(["href", "xlink:href", "x", "y"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "text":
            allowed.formUnion(["x", "y", "data-slot", "data-width", "data-text"])
            return allowed
        case "image":
            allowed.formUnion(["x", "y", "width", "height", "data-slot", "preserveAspectRatio"])
            return allowed
        case "path":
            allowed.formUnion(["d", "data-slot", "data-role"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "rect":
            allowed.formUnion(["x", "y", "width", "height", "rx", "ry", "data-slot", "data-role"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "circle":
            allowed.formUnion(["cx", "cy", "r", "data-slot", "data-role"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "ellipse":
            allowed.formUnion(["cx", "cy", "rx", "ry", "data-slot", "data-role"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "line":
            allowed.formUnion(["x1", "y1", "x2", "y2", "data-role"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "polyline", "polygon":
            allowed.formUnion(["points", "data-role"])
            allowed.formUnion(Self.motionAttrs)
            return allowed
        case "linearGradient":
            return ["id", "class", "href", "xlink:href", "gradientUnits", "gradientTransform",
                    "spreadMethod", "x1", "y1", "x2", "y2"]
        case "radialGradient":
            return ["id", "class", "href", "xlink:href", "gradientUnits", "gradientTransform",
                    "spreadMethod", "cx", "cy", "r", "fx", "fy"]
        case "stop":
            return ["id", "class", "offset", "stop-color", "stop-opacity", "style"]
        case "mask":
            return ["id", "class"]
        case "filter":
            return ["id", "class", "x", "y", "width", "height"]
        case "feGaussianBlur":
            return ["id", "class", "stdDeviation"]
        default:
            return nil
        }
    }

    private func mergedAttributes(_ element: SVGRawElement) throws -> [String: String] {
        let key = ObjectIdentifier(element)
        if let cached = mergedAttributeCache[key] { return cached }
        guard let allowed = allowedAttributes(for: element) else {
            throw CardSVGError(line: element.line, element: element.name, message: "unsupported element")
        }
        for key in element.attributes.keys {
            if key == "style" { continue }
            if key.hasPrefix("xmlns") { continue }
            if key == "visibility" {
                throw CardSVGError(line: element.line, element: element.name, message: "visibility is not supported")
            }
            if key == "xlink:href" && allowed.contains("href") { continue }
            if !allowed.contains(key) {
                if key.hasPrefix("data-") {
                    throw CardSVGError(line: element.line, element: element.name, message: "unsupported attribute \(key)")
                }
                throw CardSVGError(line: element.line, element: element.name, message: "unsupported attribute \(key)")
            }
        }
        var result = element.attributes
        let classes = Set((element.attributes["class"] ?? "").split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init))
        if !classes.isEmpty && !classRules.isEmpty {
            let classAllowed: Set<String> = allowed.contains("fill") ? Self.presentationAttrs
                : element.name == "stop" ? ["stop-color", "stop-opacity"] : []
            for rule in classRules where classes.contains(rule.name) {
                for (property, value) in rule.declarations {
                    guard classAllowed.contains(property) else {
                        throw CardSVGError(line: element.line, element: element.name,
                                           message: "class .\(rule.name) sets \(property), which \(element.name) does not take")
                    }
                    result[property] = value
                }
            }
        }
        if let style = element.attributes["style"] {
            guard allowed.contains("fill") || element.name == "stop" else {
                throw CardSVGError(line: element.line, element: element.name, message: "style attribute is not supported on \(element.name)")
            }
            for piece in style.split(separator: ";", omittingEmptySubsequences: true) {
                let parts = piece.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else {
                    throw CardSVGError(line: element.line, element: element.name, message: "invalid style entry \(piece)")
                }
                let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if key == "visibility" {
                    throw CardSVGError(line: element.line, element: element.name, message: "visibility is not supported")
                }
                let styleAllowed = allowed.contains("fill") ? Self.presentationAttrs : ["stop-color", "stop-opacity"]
                guard styleAllowed.contains(key) else {
                    throw CardSVGError(line: element.line, element: element.name, message: "unsupported style property \(key)")
                }
                result[key] = value
            }
        }
        mergedAttributeCache[key] = result
        return result
    }

    // MARK: - XML

    private func parseXML() throws {
        let parser = XMLParser(data: data)
        let delegate = SVGXMLDelegate()
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        guard parser.parse(), delegate.parseError == nil, let rawRoot = delegate.root else {
            let message = delegate.parseError ?? "the file is not valid XML"
            throw CardSVGError(line: max(1, delegate.parseErrorLine), element: "svg", message: message)
        }
        root = rawRoot
        guard root.name == "svg" else {
            throw CardSVGError(line: root.line, element: root.name, message: "the root element must be svg")
        }
    }

    /// Reads every `<style>`: only `.class` selectors (comma lists allowed) with presentation properties.
    /// `transform` is not allowed in a class: CSS and SVG read it differently.
    private func parseStylesheets() throws {
        func scan(_ element: SVGRawElement, parent: SVGRawElement?) throws {
            if element.name == "style" {
                guard let parent, parent === root || parent.name == "defs" else {
                    throw CardSVGError(line: element.line, element: "style", message: "style must be a child of svg or defs")
                }
                for key in element.attributes.keys where key != "id" && key != "type" {
                    throw CardSVGError(line: element.line, element: "style", message: "unsupported attribute \(key)")
                }
                guard element.children.isEmpty else {
                    throw CardSVGError(line: element.line, element: "style", message: "style holds only CSS text")
                }
                try parseCSS(element.text, line: element.line)
                return
            }
            for child in element.children { try scan(child, parent: element) }
        }
        try scan(root, parent: nil)
    }

    private func parseCSS(_ text: String, line: Int) throws {
        var css = text
        while let open = css.range(of: "/*") {
            guard let close = css.range(of: "*/", range: open.upperBound..<css.endIndex) else {
                throw CardSVGError(line: line, element: "style", message: "unclosed comment")
            }
            css.removeSubrange(open.lowerBound..<close.upperBound)
        }
        let allowed = Self.presentationAttrs.subtracting(["transform"]).union(["stop-color", "stop-opacity"])
        let blocks = css.split(separator: "}", omittingEmptySubsequences: false)
        for (index, block) in blocks.enumerated() {
            let body = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { continue }
            guard index < blocks.count - 1, let brace = body.firstIndex(of: "{") else {
                throw CardSVGError(line: line, element: "style", message: "invalid rule \(body.prefix(40))")
            }
            let selectors = body[..<brace].split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            var names: [String] = []
            for selector in selectors {
                let name = selector.dropFirst()
                guard selector.hasPrefix("."), !name.isEmpty,
                      name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                    throw CardSVGError(line: line, element: "style", message: "only .class selectors are supported: \(selector)")
                }
                names.append(String(name))
            }
            var declarations: [(String, String)] = []
            for piece in body[body.index(after: brace)...].split(separator: ";") {
                let entry = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                if entry.isEmpty { continue }
                let parts = entry.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard parts.count == 2, !parts[1].isEmpty else {
                    throw CardSVGError(line: line, element: "style", message: "invalid declaration \(entry)")
                }
                guard !parts[1].contains("!important") else {
                    throw CardSVGError(line: line, element: "style", message: "!important is not supported")
                }
                guard allowed.contains(parts[0]) else {
                    throw CardSVGError(line: line, element: "style", message: "unsupported property \(parts[0]) in a class")
                }
                declarations.append((parts[0], parts[1]))
            }
            for name in names { classRules.append((name: name, line: line, declarations: declarations)) }
        }
    }

    private func validateTree(_ element: SVGRawElement) throws {
        guard Self.allElements.contains(element.name) else {
            throw CardSVGError(line: element.line, element: element.name, message: "unsupported element")
        }
        if element.name == "svg" && element !== root {
            throw CardSVGError(line: element.line, element: element.name, message: "nested svg is not supported")
        }
        if Self.notDrawn.contains(element.name) { return }
        if element.name == "symbol" && element.attributes["viewBox"] != nil {
            throw CardSVGError(line: element.line, element: element.name, message: "viewBox on a symbol is not supported")
        }
        // Validate attributes enough to reject unknown names anywhere in the tree.
        if element.name != "linearGradient" && element.name != "radialGradient" &&
            element.name != "stop" && element.name != "filter" && element.name != "feGaussianBlur" &&
            element.name != "clipPath" && element.name != "mask" && element.name != "defs" {
            _ = try mergedAttributes(element)
        } else {
            _ = try mergedAttributes(element)
        }
        for child in element.children { try validateTree(child) }
    }

    private func validatePlacement(_ element: SVGRawElement, inDefs: Bool) throws {
        let nowInDefs = inDefs || element.name == "defs"
        if Self.notDrawn.contains(element.name) { return }
        if Self.definitionOnly.contains(element.name) && !nowInDefs {
            throw CardSVGError(line: element.line, element: element.name, message: "\(element.name) must be inside defs")
        }
        if element.name == "defs" && inDefs {
            throw CardSVGError(line: element.line, element: element.name, message: "defs cannot be nested")
        }
        for child in element.children { try validatePlacement(child, inDefs: nowInDefs) }
    }

    private func collectIDs(_ element: SVGRawElement) throws {
        if Self.notDrawn.contains(element.name) { return }
        if let id = element.attributes["id"] {
            if id.isEmpty {
                throw CardSVGError(line: element.line, element: element.name, message: "empty id")
            }
            if ids[id] != nil {
                throw CardSVGError(line: element.line, element: element.name, message: "duplicate id \(id)")
            }
            ids[id] = element
        }
        for child in element.children { try collectIDs(child) }
    }

    private func visit(_ element: SVGRawElement, _ block: (SVGRawElement) throws -> Void) rethrows {
        try block(element)
        for child in element.children where !Self.notDrawn.contains(child.name) {
            try visit(child, block)
        }
    }

    // MARK: - Entry

    public func parse() throws -> CardSVG {
        try parseXML()
        try parseStylesheets()
        try validateTree(root)
        try collectIDs(root)
        try validatePlacement(root, inDefs: false)

        var gradientsToBuild: [SVGRawElement] = []
        visit(root) { el in
            switch el.name {
            case "linearGradient", "radialGradient": gradientsToBuild.append(el)
            case "clipPath": clipElements.append(el)
            case "mask": maskElements.append(el)
            case "filter": filterElements.append(el)
            default: break
            }
        }
        for el in gradientsToBuild { _ = try buildGradient(el) }
        for el in clipElements { try buildClipPath(el, isMask: false) }
        for el in maskElements { try buildClipPath(el, isMask: true) }
        for el in filterElements { try buildFilter(el) }

        let rootAttrs = try mergedAttributes(root)
        guard let viewBoxRaw = rootAttrs["viewBox"] else {
            throw CardSVGError(line: root.line, element: "svg", message: "viewBox is required")
        }
        let vb: [CGFloat]
        do { vb = try CardSVGValues.numbers(viewBoxRaw) } catch {
            throw CardSVGError(line: root.line, element: "svg", message: "invalid viewBox")
        }
        guard vb.count == 4, vb[0] == 0, vb[1] == 0, vb[2] > 0, vb[3] > 0 else {
            throw CardSVGError(line: root.line, element: "svg", message: "viewBox must start at 0 0 and have a positive size")
        }
        let viewBox = CGRect(x: vb[0], y: vb[1], width: vb[2], height: vb[3])

        var loop: CGFloat? = nil
        if let loopRaw = rootAttrs["data-loop"] {
            guard let v = CardSVGValues.number(loopRaw), v > 0 else {
                throw CardSVGError(line: root.line, element: "svg", message: "invalid data-loop \(loopRaw)")
            }
            loop = v
        }
        rootLoop = loop

        var rootStyle = CardSVGStyle()
        if rootAttrs["data-role"] != nil { /* root doesn't have data-role */ }
        try applyStyle(rootAttrs, to: &rootStyle, line: root.line, element: "svg", allowNone: false)
        var baseCTM = CGAffineTransform.identity
        if let t = rootAttrs["transform"] {
            do { baseCTM = try CardSVGValues.transform(t) } catch {
                throw CardSVGError(line: root.line, element: "svg", message: "invalid transform")
            }
        }

        var dataColors: [String] = []
        if let colorsRaw = rootAttrs["data-colors"] {
            dataColors = colorsRaw.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            for c in dataColors {
                if CardSVGValues.color(c) == nil {
                    throw CardSVGError(line: root.line, element: "svg", message: "invalid colour \(c) in data-colors")
                }
            }
        }

        let rawNodes = try walkChildren(root, parentStyle: rootStyle, parentCTM: baseCTM,
                                        ancestorMoving: false, useStack: [], depth: 0)
        let compressed = flattenPlainGroups(rawNodes)
        let topLevel = try flattenTopLevel(compressed)

        guard slotCount == 1 else {
            throw CardSVGError(line: root.line, element: "svg", message: slotCount == 0 ? "exactly one photo slot is required" : "more than one photo slot")
        }
        var slotIdx: Int? = nil
        for (index, node) in topLevel.enumerated() {
            if case .photoSlot = node.kind { slotIdx = index; break }
        }
        guard let slotIndex = slotIdx else {
            throw CardSVGError(line: root.line, element: "svg", message: "put the photo slot outside groups with opacity or clips")
        }
        let slotNode = topLevel[slotIndex]
        guard case .photoSlot(let slotLocalPath) = slotNode.kind else {
            fatalError("slot index must point to a photo slot")
        }
        var slotTransform = slotNode.ctm
        var slotPath = slotLocalPath.copy(using: &slotTransform) ?? slotLocalPath
        if let clip = slotNode.clip {
            let intersected = slotPath.intersection(clip)
            if !intersected.isEmpty { slotPath = intersected }
        }
        let slotBounds = slotPath.boundingBoxOfPath
        guard !slotBounds.isEmpty, slotBounds.width > 0, slotBounds.height > 0 else {
            throw CardSVGError(line: slotNode.line, element: slotNode.element, message: "the photo slot has an empty outline")
        }

        // Background colour palette.
        var backgroundColors = dataColors
        if backgroundColors.isEmpty {
            if hasBackgroundNode {
                if let fill = backgroundFill {
                    switch fill {
                    case .color(let c):
                        backgroundColors = [CardSVGValues.colorHex(c)]
                    case .linear(let g), .radial(let g):
                        if let first = g.stops.first {
                            backgroundColors = [CardSVGValues.colorHex(first.color)]
                        }
                    }
                }
            }
        }
        if backgroundColors.isEmpty { backgroundColors = ["#FFFFFF"] }

        // Variant sets are in first-appearance order; each set has unique option names.
        let sets = variantSetOrder.map { CardSVGVariantSet(name: $0, options: variantOptions[$0] ?? []) }

        if let loop, loop <= 0 { rootLoop = nil }

        // Motion requires a loop; CardSVGMotion.parse checks it at the node. Validate periods fit.
        let dataName = rootAttrs["data-name"]
        let dataCategory = rootAttrs["data-category"]
        let dataTags = (rootAttrs["data-tags"] ?? "").split(separator: ",").map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }

        #if DEBUG
        for w in warnings { print("CardSVG \(name): \(w)") }
        #endif

        return CardSVG(file: name, viewBox: viewBox, loop: loop, topLevel: topLevel,
                       slotIndex: slotIndex, slotPath: slotPath, slotBounds: slotBounds,
                       backgroundColors: backgroundColors, variantSets: sets,
                       hasMotion: hasMotion, hasBackgroundNode: hasBackgroundNode,
                       dataName: dataName, dataCategory: dataCategory, dataTags: dataTags,
                       warnings: warnings)
    }

    // MARK: - Style and attribute parsing

    private func numberAttr(_ attrs: [String: String], _ key: String, default def: CGFloat = 0,
                            line: Int, element: String) throws -> CGFloat {
        guard let raw = attrs[key] else { return def }
        guard let v = CardSVGValues.number(raw) else {
            throw CardSVGError(line: line, element: element, message: "invalid number for \(key): \(raw)")
        }
        return v
    }

    private func lengthAttr(_ attrs: [String: String], _ key: String, default def: CGFloat? = nil,
                            line: Int, element: String) throws -> CGFloat {
        guard let raw = attrs[key] else {
            if let def { return def }
            throw CardSVGError(line: line, element: element, message: "missing \(key)")
        }
        do { return try CardSVGValues.length(raw, percentBase: nil) } catch {
            throw CardSVGError(line: line, element: element, message: "invalid length for \(key): \(raw)")
        }
    }

    private func opacityAttr(_ attrs: [String: String], _ key: String, line: Int, element: String) throws -> CGFloat {
        guard let raw = attrs[key] else { return 1 }
        guard let v = CardSVGValues.number(raw), v >= 0, v <= 1 else {
            throw CardSVGError(line: line, element: element, message: "\(key) must be between 0 and 1")
        }
        return v
    }

    private func resolvePaint(_ raw: String, line: Int, element: String, context: String) throws -> CardSVGPaint? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased() == "none" { return nil }
        if s.lowercased() == "currentcolor" {
            throw CardSVGError(line: line, element: element, message: "currentColor is not supported")
        }
        if s.lowercased().hasPrefix("url(") {
            guard s.hasSuffix(")") else {
                throw CardSVGError(line: line, element: element, message: "invalid paint \(raw)")
            }
            let inner = String(s.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard inner.hasPrefix("#"), inner.count > 1 else {
                throw CardSVGError(line: line, element: element, message: "paint reference must be a local id")
            }
            let id = String(inner.dropFirst())
            guard let gradientElement = ids[id] else {
                throw CardSVGError(line: line, element: element, message: "unknown paint reference #\(id)")
            }
            guard let g = gradients[id] else {
                throw CardSVGError(line: line, element: element, message: "paint reference #\(id) is not a gradient")
            }
            switch gradientElement.name {
            case "linearGradient": return .linear(g)
            case "radialGradient": return .radial(g)
            default:
                throw CardSVGError(line: line, element: element, message: "paint reference #\(id) is not a gradient")
            }
        }
        do {
            return .color(try CardSVGValues.parseColor(s))
        } catch {
            throw CardSVGError(line: line, element: element, message: "invalid \(context) colour \(raw)")
        }
    }

    private func referencePath(_ raw: String, line: Int, element: String, allowMask: Bool) throws -> CGPath? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.lowercased().hasPrefix("url("), s.hasSuffix(")") else {
            throw CardSVGError(line: line, element: element, message: "expected url(#id)")
        }
        let inner = String(s.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard inner.hasPrefix("#"), inner.count > 1 else {
            throw CardSVGError(line: line, element: element, message: "expected a local url(#id)")
        }
        let id = String(inner.dropFirst())
        if let path = clipPaths[id] { return path }
        if allowMask, let path = clipPaths[id] { return path }
        guard let target = ids[id] else {
            throw CardSVGError(line: line, element: element, message: "unknown reference #\(id)")
        }
        if target.name == "mask" {
            if !allowMask {
                throw CardSVGError(line: line, element: element, message: "mask is not allowed here")
            }
            return clipPaths[id]
        }
        if target.name == "clipPath" {
            return clipPaths[id]
        }
        throw CardSVGError(line: line, element: element, message: "reference #\(id) is not a clipPath or mask")
    }

    private func applyPaintStyle(_ attrs: [String: String], to style: inout CardSVGStyle,
                                 line: Int, element: String) throws {
        if let rawFill = attrs["fill"] {
            style.fill = try resolvePaint(rawFill, line: line, element: element, context: "fill")
        }
        if let rawStroke = attrs["stroke"] {
            style.stroke = try resolvePaint(rawStroke, line: line, element: element, context: "stroke")
        }
        if attrs["fill-opacity"] != nil {
            style.fillOpacity = try opacityAttr(attrs, "fill-opacity", line: line, element: element)
        }
        if attrs["stroke-opacity"] != nil {
            style.strokeOpacity = try opacityAttr(attrs, "stroke-opacity", line: line, element: element)
        }
        if attrs["stroke-width"] != nil {
            let w = try lengthAttr(attrs, "stroke-width", line: line, element: element)
            guard w >= 0 else {
                throw CardSVGError(line: line, element: element, message: "stroke-width cannot be negative")
            }
            style.strokeWidth = w
        }
        if let cap = attrs["stroke-linecap"] {
            switch cap.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "butt": style.strokeLineCap = .butt
            case "round": style.strokeLineCap = .round
            case "square": style.strokeLineCap = .square
            default: throw CardSVGError(line: line, element: element, message: "invalid stroke-linecap \(cap)")
            }
        }
        if let join = attrs["stroke-linejoin"] {
            switch join.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "miter": style.strokeLineJoin = .miter
            case "round": style.strokeLineJoin = .round
            case "bevel": style.strokeLineJoin = .bevel
            default: throw CardSVGError(line: line, element: element, message: "invalid stroke-linejoin \(join)")
            }
        }
        if let raw = attrs["stroke-miterlimit"] {
            guard let v = CardSVGValues.number(raw), v >= 1 else {
                throw CardSVGError(line: line, element: element, message: "invalid stroke-miterlimit \(raw)")
            }
            style.strokeMiterLimit = v
        }
        if let raw = attrs["stroke-dasharray"] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased() == "none" {
                style.strokeDashArray = []
            } else {
                let nums: [CGFloat]
                do { nums = try CardSVGValues.numbers(trimmed) } catch {
                    throw CardSVGError(line: line, element: element, message: "invalid stroke-dasharray \(raw)")
                }
                guard nums.allSatisfy({ $0 >= 0 }) else {
                    throw CardSVGError(line: line, element: element, message: "stroke-dasharray cannot be negative")
                }
                style.strokeDashArray = nums
            }
        }
        if let raw = attrs["stroke-dashoffset"] {
            guard let v = CardSVGValues.number(raw) else {
                throw CardSVGError(line: line, element: element, message: "invalid stroke-dashoffset \(raw)")
            }
            style.strokeDashOffset = v
        }
        if let raw = attrs["fill-rule"] {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "nonzero": style.fillRule = .winding
            case "evenodd": style.fillRule = .evenOdd
            default: throw CardSVGError(line: line, element: element, message: "invalid fill-rule \(raw)")
            }
        }
        if let raw = attrs["font-family"] {
            style.fontFamilies = raw.split(separator: ",").map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        }
        if let raw = attrs["font-size"] {
            let v = try lengthAttr(attrs, "font-size", line: line, element: element)
            guard v > 0 else {
                throw CardSVGError(line: line, element: element, message: "font-size must be positive")
            }
            style.fontSize = v
        }
        if let raw = attrs["font-weight"] {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if t == "normal" { style.fontWeight = 400 }
            else if t == "bold" { style.fontWeight = 700 }
            else if let v = CardSVGValues.number(t), v >= 100, v <= 900 {
                style.fontWeight = v
            } else {
                throw CardSVGError(line: line, element: element, message: "invalid font-weight \(raw)")
            }
        }
        if let raw = attrs["font-style"] {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "normal": style.fontItalic = false
            case "italic": style.fontItalic = true
            default: throw CardSVGError(line: line, element: element, message: "invalid font-style \(raw)")
            }
        }
        if let raw = attrs["letter-spacing"] {
            guard let v = CardSVGValues.number(raw) ?? (try? CardSVGValues.length(raw, percentBase: nil)) else {
                throw CardSVGError(line: line, element: element, message: "invalid letter-spacing \(raw)")
            }
            style.letterSpacing = v
        }
        if let raw = attrs["paint-order"] {
            let order = raw.split(separator: " ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !order.isEmpty, order.allSatisfy({ ["normal", "fill", "stroke", "markers"].contains($0) }) else {
                throw CardSVGError(line: line, element: element, message: "invalid paint-order \(raw)")
            }
            style.strokeFirst = order.first == "stroke"
        }
        if let raw = attrs["text-anchor"] {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "start": style.textAnchor = .start
            case "middle": style.textAnchor = .middle
            case "end": style.textAnchor = .end
            default: throw CardSVGError(line: line, element: element, message: "invalid text-anchor \(raw)")
            }
        }
    }

    private func applyStyle(_ attrs: [String: String], to style: inout CardSVGStyle,
                            line: Int, element: String, allowNone: Bool) throws {
        try applyPaintStyle(attrs, to: &style, line: line, element: element)
    }

    private func makeStroke(from style: CardSVGStyle) -> CardSVGStroke? {
        guard let paint = style.stroke else { return nil }
        return CardSVGStroke(paint: paint, width: style.strokeWidth, cap: style.strokeLineCap,
                             join: style.strokeLineJoin, miterLimit: style.strokeMiterLimit,
                             dash: style.strokeDashArray, dashOffset: style.strokeDashOffset,
                             strokeFirst: style.strokeFirst)
    }

    private func ownTransform(_ attrs: [String: String], line: Int, element: String) throws -> CGAffineTransform {
        guard let raw = attrs["transform"] else { return .identity }
        do { return try CardSVGValues.transform(raw) } catch {
            throw CardSVGError(line: line, element: element, message: "invalid transform \(raw)")
        }
    }

    private func parseClipAndBlur(_ attrs: [String: String], line: Int, element: String) throws -> (CGPath?, CGFloat?) {
        var clip: CGPath? = nil
        if let raw = attrs["clip-path"] {
            clip = try referencePath(raw, line: line, element: element, allowMask: false)
        }
        if let raw = attrs["mask"] {
            let path = try referencePath(raw, line: line, element: element, allowMask: true)
            if let path {
                if let existing = clip {
                    clip = existing.union(path)
                } else { clip = path }
            }
        }
        var blur: CGFloat? = nil
        if let raw = attrs["filter"] {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard s.lowercased().hasPrefix("url("), s.hasSuffix(")") else {
                throw CardSVGError(line: line, element: element, message: "filter expects url(#id)")
            }
            let inner = String(s.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard inner.hasPrefix("#"), inner.count > 1 else {
                throw CardSVGError(line: line, element: element, message: "filter expects a local id")
            }
            let id = String(inner.dropFirst())
            guard let target = ids[id], target.name == "filter" else {
                throw CardSVGError(line: line, element: element, message: "unknown filter #\(id)")
            }
            guard let std = filters[id] else {
                throw CardSVGError(line: line, element: element, message: "filter #\(id) was not resolved")
            }
            blur = std
        }
        return (clip, blur)
    }

    private func parseDisplayNone(_ attrs: [String: String]) -> Bool {
        if let d = attrs["display"]?.trimmingCharacters(in: .whitespacesAndNewlines) {
            return d == "none"
        }
        return false
    }

    private func hasAnyMotionAttribute(_ attrs: [String: String]) -> Bool {
        attrs.keys.contains { Self.motionAttrs.contains($0) }
    }

    private func parseMotionIfAny(_ attrs: [String: String], line: Int, element: String) throws -> CardSVGMotion? {
        if attrs["data-anim"] != nil {
            return try CardSVGMotion.parse(attributes: attrs, line: line, element: element,
                                           loop: rootLoop, warnings: &warnings)
        }
        if hasAnyMotionAttribute(attrs) {
            throw CardSVGError(line: line, element: element, message: "motion attributes require data-anim")
        }
        return nil
    }

    private func nextOrder() -> Int {
        defer { nodeOrder += 1 }
        return nodeOrder
    }

    // MARK: - Gradients

    private func gradientCoordinate(_ raw: String, line: Int, element: String, attribute: String) throws -> CardSVGGradient.Coordinate {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("%") {
            guard let n = CardSVGValues.number(String(s.dropLast())) else {
                throw CardSVGError(line: line, element: element, message: "invalid \(attribute) \(raw)")
            }
            return .percent(n / 100)
        }
        if s.hasSuffix("px") {
            guard let n = CardSVGValues.number(String(s.dropLast(2))) else {
                throw CardSVGError(line: line, element: element, message: "invalid \(attribute) \(raw)")
            }
            return .number(n)
        }
        guard let n = CardSVGValues.number(s) else {
            throw CardSVGError(line: line, element: element, message: "invalid \(attribute) \(raw)")
        }
        return .number(n)
    }

    private func buildGradient(_ element: SVGRawElement) throws -> CardSVGGradient {
        let attrs = try mergedAttributes(element)
        guard let id = element.attributes["id"], !id.isEmpty else {
            throw CardSVGError(line: element.line, element: element.name, message: "gradient needs an id")
        }
        if let built = gradients[id] { return built }
        if gradientVisiting.contains(id) {
            throw CardSVGError(line: element.line, element: element.name, message: "gradient href cycle at #\(id)")
        }
        gradientVisiting.insert(id)
        defer { gradientVisiting.remove(id) }

        let isLinear = element.name == "linearGradient"
        let hrefKey = attrs["href"] != nil ? "href" : (attrs["xlink:href"] != nil ? "xlink:href" : nil)
        var base: CardSVGGradient? = nil
        if let key = hrefKey, let raw = attrs[key] {
            let ref = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ref.hasPrefix("#"), ref.count > 1 else {
                throw CardSVGError(line: element.line, element: element.name, message: "external href not supported")
            }
            let targetID = String(ref.dropFirst())
            guard let target = ids[targetID] else {
                throw CardSVGError(line: element.line, element: element.name, message: "unknown gradient reference #\(targetID)")
            }
            guard target.name == "linearGradient" || target.name == "radialGradient" else {
                throw CardSVGError(line: element.line, element: element.name, message: "href on a gradient must reference a gradient")
            }
            base = try buildGradient(target)
        }

        var g = CardSVGGradient()
        if let base {
            g.units = base.units
            g.transform = base.transform
            g.stops = base.stops
        }
        if isLinear {
            g.x1 = .number(0); g.y1 = .number(0); g.x2 = .percent(1); g.y2 = .number(0)
            if let base { g.x1 = base.x1; g.y1 = base.y1; g.x2 = base.x2; g.y2 = base.y2 }
        } else {
            g.cx = .percent(0.5); g.cy = .percent(0.5); g.r = .percent(0.5); g.fx = nil; g.fy = nil
            if let base { g.cx = base.cx; g.cy = base.cy; g.r = base.r; g.fx = base.fx; g.fy = base.fy }
        }

        if let units = attrs["gradientUnits"] {
            switch units.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "objectBoundingBox": g.units = .objectBoundingBox
            case "userSpaceOnUse": g.units = .userSpaceOnUse
            default: throw CardSVGError(line: element.line, element: element.name, message: "unsupported gradientUnits \(units)")
            }
        }
        if let raw = attrs["gradientTransform"] {
            do { g.transform = try CardSVGValues.transform(raw) } catch {
                throw CardSVGError(line: element.line, element: element.name, message: "invalid gradientTransform \(raw)")
            }
        }
        if let spread = attrs["spreadMethod"] {
            guard spread.trimmingCharacters(in: .whitespacesAndNewlines) == "pad" else {
                throw CardSVGError(line: element.line, element: element.name, message: "only spreadMethod pad is supported")
            }
        }
        if isLinear {
            for (key, setter) in [("x1", 0), ("y1", 1), ("x2", 2), ("y2", 3)] {
                if let raw = attrs[key] {
                    let c = try gradientCoordinate(raw, line: element.line, element: element.name, attribute: key)
                    switch setter {
                    case 0: g.x1 = c; case 1: g.y1 = c; case 2: g.x2 = c; default: g.y2 = c
                    }
                }
            }
        } else {
            for (key, setter) in [("cx", 0), ("cy", 1), ("r", 2), ("fx", 3), ("fy", 4)] {
                if let raw = attrs[key] {
                    let c = try gradientCoordinate(raw, line: element.line, element: element.name, attribute: key)
                    switch setter {
                    case 0: g.cx = c; case 1: g.cy = c; case 2: g.r = c; case 3: g.fx = c; default: g.fy = c
                    }
                }
            }
        }

        var stops: [CardSVGGradient.Stop] = []
        for child in element.children where !Self.notDrawn.contains(child.name) {
            guard child.name == "stop" else {
                throw CardSVGError(line: child.line, element: child.name, message: "gradients may only contain stop elements")
            }
            let stopAttrs = try mergedAttributes(child)
            var offset: CGFloat = 0
            if let raw = stopAttrs["offset"] {
                let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.hasSuffix("%") {
                    guard let n = CardSVGValues.number(String(s.dropLast())) else {
                        throw CardSVGError(line: child.line, element: "stop", message: "invalid offset \(raw)")
                    }
                    offset = n / 100
                } else {
                    guard let n = CardSVGValues.number(s) else {
                        throw CardSVGError(line: child.line, element: "stop", message: "invalid offset \(raw)")
                    }
                    offset = n
                }
            }
            offset = min(max(offset, 0), 1)
            let colorRaw = stopAttrs["stop-color"] ?? "#000000"
            var color: CGColor
            do { color = try CardSVGValues.parseColor(colorRaw) } catch {
                throw CardSVGError(line: child.line, element: "stop", message: "invalid stop-color \(colorRaw)")
            }
            var alpha: CGFloat = 1
            if let raw = stopAttrs["stop-opacity"] {
                guard let a = CardSVGValues.number(raw), a >= 0, a <= 1 else {
                    throw CardSVGError(line: child.line, element: "stop", message: "invalid stop-opacity \(raw)")
                }
                alpha = a
            }
            if alpha < 1 { color = CardSVGValues.color(color, alpha: alpha) }
            if let last = stops.last, offset < last.offset {
                throw CardSVGError(line: child.line, element: "stop", message: "stop offsets must not decrease")
            }
            stops.append(CardSVGGradient.Stop(offset: offset, color: color))
        }
        if !stops.isEmpty { g.stops = stops }
        guard !g.stops.isEmpty else {
            throw CardSVGError(line: element.line, element: element.name, message: "gradient has no stops")
        }
        gradients[id] = g
        return g
    }

    // MARK: - Clip paths, masks, filters

    private func buildClipPath(_ element: SVGRawElement, isMask: Bool) throws {
        let attrs = try mergedAttributes(element)
        guard let id = element.attributes["id"], !id.isEmpty else {
            throw CardSVGError(line: element.line, element: element.name, message: "\(element.name) needs an id")
        }
        if isMask {
            // Validate children: white-filled shapes or text with no opacity.
            for child in element.children where !Self.notDrawn.contains(child.name) {
                if child.name != "path" && child.name != "rect" && child.name != "circle" &&
                    child.name != "ellipse" && child.name != "line" && child.name != "polyline" &&
                    child.name != "polygon" && child.name != "text" {
                    throw CardSVGError(line: child.line, element: child.name, message: "use clipPath, or a real mask is not supported")
                }
                let childAttrs = try mergedAttributes(child)
                if childAttrs["opacity"] != nil || childAttrs["fill-opacity"] != nil || childAttrs["stroke-opacity"] != nil {
                    throw CardSVGError(line: child.line, element: child.name, message: "use clipPath, or a real mask is not supported")
                }
                if let fillRaw = childAttrs["fill"] {
                    let c = CardSVGValues.color(fillRaw)
                    if c == nil || fillRaw.lowercased().contains("currentcolor") {
                        throw CardSVGError(line: child.line, element: child.name, message: "use clipPath, or a real mask is not supported")
                    }
                    let (r, g, b, a) = CardSVGValues.colorComponents(c!)
                    if r < 0.999 || g < 0.999 || b < 0.999 || a < 0.999 {
                        throw CardSVGError(line: child.line, element: child.name, message: "use clipPath, or a real mask is not supported")
                    }
                } else {
                    throw CardSVGError(line: child.line, element: child.name, message: "use clipPath, or a real mask is not supported")
                }
            }
        } else {
            if let units = attrs["clipPathUnits"], units.trimmingCharacters(in: .whitespacesAndNewlines) != "userSpaceOnUse" {
                throw CardSVGError(line: element.line, element: "clipPath", message: "clipPathUnits must be userSpaceOnUse")
            }
        }
        var baseTransform = CGAffineTransform.identity
        if let raw = attrs["transform"] {
            do { baseTransform = try CardSVGValues.transform(raw) } catch {
                throw CardSVGError(line: element.line, element: "clipPath", message: "invalid transform \(raw)")
            }
        }
        let path = CGMutablePath()
        for child in element.children where !Self.notDrawn.contains(child.name) {
            if !isMask && !(Self.geometryNames.contains(child.name) || child.name == "text" || child.name == "use") {
                throw CardSVGError(line: child.line, element: child.name, message: "clipPath children must be shapes, text or use")
            }
            try appendClipGeometry(child, to: path, parentTransform: baseTransform, stack: [], depth: 0)
        }
        clipPaths[id] = path
    }

    private func appendClipGeometry(_ element: SVGRawElement, to result: CGMutablePath,
                                    parentTransform: CGAffineTransform, stack: [String],
                                    depth: Int) throws {
        guard Self.allElements.contains(element.name) else {
            throw CardSVGError(line: element.line, element: element.name, message: "unsupported element")
        }
        if Self.notDrawn.contains(element.name) { return }
        if element.name == "use" {
            if depth >= 16 {
                throw CardSVGError(line: element.line, element: "use", message: "use depth limit 16 exceeded")
            }
            let attrs = try mergedAttributes(element)
            guard let rawHref = attrs["href"] ?? attrs["xlink:href"] else {
                throw CardSVGError(line: element.line, element: "use", message: "use needs href")
            }
            let href = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
            guard href.hasPrefix("#"), href.count > 1 else {
                throw CardSVGError(line: element.line, element: "use", message: "external href not supported")
            }
            let targetID = String(href.dropFirst())
            if stack.contains(targetID) {
                throw CardSVGError(line: element.line, element: "use", message: "use cycle at #\(targetID)")
            }
            guard let target = ids[targetID] else {
                throw CardSVGError(line: element.line, element: "use", message: "unknown reference #\(targetID)")
            }
            if target.name == "linearGradient" || target.name == "radialGradient" || target.name == "stop" ||
                target.name == "clipPath" || target.name == "mask" || target.name == "filter" ||
                target.name == "feGaussianBlur" || target.name == "defs" {
                throw CardSVGError(line: element.line, element: "use", message: "cannot use #\(targetID)")
            }
            var t = try ownTransform(attrs, line: element.line, element: "use")
            let x = try lengthAttr(attrs, "x", default: 0, line: element.line, element: "use")
            let y = try lengthAttr(attrs, "y", default: 0, line: element.line, element: "use")
            if x != 0 || y != 0 { t = CardSVGValues.multiply(t, CardSVGValues.translation(x, y)) }
            let full = CardSVGValues.multiply(parentTransform, t)
            try appendClipGeometry(target, to: result, parentTransform: full, stack: stack + [targetID], depth: depth + 1)
            return
        }
        if element.name == "symbol" || element.name == "g" {
            let attrs = try mergedAttributes(element)
            let t = try ownTransform(attrs, line: element.line, element: element.name)
            let full = CardSVGValues.multiply(parentTransform, t)
            for child in element.children where !Self.notDrawn.contains(child.name) {
                try appendClipGeometry(child, to: result, parentTransform: full, stack: stack, depth: depth)
            }
            return
        }
        if Self.geometryNames.contains(element.name) {
            let attrs = try mergedAttributes(element)
            let p = try shapePath(element, attrs: attrs)
            let t = try ownTransform(attrs, line: element.line, element: element.name)
            var full = CardSVGValues.multiply(parentTransform, t)
            if let transformed = p.copy(using: &full) { result.addPath(transformed) }
            return
        }
        if element.name == "text" {
            let attrs = try mergedAttributes(element)
            if !element.children.isEmpty {
                let child = element.children[0]
                throw CardSVGError(line: child.line, element: child.name, message: "text in several runs is not supported")
            }
            var style = CardSVGStyle()
            try applyPaintStyle(attrs, to: &style, line: element.line, element: "text")
            let x = try lengthAttr(attrs, "x", default: 0, line: element.line, element: "text")
            let y = try lengthAttr(attrs, "y", default: 0, line: element.line, element: "text")
            let text = normalizeText(element.text)
            let run = CardSVGTextRun(text: text, style: style.textStyle(fill: style.fill, stroke: nil), x: x, y: y)
            let t = try ownTransform(attrs, line: element.line, element: "text")
            let full = CardSVGValues.multiply(parentTransform, t)
            if let resolved = CardSVGTextEngine.resolved(run: run, caption: nil, year: currentComingYear()) {
                var tr = full
                if let transformed = resolved.path.copy(using: &tr) { result.addPath(transformed) }
            }
            return
        }
        throw CardSVGError(line: element.line, element: element.name, message: "unsupported element inside clipPath or mask")
    }

    private func buildFilter(_ element: SVGRawElement) throws {
        let attrs = try mergedAttributes(element)
        guard let id = element.attributes["id"], !id.isEmpty else {
            throw CardSVGError(line: element.line, element: "filter", message: "filter needs an id")
        }
        // Validate the region lengths.
        for key in ["x", "y", "width", "height"] {
            if let raw = attrs[key] {
                do { _ = try CardSVGValues.lengthValue(raw) } catch {
                    throw CardSVGError(line: element.line, element: "filter", message: "invalid length for \(key): \(raw)")
                }
            }
        }
        let children = element.children.filter { !Self.notDrawn.contains($0.name) }
        guard children.count == 1, children[0].name == "feGaussianBlur" else {
            throw CardSVGError(line: element.line, element: "filter", message: "filter must contain exactly one feGaussianBlur")
        }
        let child = children[0]
        let childAttrs = try mergedAttributes(child)
        guard let raw = childAttrs["stdDeviation"] else {
            throw CardSVGError(line: child.line, element: "feGaussianBlur", message: "stdDeviation is required")
        }
        let nums: [CGFloat]
        do { nums = try CardSVGValues.numbers(raw) } catch {
            throw CardSVGError(line: child.line, element: "feGaussianBlur", message: "invalid stdDeviation \(raw)")
        }
        guard nums.count == 1, nums[0] >= 0 else {
            throw CardSVGError(line: child.line, element: "feGaussianBlur", message: "stdDeviation must be one non-negative number")
        }
        filters[id] = nums[0]
    }

    // MARK: - Shapes

    private func normalizeText(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return replaced.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    private func shapePath(_ element: SVGRawElement, attrs: [String: String]) throws -> CGPath {
        let key = ObjectIdentifier(element)
        if let cached = shapePathCache[key] { return cached }
        let path = try computeShapePath(element, attrs: attrs)
        shapePathCache[key] = path
        return path
    }

    private func computeShapePath(_ element: SVGRawElement, attrs: [String: String]) throws -> CGPath {
        let line = element.line
        let name = element.name
        switch name {
        case "path":
            guard let d = attrs["d"] else {
                throw CardSVGError(line: line, element: name, message: "path needs d")
            }
            do { return try CardSVGPathData.path(d) } catch let e as CardSVGValueError {
                throw CardSVGError(line: line, element: name, message: e.message)
            }
        case "rect":
            let x = try lengthAttr(attrs, "x", default: 0, line: line, element: name)
            let y = try lengthAttr(attrs, "y", default: 0, line: line, element: name)
            let w = try lengthAttr(attrs, "width", line: line, element: name)
            let h = try lengthAttr(attrs, "height", line: line, element: name)
            guard w >= 0, h >= 0 else {
                throw CardSVGError(line: line, element: name, message: "rect width and height cannot be negative")
            }
            var rx = attrs["rx"] != nil ? try lengthAttr(attrs, "rx", line: line, element: name) : nil
            var ry = attrs["ry"] != nil ? try lengthAttr(attrs, "ry", line: line, element: name) : nil
            if rx == nil && ry != nil { rx = ry }
            if ry == nil && rx != nil { ry = rx }
            if let a = rx, a < 0 { throw CardSVGError(line: line, element: name, message: "rect rx cannot be negative") }
            if let a = ry, a < 0 { throw CardSVGError(line: line, element: name, message: "rect ry cannot be negative") }
            let cw = min(rx ?? 0, w / 2), ch = min(ry ?? 0, h / 2)
            if cw > 0 || ch > 0 {
                return CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: cw, cornerHeight: ch, transform: nil)
            }
            let p = CGMutablePath()
            p.addRect(CGRect(x: x, y: y, width: w, height: h))
            return p
        case "circle":
            let cx = try lengthAttr(attrs, "cx", default: 0, line: line, element: name)
            let cy = try lengthAttr(attrs, "cy", default: 0, line: line, element: name)
            let r = try lengthAttr(attrs, "r", line: line, element: name)
            guard r >= 0 else { throw CardSVGError(line: line, element: name, message: "circle r cannot be negative") }
            let p = CGMutablePath()
            p.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
            return p
        case "ellipse":
            let cx = try lengthAttr(attrs, "cx", default: 0, line: line, element: name)
            let cy = try lengthAttr(attrs, "cy", default: 0, line: line, element: name)
            let rx = try lengthAttr(attrs, "rx", line: line, element: name)
            let ry = try lengthAttr(attrs, "ry", line: line, element: name)
            guard rx >= 0, ry >= 0 else {
                throw CardSVGError(line: line, element: name, message: "ellipse radii cannot be negative")
            }
            let p = CGMutablePath()
            p.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry))
            return p
        case "line":
            let x1 = try lengthAttr(attrs, "x1", default: 0, line: line, element: name)
            let y1 = try lengthAttr(attrs, "y1", default: 0, line: line, element: name)
            let x2 = try lengthAttr(attrs, "x2", default: 0, line: line, element: name)
            let y2 = try lengthAttr(attrs, "y2", default: 0, line: line, element: name)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: x1, y: y1))
            p.addLine(to: CGPoint(x: x2, y: y2))
            return p
        case "polyline", "polygon":
            guard let raw = attrs["points"] else {
                throw CardSVGError(line: line, element: name, message: "\(name) needs points")
            }
            let nums: [CGFloat]
            do { nums = try CardSVGValues.numbers(raw) } catch {
                throw CardSVGError(line: line, element: name, message: "invalid points")
            }
            guard nums.count >= 2, nums.count % 2 == 0 else {
                throw CardSVGError(line: line, element: name, message: "points must be pairs of numbers")
            }
            let p = CGMutablePath()
            p.move(to: CGPoint(x: nums[0], y: nums[1]))
            var i = 2
            while i + 1 < nums.count {
                p.addLine(to: CGPoint(x: nums[i], y: nums[i + 1]))
                i += 2
            }
            if name == "polygon" { p.closeSubpath() }
            return p
        default:
            throw CardSVGError(line: line, element: name, message: "not a shape")
        }
    }

    private func shapeLocalBounds(_ path: CGPath) -> CGRect {
        let b = path.boundingBoxOfPath
        return b.isNull ? .zero : b
    }

    // MARK: - Drawing tree walk

    private func walkChildren(_ parent: SVGRawElement, parentStyle: CardSVGStyle,
                              parentCTM: CGAffineTransform, ancestorMoving: Bool,
                              useStack: [String], depth: Int) throws -> [CardSVGNode] {
        var result: [CardSVGNode] = []
        for child in parent.children {
            if child.name == "defs" || Self.notDrawn.contains(child.name) { continue }
            let nodes = try walkElement(child, parentStyle: parentStyle, parentCTM: parentCTM,
                                        ancestorMoving: ancestorMoving, useStack: useStack,
                                        depth: depth, referenced: false)
            result.append(contentsOf: nodes)
        }
        return result
    }

    private func walkElement(_ element: SVGRawElement, parentStyle: CardSVGStyle,
                             parentCTM: CGAffineTransform, ancestorMoving: Bool,
                             useStack: [String], depth: Int, referenced: Bool) throws -> [CardSVGNode] {
        if Self.notDrawn.contains(element.name) || element.name == "defs" { return [] }
        if element.name == "symbol" && !referenced {
            throw CardSVGError(line: element.line, element: "symbol", message: "symbol must only be used from defs")
        }
        if Self.definitionOnly.contains(element.name) {
            throw CardSVGError(line: element.line, element: element.name, message: "\(element.name) must be inside defs")
        }
        if element.name == "svg" {
            throw CardSVGError(line: element.line, element: "svg", message: "nested svg is not supported")
        }

        let attrs = try mergedAttributes(element)
        let line = element.line
        let name = element.name

        // Styles.
        let displayNone = parseDisplayNone(attrs)
        var style = parentStyle
        try applyPaintStyle(attrs, to: &style, line: line, element: name)
        let ownOpacity: CGFloat = attrs["opacity"] != nil ? try opacityAttr(attrs, "opacity", line: line, element: name) : 1
        let transform = try ownTransform(attrs, line: line, element: name)

        if displayNone && name != "svg" {
            // Still validate motion attributes and references, then skip.
            if hasAnyMotionAttribute(attrs) { _ = try parseMotionIfAny(attrs, line: line, element: name) }
            return []
        }

        switch name {
        case "g", "symbol":
            if element.name == "symbol" && element.attributes["viewBox"] != nil {
                throw CardSVGError(line: line, element: name, message: "viewBox on a symbol is not supported")
            }
            let variant = try parseVariant(element, attrs: attrs)
            let (clip, blurRaw) = try parseClipAndBlur(attrs, line: line, element: name)
            let motion = try parseMotionIfAny(attrs, line: line, element: name)
            if motion != nil && ancestorMoving {
                throw CardSVGError(line: line, element: name, message: "no moving node inside another moving node")
            }
            if motion != nil {
                if hasAnyMotionAttribute(attrs) { hasMotion = true }
            }
            if let blurRaw {
                if motion != nil {
                    throw CardSVGError(line: line, element: name, message: "no filter on a moving node")
                }
                if ancestorMoving {
                    throw CardSVGError(line: line, element: name, message: "no filter inside a moving node")
                }
                _ = blurRaw
            }
            let ctm = CardSVGValues.multiply(parentCTM, transform)
            let children = try walkChildren(element, parentStyle: style, parentCTM: ctm,
                                            ancestorMoving: ancestorMoving || motion != nil,
                                            useStack: useStack, depth: depth)
            if (ownOpacity < 1 || clip != nil) && (children.contains { $0.containsPhotoSlot() || $0.containsMoving() }) {
                throw CardSVGError(line: line, element: name, message: "put the photo slot / moving parts outside groups with opacity or clips")
            }
            if motion != nil && children.contains(where: { $0.containsPhotoSlot() }) {
                throw CardSVGError(line: line, element: name, message: "the photo slot never moves")
            }
            if let blurRaw {
                if children.contains(where: { $0.containsMoving() }) {
                    throw CardSVGError(line: line, element: name, message: "no filter on a moving node or inside one")
                }
                _ = blurRaw
            }
            var bounds = CGRect.null
            for child in children {
                let b = child.localBounds.applying(child.localTransform)
                if b.isNull { continue }
                bounds = bounds.isNull ? b : bounds.union(b)
            }
            let localBounds = bounds.isNull ? .zero : bounds
            let blur = try resolvedBlur(blurRaw, ctm: ctm)
            let node = CardSVGNode(kind: .group(children), ctm: ctm, localTransform: transform,
                                   fill: nil, fillOpacity: 1, stroke: nil, strokeOpacity: 1,
                                   opacity: ownOpacity, clip: clipInCard(clip, ctm: ctm), blur: blur, motion: motion,
                                   variant: variant, role: nil, order: nextOrder(),
                                   fillRule: style.fillRule, localBounds: localBounds,
                                   line: line, element: name)
            return [node]

        case "use":
            if depth >= 16 {
                throw CardSVGError(line: line, element: "use", message: "use depth limit 16 exceeded")
            }
            guard let rawHref = attrs["href"] ?? attrs["xlink:href"] else {
                throw CardSVGError(line: line, element: "use", message: "use needs href")
            }
            let href = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
            guard href.hasPrefix("#"), href.count > 1 else {
                throw CardSVGError(line: line, element: "use", message: "external href not supported")
            }
            let targetID = String(href.dropFirst())
            if useStack.contains(targetID) {
                throw CardSVGError(line: line, element: "use", message: "use cycle at #\(targetID)")
            }
            guard let target = ids[targetID] else {
                throw CardSVGError(line: line, element: "use", message: "unknown reference #\(targetID)")
            }
            if Self.definitionOnly.contains(target.name) && target.name != "symbol" {
                throw CardSVGError(line: line, element: "use", message: "cannot use #\(targetID)")
            }
            if target.name == "defs" || target.name == "svg" {
                throw CardSVGError(line: line, element: "use", message: "cannot use #\(targetID)")
            }
            let (clip, blurRaw) = try parseClipAndBlur(attrs, line: line, element: "use")
            let motion = try parseMotionIfAny(attrs, line: line, element: "use")
            if motion != nil && ancestorMoving {
                throw CardSVGError(line: line, element: "use", message: "no moving node inside another moving node")
            }
            if motion != nil { hasMotion = true }
            if let blurRaw {
                if motion != nil {
                    throw CardSVGError(line: line, element: "use", message: "no filter on a moving node")
                }
                if ancestorMoving {
                    throw CardSVGError(line: line, element: "use", message: "no filter inside a moving node")
                }
                _ = blurRaw
            }
            let x = try lengthAttr(attrs, "x", default: 0, line: line, element: "use")
            let y = try lengthAttr(attrs, "y", default: 0, line: line, element: "use")
            var useTransform = transform
            if x != 0 || y != 0 {
                useTransform = CardSVGValues.multiply(useTransform, CardSVGValues.translation(x, y))
            }
            let ctm = CardSVGValues.multiply(parentCTM, useTransform)
            // The use element's presentation attributes override the referenced subtree's inherited style.
            let referencedNodes = try walkElement(target, parentStyle: style, parentCTM: ctm,
                                                  ancestorMoving: ancestorMoving || motion != nil,
                                                  useStack: useStack + [targetID], depth: depth + 1,
                                                  referenced: true)
            if (ownOpacity < 1 || clip != nil) && referencedNodes.contains(where: { $0.containsPhotoSlot() || $0.containsMoving() }) {
                throw CardSVGError(line: line, element: "use", message: "put the photo slot / moving parts outside groups with opacity or clips")
            }
            if motion != nil && referencedNodes.contains(where: { $0.containsPhotoSlot() }) {
                throw CardSVGError(line: line, element: "use", message: "the photo slot never moves")
            }
            if blurRaw != nil && referencedNodes.contains(where: { $0.containsMoving() }) {
                throw CardSVGError(line: line, element: "use", message: "no filter on a moving node or inside one")
            }
            var bounds = CGRect.null
            for child in referencedNodes {
                let b = child.localBounds.applying(child.localTransform)
                if b.isNull { continue }
                bounds = bounds.isNull ? b : bounds.union(b)
            }
            let localBounds = bounds.isNull ? .zero : bounds
            let blur = try resolvedBlur(blurRaw, ctm: ctm)
            let wrapper = CardSVGNode(kind: .group(referencedNodes), ctm: ctm, localTransform: useTransform,
                                      fill: nil, fillOpacity: 1, stroke: nil, strokeOpacity: 1,
                                      opacity: ownOpacity, clip: clipInCard(clip, ctm: ctm), blur: blur, motion: motion,
                                      variant: nil, role: nil, order: nextOrder(),
                                      fillRule: style.fillRule, localBounds: localBounds,
                                      line: line, element: "use")
            return [wrapper]

        case "shape":
            fatalError("unreachable")

        case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "image":
            if name == "image" {
                if let slot = attrs["data-slot"], slot != "photo" {
                    throw CardSVGError(line: line, element: "image", message: "image is only supported as the photo slot")
                }
                guard attrs["data-slot"] == "photo" else {
                    throw CardSVGError(line: line, element: "image", message: "image is only supported as the photo slot")
                }
                if element.attributes["href"] != nil || element.attributes["xlink:href"] != nil {
                    throw CardSVGError(line: line, element: "image", message: "external href not supported")
                }
            }
            if let rawSlot = attrs["data-slot"] {
                if rawSlot != "photo" {
                    throw CardSVGError(line: line, element: name, message: "unsupported data-slot \(rawSlot)")
                }
                guard Self.shapeSlotNames.contains(name) || name == "image" else {
                    throw CardSVGError(line: line, element: name, message: "data-slot photo is not allowed on \(name)")
                }
                if attrs["data-anim"] != nil || hasAnyMotionAttribute(attrs) {
                    throw CardSVGError(line: line, element: name, message: "the photo slot never moves")
                }
                if ancestorMoving {
                    throw CardSVGError(line: line, element: name, message: "the photo slot never moves")
                }
                let path: CGPath
                if name == "image" {
                    let x = try lengthAttr(attrs, "x", default: 0, line: line, element: name)
                    let y = try lengthAttr(attrs, "y", default: 0, line: line, element: name)
                    let w = try lengthAttr(attrs, "width", line: line, element: name)
                    let h = try lengthAttr(attrs, "height", line: line, element: name)
                    guard w >= 0, h >= 0 else {
                        throw CardSVGError(line: line, element: name, message: "image width and height cannot be negative")
                    }
                    let p = CGMutablePath()
                    p.addRect(CGRect(x: x, y: y, width: w, height: h))
                    path = p
                } else {
                    path = try shapePath(element, attrs: attrs)
                }
                let (clip, _) = try parseClipAndBlur(attrs, line: line, element: name)
                let ctm = CardSVGValues.multiply(parentCTM, transform)
                slotCount += 1
                if slotCount > 1 {
                    throw CardSVGError(line: line, element: name, message: "more than one photo slot")
                }
                let node = CardSVGNode(kind: .photoSlot(path), ctm: ctm, localTransform: transform,
                                       fill: nil, fillOpacity: 1, stroke: nil, strokeOpacity: 1,
                                       opacity: ownOpacity, clip: clipInCard(clip, ctm: ctm), blur: nil, motion: nil,
                                       variant: nil, role: nil, order: nextOrder(),
                                       fillRule: style.fillRule, localBounds: shapeLocalBounds(path),
                                       line: line, element: name)
                return [node]
            }
            if name == "image" {
                throw CardSVGError(line: line, element: "image", message: "image is only supported as the photo slot")
            }
            let path = try shapePath(element, attrs: attrs)
            let (clip, blurRaw) = try parseClipAndBlur(attrs, line: line, element: name)
            let motion = try parseMotionIfAny(attrs, line: line, element: name)
            if motion != nil {
                if ancestorMoving {
                    throw CardSVGError(line: line, element: name, message: "no moving node inside another moving node")
                }
                hasMotion = true
            }
            if let blurRaw {
                if motion != nil {
                    throw CardSVGError(line: line, element: name, message: "no filter on a moving node")
                }
                if ancestorMoving {
                    throw CardSVGError(line: line, element: name, message: "no filter inside a moving node")
                }
                _ = blurRaw
            }
            var role: CardSVGNode.Role? = nil
            if let rawRole = attrs["data-role"] {
                guard rawRole == "background" else {
                    throw CardSVGError(line: line, element: name, message: "unsupported data-role \(rawRole)")
                }
                guard style.fill != nil else {
                    throw CardSVGError(line: line, element: name, message: "a background shape needs a fill")
                }
                role = .background
                hasBackgroundNode = true
                if backgroundFill == nil { backgroundFill = style.fill }
            }
            let ctm = CardSVGValues.multiply(parentCTM, transform)
            let fill = style.fill
            let stroke = makeStroke(from: style)
            let blur = try resolvedBlur(blurRaw, ctm: ctm)
            let node = CardSVGNode(kind: .shape(path), ctm: ctm, localTransform: transform,
                                   fill: fill, fillOpacity: style.fillOpacity, stroke: stroke,
                                   strokeOpacity: style.strokeOpacity, opacity: ownOpacity,
                                   clip: clipInCard(clip, ctm: ctm), blur: blur, motion: motion, variant: nil, role: role,
                                   order: nextOrder(), fillRule: style.fillRule,
                                   localBounds: shapeLocalBounds(path), line: line, element: name)
            return [node]

        case "text":
            if !element.children.isEmpty {
                let child = element.children.first!
                throw CardSVGError(line: child.line, element: child.name, message: "text in several runs is not supported")
            }
            let x = try lengthAttr(attrs, "x", default: 0, line: line, element: name)
            let y = try lengthAttr(attrs, "y", default: 0, line: line, element: name)
            var isCaption = false
            var captionWidth: CGFloat? = nil
            if let rawSlot = attrs["data-slot"] {
                guard rawSlot == "caption" else {
                    throw CardSVGError(line: line, element: name, message: "unsupported data-slot \(rawSlot) on text")
                }
                isCaption = true
            }
            if attrs["data-width"] != nil {
                guard isCaption else {
                    throw CardSVGError(line: line, element: name, message: "data-width is only allowed on the caption")
                }
                let w = try lengthAttr(attrs, "data-width", line: line, element: name)
                guard w > 0 else {
                    throw CardSVGError(line: line, element: name, message: "data-width must be positive")
                }
                captionWidth = w
            }
            var isYear = false
            if let rawText = attrs["data-text"] {
                guard rawText == "year" else {
                    throw CardSVGError(line: line, element: name, message: "unsupported data-text \(rawText)")
                }
                guard !isCaption else {
                    throw CardSVGError(line: line, element: name, message: "text cannot be both caption and year")
                }
                isYear = true
            }
            if hasAnyMotionAttribute(attrs) {
                throw CardSVGError(line: line, element: name, message: "motion is not supported on text")
            }
            let (clip, blurRaw) = try parseClipAndBlur(attrs, line: line, element: name)
            if let blurRaw { _ = blurRaw }
            let text = normalizeText(element.text)
            let textStyle = style.textStyle(fill: style.fill, stroke: makeStroke(from: style))
            let run = CardSVGTextRun(text: text, style: textStyle, x: x, y: y,
                                     isCaption: isCaption, captionWidth: captionWidth, isYear: isYear)
            let role: CardSVGNode.Role?
            if isCaption { role = .caption(captionWidth) }
            else if isYear { role = .year }
            else { role = nil }
            let ctm = CardSVGValues.multiply(parentCTM, transform)
            // Only blurred text needs its outline bounds at load; other text builds its outline on first draw.
            var bounds = CGRect.zero
            if (blurRaw != nil || ancestorMoving),
               let resolved = CardSVGTextEngine.resolved(run: run, caption: nil, year: currentComingYear()) {
                bounds = resolved.path.boundingBoxOfPath
                if bounds.isNull { bounds = .zero }
            }
            let blur = try resolvedBlur(blurRaw, ctm: ctm)
            let node = CardSVGNode(kind: .text(run), ctm: ctm, localTransform: transform,
                                   fill: style.fill, fillOpacity: style.fillOpacity,
                                   stroke: makeStroke(from: style), strokeOpacity: style.strokeOpacity,
                                   opacity: ownOpacity, clip: clipInCard(clip, ctm: ctm), blur: blur, motion: nil,
                                   variant: nil, role: role, order: nextOrder(),
                                   fillRule: style.fillRule, localBounds: bounds.isNull ? .zero : bounds,
                                   line: line, element: name)
            return [node]

        default:
            throw CardSVGError(line: line, element: name, message: "element is not allowed here")
        }
    }

    private func clipInCard(_ clip: CGPath?, ctm: CGAffineTransform) -> CGPath? {
        guard let clip else { return nil }
        var t = ctm
        return clip.copy(using: &t) ?? clip
    }

    private func resolvedBlur(_ raw: CGFloat?, ctm: CGAffineTransform) throws -> CGFloat? {
        guard let raw else { return nil }
        return raw * cardSVGScale(ctm)
    }

    private func parseVariant(_ element: SVGRawElement, attrs: [String: String]) throws -> (set: String, name: String)? {
        guard let raw = attrs["data-variant"] else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            throw CardSVGError(line: element.line, element: element.name, message: "data-variant expects set:name")
        }
        let set = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let option = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !set.isEmpty, !option.isEmpty else {
            throw CardSVGError(line: element.line, element: element.name, message: "data-variant expects set:name")
        }
        if variantOptions[set] == nil {
            variantOptions[set] = []
            variantSetOrder.append(set)
        }
        if !variantOptions[set]!.contains(option) {
            variantOptions[set]!.append(option)
        }
        return (set, option)
    }

    // MARK: - Flatten plain groups

    /// Opens every plain group (no opacity, clip, blur, motion, variant or role), composing its transform
    /// into its children. This keeps loaded trees shallow for drawing; a moving group's contents become leaves.
    private func flattenPlainGroups(_ nodes: [CardSVGNode]) -> [CardSVGNode] {
        var result: [CardSVGNode] = []
        for node in nodes {
            if case .group(let children) = node.kind {
                if node.opacity == 1, node.clip == nil, node.blur == nil,
                   node.motion == nil, node.variant == nil, node.role == nil {
                    let composed = children.map { child in
                        child.withLocalTransform(CardSVGValues.multiply(node.localTransform, child.localTransform))
                    }
                    result.append(contentsOf: flattenPlainGroups(composed))
                } else {
                    let flatChildren = flattenPlainGroups(children)
                    if flatChildren.count == children.count {
                        result.append(node)
                    } else {
                        let rebuilt = CardSVGNode(kind: .group(flatChildren), ctm: node.ctm,
                                                  localTransform: node.localTransform, fill: node.fill,
                                                  fillOpacity: node.fillOpacity, stroke: node.stroke,
                                                  strokeOpacity: node.strokeOpacity, opacity: node.opacity,
                                                  clip: node.clip, blur: node.blur, motion: node.motion,
                                                  variant: node.variant, role: node.role, order: node.order,
                                                  fillRule: node.fillRule, localBounds: node.localBounds,
                                                  line: node.line, element: node.element)
                        result.append(rebuilt)
                    }
                }
            } else {
                result.append(node)
            }
        }
        return result
    }

    private func flattenTopLevel(_ nodes: [CardSVGNode]) throws -> [CardSVGNode] {
        var result: [CardSVGNode] = []
        for node in nodes {
            if case .group(let children) = node.kind,
               node.opacity == 1, node.clip == nil, node.blur == nil,
               node.motion == nil, node.role == nil {
                // A plain group is opened for banding; compose its transform into its children
                // and pass a variant choice down to promoted nodes that do not have one.
                let composed = children.map { child -> CardSVGNode in
                    var promoted = child.withLocalTransform(CardSVGValues.multiply(node.localTransform, child.localTransform))
                    if let variant = node.variant, promoted.variant == nil {
                        promoted = promoted.withVariant(variant)
                    }
                    return promoted
                }
                let flattened = try flattenTopLevel(composed)
                result.append(contentsOf: flattened)
            } else {
                if case .group(let children) = node.kind {
                    if children.contains(where: { $0.containsPhotoSlot() }) {
                        throw CardSVGError(line: node.line, element: node.element, message: "put the photo slot / moving parts outside groups with opacity or clips")
                    }
                    if children.contains(where: { $0.containsMoving() }) {
                        throw CardSVGError(line: node.line, element: node.element, message: "put moving parts outside groups with opacity or clips")
                    }
                }
                result.append(node)
            }
        }
        return result
    }

    private func currentComingYear() -> Int {
        let now = Date()
        let calendar = Calendar.current
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        return month > 6 ? year + 1 : year
    }
}
