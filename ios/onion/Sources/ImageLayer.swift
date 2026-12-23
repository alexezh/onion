//
//  ImageLayer.swift
//  koukii
//
//  Created by alexezh on 8/18/25.
//


import Foundation
import UIKit
import CoreGraphics
import CoreText

public struct ImageLayer: OnionLayer {
    public let id: UUID
    public var name: String
    public var transform: LayerTransform
    public var filters: [LayerFilter]
    public var isVisible: Bool
    public var zOrder: Int
    
    // Image-specific properties
    public var imageData: Data? // JPEG/PNG data
    public var contentMode: ContentMode
    public var cornerRadius: CGFloat = 0
    /// Cuts the photo into this shape; `cornerRadius` rounds a rectangle or sizes an arch, ticket or stamp
    public var maskShape: GeometryLayer.GeometryShape?
    /// Cuts the photo to an SVG path in the layer's own coordinates (0...width, 0...height)
    public var clipPathData: String?
    /// Pans, zooms or turns the image inside the layer, as a crop
    public var contentTransform: ImageContentTransform?
    /// Shows only this part of the layer, as x, y, width, height fractions of it
    public var clipRect: [CGFloat]?
    /// Cuts the layer into an angled band: the start and end fractions along the turned width
    public var bandClip: [CGFloat]?
    /// Degrees the band is turned from across the layer
    public var bandAngle: CGFloat = 0
    /// A translucent color laid over the clipped image
    public var tint: String?
    /// Draws the image's opacity as a flat silhouette in this color
    public var silhouetteColor: String?
    /// How the image blends with what is under it: "multiply", "screen", "overlay", "darken", "lighten"
    public var blendMode: String?
    /// Clips the image to the outlines of this text, fitted to the layer
    public var maskText: String?
    public var maskFontName: String?
    public var maskTextSpacing: CGFloat?
    /// Only glyphs of these characters are kept when clipping to text
    public var maskTextChars: String?
    /// Shared decoded bitmap in `OnionBitmapStore`; several layers can crop the same photo
    public var bitmapId: String?
    /// A shape with soft, feathered edges: a spotlight of colour over the black-and-white photo
    public var softMaskShape: GeometryLayer.GeometryShape?
    /// Where the soft shape sits in the layer, as x, y, width, height fractions of the layer
    public var softMaskRect: [CGFloat]?
    /// Pans, scales and turns the soft shape around its own centre
    public var softMaskTransform: ImageContentTransform?
    /// Width of the soft edge in points
    public var softMaskFeather: CGFloat?

    public let layerType: LayerType = .image
    
    public enum ContentMode: String, Codable, CaseIterable {
        case scaleToFill = "scaleToFill"
        case scaleAspectFit = "scaleAspectFit"
        case scaleAspectFill = "scaleAspectFill"
        case center = "center"
        case top = "top"
        case bottom = "bottom"
        case left = "left"
        case right = "right"
        case topLeft = "topLeft"
        case topRight = "topRight"
        case bottomLeft = "bottomLeft"
        case bottomRight = "bottomRight"
        
        public var displayName: String {
            switch self {
            case .scaleToFill: return "Scale to Fill"
            case .scaleAspectFit: return "Aspect Fit"
            case .scaleAspectFill: return "Aspect Fill"
            case .center: return "Center"
            case .top: return "Top"
            case .bottom: return "Bottom"
            case .left: return "Left"
            case .right: return "Right"
            case .topLeft: return "Top Left"
            case .topRight: return "Top Right"
            case .bottomLeft: return "Bottom Left"
            case .bottomRight: return "Bottom Right"
            }
        }
    }
    
    public init(id: UUID = UUID(), name: String = "Image Layer", transform: LayerTransform = LayerTransform()) {
        self.id = id
        self.name = name
        self.transform = transform
        self.filters = []
        self.isVisible = true
        self.zOrder = 0
        self.contentMode = .scaleAspectFit
    }
    
    public func render(in context: CGContext, bounds: CGRect) throws {
        guard isVisible else { return }
        var image: UIImage?
        if let bitmapId { image = OnionBitmapStore.shared.image(id: bitmapId) }
        if image == nil, let imageData {
            image = UIImage(data: imageData)
            if let image, let bitmapId { OnionBitmapStore.shared.register(image, id: bitmapId) }
        }
        guard let image else { return }

        context.saveGState()
        defer { context.restoreGState() }

        // Apply transform
        context.concatenate(transform.transformMatrix)

        // Calculate draw rect based on content mode - use the original image size for correct aspect ratio
        let imageSize = CGSize(width: image.size.width, height: image.size.height)
        let drawRect = calculateDrawRect(for: imageSize, in: CGRect(origin: .zero, size: transform.size))

        // A cut-out casts a shadow of its own shape; a photo with a cut edge is clipped first
        let layerBounds = CGRect(origin: .zero, size: transform.size)
        let needsClip = maskShape != nil || clipPathData != nil || cornerRadius > 0 || clipRect != nil || bandClip != nil || maskText != nil
        let hasSoftMask = softMaskShape != nil
        var hasShadow = false
        let usesLayer = filters.shadow != nil || hasSoftMask
        if let shadow = filters.shadow, let color = UIColor(hex: shadow.color) {
            context.setShadow(offset: shadow.offset, blur: shadow.blur, color: color.cgColor)
            hasShadow = true
        }
        if usesLayer {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        // Keep the photo inside its layer. The bounds clip is restored before the shadow is composited.
        context.saveGState()
        context.clip(to: layerBounds)
        if needsClip {
            if maskShape != nil || cornerRadius > 0 {
                let clip = maskShape?.path(in: layerBounds, corner: cornerRadius)
                    ?? UIBezierPath(roundedRect: layerBounds, cornerRadius: cornerRadius).cgPath
                context.addPath(clip)
                context.clip()
            }
            if let clipPathData {
                if let clip = CardSVGPathData.cachedPath(clipPathData) {
                    context.addPath(clip)
                    context.clip()
                } else {
                    context.clip(to: .zero)
                }
            }
            if let clipRect, clipRect.count == 4 {
                context.clip(to: CGRect(
                    x: layerBounds.minX + clipRect[0] * layerBounds.width,
                    y: layerBounds.minY + clipRect[1] * layerBounds.height,
                    width: clipRect[2] * layerBounds.width,
                    height: clipRect[3] * layerBounds.height))
            }
            if let bandClip, bandClip.count == 2 {
                let theta = bandAngle * .pi / 180
                let c = cos(theta), s = sin(theta)
                let center = CGPoint(x: layerBounds.midX, y: layerBounds.midY)
                let halfT = abs(layerBounds.width / 2 * c) + abs(layerBounds.height / 2 * s)
                let halfV = abs(layerBounds.width / 2 * s) + abs(layerBounds.height / 2 * c)
                let t0 = -halfT + bandClip[0] * 2 * halfT
                let t1 = -halfT + bandClip[1] * 2 * halfT
                let reach = halfV + 4
                func point(_ t: CGFloat, _ v: CGFloat) -> CGPoint {
                    CGPoint(x: center.x + t * c - v * s, y: center.y + t * s + v * c)
                }
                let path = CGMutablePath()
                path.move(to: point(t0, -reach))
                path.addLine(to: point(t1, -reach))
                path.addLine(to: point(t1, reach))
                path.addLine(to: point(t0, reach))
                path.closeSubpath()
                context.addPath(path)
                context.clip()
            }
            if let maskText, !maskText.isEmpty {
                if let textPath = Self.textPath(
                    maskText, fontName: maskFontName ?? "HelveticaNeue-Bold",
                    spacing: maskTextSpacing ?? 0, chars: maskTextChars, in: layerBounds) {
                    context.addPath(textPath)
                    context.clip()
                } else {
                    context.clip(to: .zero)
                }
            }
        }

        // Apply filters to image if needed; shared bitmaps keep their filtered copies
        var filteredImage: UIImage
        if let key = Self.pixelFilterKey(filters) {
            if let bitmapId, let cached = OnionBitmapStore.shared.filtered(id: bitmapId, key: key) {
                filteredImage = cached
            } else {
                filteredImage = applyFilters(to: image)
                if let bitmapId { OnionBitmapStore.shared.storeFiltered(filteredImage, id: bitmapId, key: key) }
            }
        } else {
            filteredImage = image
        }
        if let silhouetteColor, let color = UIColor(hex: silhouetteColor) {
            filteredImage = Self.silhouette(of: filteredImage, color: color)
        }
        let blend = Self.blendMode(blendMode)

        func drawImage() {
            // UIKit draws the right way up in the renderer's context and follows the image's orientation.
            // CGContext.draw would draw upside down here.
            UIGraphicsPushContext(context)
            filteredImage.draw(in: drawRect, blendMode: blend, alpha: transform.opacity)
            UIGraphicsPopContext()
        }

        // Crop: turn, grow and shift the image around the middle of the layer, inside the clip
        if let contentTransform {
            context.saveGState()
            context.translateBy(
                x: layerBounds.midX + contentTransform.offsetX * layerBounds.width,
                y: layerBounds.midY + contentTransform.offsetY * layerBounds.height)
            context.rotate(by: contentTransform.rotation * .pi / 180)
            context.scaleBy(x: contentTransform.scale * (contentTransform.mirrored == true ? -1 : 1), y: contentTransform.scale)
            context.translateBy(x: -layerBounds.midX, y: -layerBounds.midY)
            drawImage()
            context.restoreGState()
        } else {
            drawImage()
        }

        // A wash over the image, clipped like it
        if let tint, let tintColor = UIColor(hex: tint) {
            context.setFillColor(tintColor.cgColor)
            context.fill(layerBounds)
        }
        // A soft spotlight leaves the rest of the layer transparent
        if let shape = softMaskShape,
           let mask = Self.softMask(
            shape: shape, rectFractions: softMaskRect, feather: softMaskFeather ?? 0,
            layerSize: layerBounds.size) {
            let transform = softMaskTransform ?? .identity
            let baseRect: CGRect
            if let rectFractions = softMaskRect, rectFractions.count == 4 {
                baseRect = CGRect(
                    x: rectFractions[0] * layerBounds.width, y: rectFractions[1] * layerBounds.height,
                    width: rectFractions[2] * layerBounds.width, height: rectFractions[3] * layerBounds.height)
            } else {
                baseRect = layerBounds
            }
            context.saveGState()
            context.translateBy(
                x: baseRect.midX + transform.offsetX * layerBounds.width,
                y: baseRect.midY + transform.offsetY * layerBounds.height)
            context.rotate(by: transform.rotation * .pi / 180)
            context.scaleBy(x: transform.scale, y: transform.scale)
            UIGraphicsPushContext(context)
            mask.draw(
                in: CGRect(
                    x: -mask.size.width / 2, y: -mask.size.height / 2,
                    width: mask.size.width, height: mask.size.height),
                blendMode: .destinationIn, alpha: 1)
            UIGraphicsPopContext()
            context.restoreGState()
        }
        context.restoreGState()

        if usesLayer {
            context.endTransparencyLayer()
        }
        _ = hasShadow
    }
    
    public func naturalSize() -> CGSize {
        guard let imageData = imageData, let image = UIImage(data: imageData) else {
            return CGSize(width: 100, height: 100)
        }
        return image.size
    }
    
    public func copy() -> ImageLayer {
        var copy = ImageLayer(
            id: UUID(),
            name: name,
            transform: transform
        )
        copy.filters = filters
        copy.isVisible = isVisible
        copy.zOrder = zOrder
        copy.imageData = imageData
        copy.contentMode = contentMode
        copy.cornerRadius = cornerRadius
        copy.maskShape = maskShape
        copy.clipPathData = clipPathData
        copy.contentTransform = contentTransform
        copy.clipRect = clipRect
        copy.bandClip = bandClip
        copy.bandAngle = bandAngle
        copy.tint = tint
        copy.silhouetteColor = silhouetteColor
        copy.blendMode = blendMode
        copy.maskText = maskText
        copy.maskFontName = maskFontName
        copy.maskTextSpacing = maskTextSpacing
        copy.maskTextChars = maskTextChars
        copy.bitmapId = bitmapId
        copy.softMaskShape = softMaskShape
        copy.softMaskRect = softMaskRect
        copy.softMaskTransform = softMaskTransform
        copy.softMaskFeather = softMaskFeather
        return copy
    }
    
    private func calculateDrawRect(for imageSize: CGSize, in bounds: CGRect) -> CGRect {
        switch contentMode {
        case .scaleToFill:
            return bounds
            
        case .scaleAspectFit:
            let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let scaledSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            return CGRect(
                x: bounds.midX - scaledSize.width / 2,
                y: bounds.midY - scaledSize.height / 2,
                width: scaledSize.width,
                height: scaledSize.height
            )
            
        case .scaleAspectFill:
            let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let scaledSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            return CGRect(
                x: bounds.midX - scaledSize.width / 2,
                y: bounds.midY - scaledSize.height / 2,
                width: scaledSize.width,
                height: scaledSize.height
            )
            
        case .center:
            return CGRect(
                x: bounds.midX - imageSize.width / 2,
                y: bounds.midY - imageSize.height / 2,
                width: imageSize.width,
                height: imageSize.height
            )
            
        case .top:
            return CGRect(
                x: bounds.midX - imageSize.width / 2,
                y: bounds.minY,
                width: imageSize.width,
                height: imageSize.height
            )
            
        case .bottom:
            return CGRect(
                x: bounds.midX - imageSize.width / 2,
                y: bounds.maxY - imageSize.height,
                width: imageSize.width,
                height: imageSize.height
            )
            
        case .left:
            return CGRect(
                x: bounds.minX,
                y: bounds.midY - imageSize.height / 2,
                width: imageSize.width,
                height: imageSize.height
            )
            
        case .right:
            return CGRect(
                x: bounds.maxX - imageSize.width,
                y: bounds.midY - imageSize.height / 2,
                width: imageSize.width,
                height: imageSize.height
            )
            
        case .topLeft:
            return CGRect(x: bounds.minX, y: bounds.minY, width: imageSize.width, height: imageSize.height)
            
        case .topRight:
            return CGRect(x: bounds.maxX - imageSize.width, y: bounds.minY, width: imageSize.width, height: imageSize.height)
            
        case .bottomLeft:
            return CGRect(x: bounds.minX, y: bounds.maxY - imageSize.height, width: imageSize.width, height: imageSize.height)
            
        case .bottomRight:
            return CGRect(x: bounds.maxX - imageSize.width, y: bounds.maxY - imageSize.height, width: imageSize.width, height: imageSize.height)
        }
    }
    
    private func applyFilters(to image: UIImage) -> UIImage {
        guard !filters.isEmpty else { return image }
        
        guard var result = CIImage(image: image)?.oriented(forExifOrientation: image.exifOrientation) else { return image }
        let originalExtent = result.extent
        for filter in filters {
            switch filter {
            case .sepia(let intensity):
                result = result.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: intensity])
            case .blackAndWhite:
                result = result.applyingFilter(
                    "CIColorControls",
                    parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.06])
            case .newsprint:
                result = result.applyingFilter(
                    "CIColorControls",
                    parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.12, kCIInputBrightnessKey: 0.02])
                result = result.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.45])
            case .brightness(let amount):
                result = result.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: amount])
            case .contrast(let amount):
                result = result.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: amount])
            case .saturation(let amount):
                result = result.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: amount])
            case .ink(let hex):
                let color = UIColor(hex: hex) ?? .black
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                color.getRed(&r, green: &g, blue: &b, alpha: &a)
                result = result.applyingFilter(
                    "CIColorControls",
                    parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.05])
                result = result.applyingFilter("CIColorInvert")
                // Light areas leave the paper white; dark areas carry the ink color
                result = result.applyingFilter(
                    "CIColorMatrix",
                    parameters: [
                        "inputRVector": CIVector(x: r - 1, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: g - 1, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: b - 1, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 1),
                    ])
            case .separation(let hex, let channel):
                let color = UIColor(hex: hex) ?? .black
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                color.getRed(&r, green: &g, blue: &b, alpha: &a)
                let index = min(max(channel, 0), 2)
                func row(_ coefficient: CGFloat) -> CIVector {
                    var values: [CGFloat] = [0, 0, 0, 0]
                    values[index] = coefficient
                    return CIVector(x: values[0], y: values[1], z: values[2], w: values[3])
                }
                // An ink plate: paper white where its channel is bright, ink color where it is dark
                result = result.applyingFilter(
                    "CIColorMatrix",
                    parameters: [
                        "inputRVector": row(1 - r),
                        "inputGVector": row(1 - g),
                        "inputBVector": row(1 - b),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputBiasVector": CIVector(x: r, y: g, z: b, w: 1),
                    ])
            case .vintage:
                result = result.applyingFilter("CIPhotoEffectTransfer")
            case .warm:
                result = result.applyingFilter("CITemperatureAndTint", parameters: ["inputTargetNeutral": CIVector(x: 4800, y: 0)])
            case .cool:
                result = result.applyingFilter("CITemperatureAndTint", parameters: ["inputTargetNeutral": CIVector(x: 8500, y: 0)])
            case .none, .blur, .shadow:
                break // Not implemented
            }
        }
        // Some filters (CIColorMatrix) leave an infinite extent; crop back to the photo before drawing it
        let extent = result.extent.isInfinite ? originalExtent : result.extent
        guard let cgImage = Self.filterContext.createCGImage(result.cropped(to: extent), from: extent) else { return image }
        return UIImage(cgImage: cgImage)
    }
    
    private static let filterContext = CIContext()
    private static let softMaskCache = NSCache<NSString, UIImage>()

    /// The filters that change pixels, as a cache key; shadows and none are left out
    private static func pixelFilterKey(_ filters: [LayerFilter]) -> String? {
        var parts: [String] = []
        for filter in filters {
            switch filter {
            case .none, .blur, .shadow:
                continue
            case .brightness(let amount): parts.append("bri:\(amount)")
            case .contrast(let amount): parts.append("con:\(amount)")
            case .saturation(let amount): parts.append("sat:\(amount)")
            case .sepia(let intensity): parts.append("sep:\(intensity)")
            case .blackAndWhite: parts.append("bw")
            case .newsprint: parts.append("news")
            case .ink(let color): parts.append("ink:\(color)")
            case .separation(let color, let channel): parts.append("separation:\(color):\(channel)")
            case .vintage: parts.append("vintage")
            case .warm: parts.append("warm")
            case .cool: parts.append("cool")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "|")
    }

    /// A blurred white shape on transparency. The spotlight transform is applied when it is drawn,
    /// so moving, zooming or turning the spotlight reuses this bitmap.
    private static func softMask(
        shape: GeometryLayer.GeometryShape, rectFractions: [CGFloat]?, feather: CGFloat, layerSize: CGSize
    ) -> UIImage? {
        let baseRect: CGRect
        if let rectFractions, rectFractions.count == 4 {
            baseRect = CGRect(
                x: rectFractions[0] * layerSize.width, y: rectFractions[1] * layerSize.height,
                width: rectFractions[2] * layerSize.width, height: rectFractions[3] * layerSize.height)
        } else {
            baseRect = CGRect(origin: .zero, size: layerSize)
        }
        guard baseRect.width > 1, baseRect.height > 1 else { return nil }
        let feather = max(feather, 0.5)
        let pad = feather * 2.5
        let imageSize = CGSize(width: baseRect.width + pad * 2, height: baseRect.height + pad * 2)
        let scale = max(0.25, min(1, 512 / max(imageSize.width, imageSize.height, 1)))
        let key = "\(shape.rawValue)|\(Int(baseRect.width * 10))|\(Int(baseRect.height * 10))|\(Int(feather * 10))|\(Int(scale * 100))" as NSString
        if let cached = softMaskCache.object(forKey: key) { return cached }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let mask = UIGraphicsImageRenderer(size: imageSize, format: format).image { context in
            let path = shape.path(
                in: CGRect(x: pad, y: pad, width: baseRect.width, height: baseRect.height), corner: 0)
            context.cgContext.addPath(path)
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fillPath()
        }
        var result = mask
        if let cgImage = mask.cgImage {
            let input = CIImage(cgImage: cgImage)
            let blurred = input.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: feather * scale])
                .cropped(to: input.extent)
            if let out = filterContext.createCGImage(blurred, from: input.extent) {
                result = UIImage(cgImage: out, scale: scale, orientation: .up)
            }
        }
        softMaskCache.setObject(result, forKey: key)
        return result
    }

    private static func silhouette(of image: UIImage, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = image.size
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            color.setFill()
            UIRectFillUsingBlendMode(CGRect(origin: .zero, size: size), .sourceIn)
        }
    }

    private static func blendMode(_ name: String?) -> CGBlendMode {
        switch name?.lowercased() {
        case "multiply": return .multiply
        case "screen": return .screen
        case "overlay": return .overlay
        case "darken": return .darken
        case "lighten": return .lighten
        case "softlight": return .softLight
        default: return .normal
        }
    }

    /// Glyph outlines of a word, fitted and centered in `bounds` and turned upright for UIKit
    private static func textPath(
        _ text: String, fontName: String, spacing: CGFloat, chars: String?, in bounds: CGRect
    ) -> CGPath? {
        let font = CTFontCreateWithName(fontName as CFString, 100, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTKernAttributeName as String): spacing,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return nil }
        let nsText = text as NSString
        let allowed = chars.map { Set($0.map { String($0) }) }
        let allGlyphs = CGMutablePath()
        let selected = CGMutablePath()
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
            for index in 0..<count {
                guard let glyphPath = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
                var move = CGAffineTransform(translationX: positions[index].x, y: positions[index].y)
                allGlyphs.addPath(glyphPath, transform: move)
                let keep: Bool
                if let allowed {
                    let location = indices[index]
                    let letter = location < nsText.length
                        ? nsText.substring(with: NSRange(location: location, length: 1)) : ""
                    keep = allowed.contains(letter)
                } else {
                    keep = true
                }
                if keep {
                    selected.addPath(glyphPath, transform: move)
                }
            }
        }
        // Fit the whole word, so separate parts of the word line up when drawn on layers of their own
        let box = allGlyphs.boundingBoxOfPath
        guard box.width > 0, box.height > 0, !selected.isEmpty else { return nil }
        let scale = min(bounds.width / box.width, bounds.height / box.height)
        var fit = CGAffineTransform.identity
        fit = fit.translatedBy(x: bounds.midX, y: bounds.midY)
        fit = fit.scaledBy(x: scale, y: -scale)
        fit = fit.translatedBy(x: -box.midX, y: -box.midY)
        return selected.copy(using: &fit)
    }
}

private extension UIImage {
    var exifOrientation: Int32 {
        switch imageOrientation {
        case .up: return 1
        case .upMirrored: return 2
        case .down: return 3
        case .downMirrored: return 4
        case .leftMirrored: return 5
        case .right: return 6
        case .rightMirrored: return 7
        case .left: return 8
        @unknown default: return 1
        }
    }
}
