import Foundation
import UIKit
import CoreGraphics

public struct SvgLayer: OnionLayer {
    public let id: UUID
    public var name: String
    public var transform: LayerTransform
    public var filters: [LayerFilter]
    public var isVisible: Bool
    public var zOrder: Int
    public let layerType: LayerType = .svg

    /// The design file name, e.g. "countdown".
    public var file: String
    /// Indices of its top-level nodes in the document.
    public var band: [Int]
    /// Only what this band uses: "_time" only for moving bands, variants and colours.
    public var values: [String: CGFloat]
    public var caption: String?
    /// The chosen background colour, if one is chosen.
    public var background: String?

    public init(id: UUID = UUID(), name: String, transform: LayerTransform, filters: [LayerFilter] = [],
         isVisible: Bool = true, zOrder: Int = 0, file: String, band: [Int],
         values: [String: CGFloat] = [:], caption: String? = nil, background: String? = nil) {
        self.id = id
        self.name = name
        self.transform = transform
        self.filters = filters
        self.isVisible = isVisible
        self.zOrder = zOrder
        self.file = file
        self.band = band
        self.values = values
        self.caption = caption
        self.background = background
    }

    public func render(in context: CGContext, bounds: CGRect) throws {
        guard isVisible else { return }
        let document: CardSVG
        do {
            document = try CardSVG.load(named: file)
        } catch {
            throw OnionRenderError.renderingFailed("\(error.localizedDescription)")
        }
        let scale = document.viewBox.width > 0 ? bounds.width / document.viewBox.width : 1
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: bounds.minX, y: bounds.minY)
        context.scaleBy(x: scale, y: scale)
        if document.viewBox.minX != 0 || document.viewBox.minY != 0 {
            context.translateBy(x: -document.viewBox.minX, y: -document.viewBox.minY)
        }
        let nodes = band.compactMap { index -> CardSVGNode? in
            guard index >= 0, index < document.topLevel.count else { return nil }
            return document.topLevel[index]
        }
        let variants = document.variantSelection(for: values)
        CardSVGDrawing.draw(nodes, in: context, scale: scale, values: values, loop: document.loop,
                            viewBox: document.viewBox.size, variantSelection: variants,
                            background: background, caption: caption)
    }

    public func naturalSize() -> CGSize {
        transform.size
    }

    public func copy() -> SvgLayer {
        self
    }
}
