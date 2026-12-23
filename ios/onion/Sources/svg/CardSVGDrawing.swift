import Foundation
import UIKit
import CoreGraphics
import Accelerate

public enum CardSVGDrawing {
    public static func comingYear(date: Date = Date()) -> Int {
        let cal = Calendar.current
        let year = cal.component(.year, from: date)
        let month = cal.component(.month, from: date)
        return month > 6 ? year + 1 : year
    }

    public static func draw(_ nodes: [CardSVGNode], in context: CGContext, scale: CGFloat = 1,
                     values: [String: CGFloat] = [:], loop: CGFloat? = nil,
                     viewBox: CGSize = .zero, variantSelection: [String: String] = [:],
                     background: String? = nil, caption: String? = nil, year: Int? = nil) {
        let loopValue = loop ?? 1
        let time = (values["_time"] ?? 0) * loopValue
        let yearValue = year ?? comingYear()
        for node in nodes {
            if let variant = node.variant {
                if let selected = variantSelection[variant.set], selected != variant.name { continue }
            }
            drawNode(node, in: context, outputScale: scale, time: time, values: values,
                     viewBox: viewBox, variantSelection: variantSelection, background: background,
                     caption: caption, year: yearValue, inheritedOpacity: 1, ignoreBlur: false,
                     cardTransform: .identity)
        }
    }

    private static func drawNode(_ node: CardSVGNode, in context: CGContext, outputScale: CGFloat,
                                 time: CGFloat, values: [String: CGFloat], viewBox: CGSize,
                                 variantSelection: [String: String], background: String?,
                                 caption: String?, year: Int, inheritedOpacity: CGFloat,
                                 ignoreBlur: Bool, cardTransform: CGAffineTransform) {
        if let variant = node.variant {
            if let selected = variantSelection[variant.set], selected != node.variant?.name { return }
        }
        var motionTransform = CGAffineTransform.identity
        var motionOpacity: CGFloat = 1
        if let motion = node.motion {
            let origin = motion.origin ?? CGPoint(x: node.localBounds.midX, y: node.localBounds.midY)
            let state = motion.state(time: time, origin: origin)
            motionTransform = state.transform
            motionOpacity = state.opacity
        }
        let opacity = node.opacity * motionOpacity

        context.saveGState()
        defer { context.restoreGState() }

        // The clip outline is stored in card units, so it does not move with the node's motion.
        if let clip = node.clip {
            var inverse = cardTransform.inverted()
            if let inParent = clip.copy(using: &inverse) {
                context.addPath(inParent)
                context.clip()
            }
        }

        // Motion happens in the node's own space, before its own transform.
        let local = CardSVGValues.multiply(node.localTransform, motionTransform)
        if !local.isIdentity { context.concatenate(local) }
        let nodeCardTransform = CardSVGValues.multiply(cardTransform, local)

        if !ignoreBlur, let blur = node.blur, blur > 0 {
            drawBlurred(node, in: context, outputScale: outputScale, time: time, values: values,
                        viewBox: viewBox, variantSelection: variantSelection, background: background,
                        caption: caption, year: year, opacity: opacity * inheritedOpacity,
                        blur: blur, cardTransform: nodeCardTransform)
            return
        }

        if case .group(let children) = node.kind {
            let effective = opacity * inheritedOpacity
            if effective < 0.999 && children.count > 1 {
                context.setAlpha(effective)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                for child in children {
                    drawNode(child, in: context, outputScale: outputScale, time: time, values: values,
                             viewBox: viewBox, variantSelection: variantSelection, background: background,
                             caption: caption, year: year, inheritedOpacity: 1, ignoreBlur: ignoreBlur,
                             cardTransform: nodeCardTransform)
                }
                context.endTransparencyLayer()
                context.setAlpha(1)
            } else {
                for child in children {
                    drawNode(child, in: context, outputScale: outputScale, time: time, values: values,
                             viewBox: viewBox, variantSelection: variantSelection, background: background,
                             caption: caption, year: year, inheritedOpacity: effective,
                             ignoreBlur: ignoreBlur, cardTransform: nodeCardTransform)
                }
            }
            return
        }

        let effective = opacity * inheritedOpacity
        switch node.kind {
        case .shape(let path):
            drawPath(path, node: node, in: context, opacity: effective, viewBox: viewBox,
                     background: background)
        case .text(let run):
            if let resolved = CardSVGTextEngine.resolved(run: run, caption: caption, year: year) {
                drawPath(resolved.path, node: node, in: context, opacity: effective,
                         viewBox: viewBox, background: background)
            }
        case .photoSlot:
            break
        case .group:
            break
        }
    }

    // MARK: - Fills and strokes

    private static func drawPath(_ path: CGPath, node: CardSVGNode, in context: CGContext,
                                 opacity: CGFloat, viewBox: CGSize, background: String?) {
        var fill = node.fill
        if node.role == .background, let bg = background, let c = CardSVGValues.color(bg) {
            fill = .color(c)
        }
        let rule = node.fillRule
        // paint-order: stroke puts the stroke under the fill.
        let strokeFirst = node.stroke?.strokeFirst ?? false
        if strokeFirst { drawStroke(path, node: node, in: context, opacity: opacity, viewBox: viewBox) }
        if let fill {
            let alpha = opacity * node.fillOpacity
            switch fill {
            case .color(let color):
                let c = CardSVGValues.color(color, alpha: alpha)
                context.setFillColor(c)
                context.addPath(path)
                fillPath(context, rule: rule)
            case .linear, .radial:
                context.saveGState()
                context.addPath(path)
                if rule == .evenOdd { context.clip(using: .evenOdd) } else { context.clip() }
                if alpha < 0.999 { context.setAlpha(alpha) }
                drawGradient(fill, in: context, bbox: path.boundingBoxOfPath, viewBox: viewBox)
                context.restoreGState()
            }
        }
        if !strokeFirst { drawStroke(path, node: node, in: context, opacity: opacity, viewBox: viewBox) }
    }

    private static func drawStroke(_ path: CGPath, node: CardSVGNode, in context: CGContext,
                                   opacity: CGFloat, viewBox: CGSize) {
        if let stroke = node.stroke {
            let alpha = opacity * node.strokeOpacity
            context.saveGState()
            context.setLineWidth(stroke.width)
            context.setLineCap(stroke.cap)
            context.setLineJoin(stroke.join)
            context.setMiterLimit(stroke.miterLimit)
            if !stroke.dash.isEmpty {
                context.setLineDash(phase: stroke.dashOffset, lengths: stroke.dash)
            }
            switch stroke.paint {
            case .color(let color):
                let c = CardSVGValues.color(color, alpha: alpha)
                context.setStrokeColor(c)
                context.addPath(path)
                context.strokePath()
            case .linear, .radial:
                context.addPath(path)
                context.replacePathWithStrokedPath()
                context.clip()
                if alpha < 0.999 { context.setAlpha(alpha) }
                drawGradient(stroke.paint, in: context, bbox: path.boundingBoxOfPath, viewBox: viewBox)
            }
            context.restoreGState()
        }
    }

    private static func fillPath(_ context: CGContext, rule: CGPathFillRule) {
        if rule == .evenOdd { context.fillPath(using: .evenOdd) } else { context.fillPath() }
    }

    private static func resolveGradientCoordinate(_ coord: CardSVGGradient.Coordinate?, default def: CGFloat,
                                                  units: CardSVGGradient.Units, viewport: CGFloat) -> CGFloat {
        guard let coord else { return def }
        switch units {
        case .objectBoundingBox:
            switch coord {
            case .number(let v): return v
            case .percent(let p): return p
            }
        case .userSpaceOnUse:
            switch coord {
            case .number(let v): return v
            case .percent(let p): return p * viewport
            }
        }
    }

    private static func drawGradient(_ paint: CardSVGPaint, in context: CGContext,
                                     bbox: CGRect, viewBox: CGSize) {
        let gradient: CardSVGGradient
        let isLinear: Bool
        switch paint {
        case .linear(let g): gradient = g; isLinear = true
        case .radial(let g): gradient = g; isLinear = false
        case .color: return
        }
        guard !gradient.stops.isEmpty else { return }
        let colors = gradient.stops.map { $0.color }
        let locations = gradient.stops.map { $0.offset }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else { return }
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

        context.saveGState()
        defer { context.restoreGState() }

        switch gradient.units {
        case .objectBoundingBox:
            context.translateBy(x: bbox.minX, y: bbox.minY)
            context.scaleBy(x: bbox.width, y: bbox.height)
            if !gradient.transform.isIdentity { context.concatenate(gradient.transform) }
            let width: CGFloat = 1, height: CGFloat = 1
            if isLinear {
                let x1 = resolveGradientCoordinate(gradient.x1, default: 0, units: .objectBoundingBox, viewport: width)
                let y1 = resolveGradientCoordinate(gradient.y1, default: 0, units: .objectBoundingBox, viewport: height)
                let x2 = resolveGradientCoordinate(gradient.x2, default: 1, units: .objectBoundingBox, viewport: width)
                let y2 = resolveGradientCoordinate(gradient.y2, default: 0, units: .objectBoundingBox, viewport: height)
                context.drawLinearGradient(cg, start: CGPoint(x: x1, y: y1), end: CGPoint(x: x2, y: y2), options: options)
            } else {
                let cx = resolveGradientCoordinate(gradient.cx, default: 0.5, units: .objectBoundingBox, viewport: width)
                let cy = resolveGradientCoordinate(gradient.cy, default: 0.5, units: .objectBoundingBox, viewport: height)
                let r = resolveGradientCoordinate(gradient.r, default: 0.5, units: .objectBoundingBox, viewport: width)
                let fx = resolveGradientCoordinate(gradient.fx, default: cx, units: .objectBoundingBox, viewport: width)
                let fy = resolveGradientCoordinate(gradient.fy, default: cy, units: .objectBoundingBox, viewport: height)
                if r > 0 {
                    context.drawRadialGradient(cg, startCenter: CGPoint(x: fx, y: fy), startRadius: 0,
                                               endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: options)
                }
            }
        case .userSpaceOnUse:
            if !gradient.transform.isIdentity { context.concatenate(gradient.transform) }
            if isLinear {
                let x1 = resolveGradientCoordinate(gradient.x1, default: 0, units: .userSpaceOnUse, viewport: viewBox.width)
                let y1 = resolveGradientCoordinate(gradient.y1, default: 0, units: .userSpaceOnUse, viewport: viewBox.height)
                let x2 = resolveGradientCoordinate(gradient.x2, default: viewBox.width, units: .userSpaceOnUse, viewport: viewBox.width)
                let y2 = resolveGradientCoordinate(gradient.y2, default: 0, units: .userSpaceOnUse, viewport: viewBox.height)
                context.drawLinearGradient(cg, start: CGPoint(x: x1, y: y1), end: CGPoint(x: x2, y: y2), options: options)
            } else {
                let cx = resolveGradientCoordinate(gradient.cx, default: viewBox.width * 0.5, units: .userSpaceOnUse, viewport: viewBox.width)
                let cy = resolveGradientCoordinate(gradient.cy, default: viewBox.height * 0.5, units: .userSpaceOnUse, viewport: viewBox.height)
                let diagonal = sqrt(viewBox.width * viewBox.width + viewBox.height * viewBox.height) / sqrt(2)
                let r = resolveGradientCoordinate(gradient.r, default: 0.5, units: .userSpaceOnUse, viewport: diagonal)
                let fx = resolveGradientCoordinate(gradient.fx, default: cx, units: .userSpaceOnUse, viewport: viewBox.width)
                let fy = resolveGradientCoordinate(gradient.fy, default: cy, units: .userSpaceOnUse, viewport: viewBox.height)
                if r > 0 {
                    context.drawRadialGradient(cg, startCenter: CGPoint(x: fx, y: fy), startRadius: 0,
                                               endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: options)
                }
            }
        }
    }

    // MARK: - Blur


    /// Bounds of a node in its own coordinates, including text laid out on demand (for blur groups).
    private static func resolvedBounds(of node: CardSVGNode, caption: String?, year: Int) -> CGRect {
        switch node.kind {
        case .group(let children):
            var union = CGRect.null
            for child in children {
                let b = resolvedBounds(of: child, caption: caption, year: year).applying(child.localTransform)
                if b.isNull { continue }
                union = union.isNull ? b : union.union(b)
            }
            return union.isNull ? node.localBounds : union
        case .text(let run):
            if node.localBounds.width > 0 || node.localBounds.height > 0 { return node.localBounds }
            if let resolved = CardSVGTextEngine.resolved(run: run, caption: caption, year: year) {
                let b = resolved.path.boundingBoxOfPath
                return b.isNull ? node.localBounds : b
            }
            return node.localBounds
        default:
            return node.localBounds
        }
    }

    private static func drawBlurred(_ node: CardSVGNode, in context: CGContext, outputScale: CGFloat,
                                    time: CGFloat, values: [String: CGFloat], viewBox: CGSize,
                                    variantSelection: [String: String], background: String?,
                                    caption: String?, year: Int, opacity: CGFloat, blur: CGFloat,
                                    cardTransform: CGAffineTransform) {
        let ctmScale = cardSVGScale(node.ctm)
        let localBlur = ctmScale > 0 ? blur / ctmScale : blur
        // Current context is already in the node's local coordinate system.
        let currentScale: CGFloat = {
            let t = context.ctm
            return sqrt(abs(t.a * t.d - t.b * t.c))
        }()
        // A blur keeps no detail finer than itself, so blur a smaller copy: about 2.5 pixels per
        // standard deviation, then draw it scaled up. Large soft glows cost a few ms instead of tens.
        let sigmaPixels = localBlur * currentScale
        let renderScale = max(currentScale / max(1, sigmaPixels / 2.5), 0.01)
        let baseBounds = resolvedBounds(of: node, caption: caption, year: year)
        let bounds = baseBounds.insetBy(dx: -3 * localBlur, dy: -3 * localBlur)
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return }
        let pixelWidth = Int(ceil(bounds.width * renderScale))
        let pixelHeight = Int(ceil(bounds.height * renderScale))
        guard pixelWidth > 0, pixelHeight > 0, pixelWidth <= 4096, pixelHeight <= 4096 else {
            // Too large to blur cheaply; draw it unblurred.
            drawNodeUnblurred(node, in: context, outputScale: outputScale, time: time, values: values,
                              viewBox: viewBox, variantSelection: variantSelection, background: background,
                              caption: caption, year: year, inheritedOpacity: 1,
                              cardTransform: cardTransform)
            return
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let bitmap = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        // Map node-local (top-left, y down) coordinates into the bitmap.
        bitmap.translateBy(x: 0, y: CGFloat(pixelHeight))
        bitmap.scaleBy(x: 1, y: -1)
        bitmap.scaleBy(x: renderScale, y: renderScale)
        bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
        drawNodeUnblurred(node, in: bitmap, outputScale: outputScale, time: time, values: values,
                          viewBox: viewBox, variantSelection: variantSelection, background: background,
                          caption: caption, year: year, inheritedOpacity: 1,
                          cardTransform: cardTransform)
        boxBlur(bitmap, sigma: localBlur * renderScale)
        guard let filtered = bitmap.makeImage() else { return }
        context.saveGState()
        if opacity < 0.999 { context.setAlpha(opacity) }
        context.interpolationQuality = .high
        UIGraphicsPushContext(context)
        UIImage(cgImage: filtered).draw(in: bounds)
        UIGraphicsPopContext()
        context.restoreGState()
    }

    /// Three box passes approximate a Gaussian of this standard deviation (as librsvg does), in place.
    /// Works on any 4-channel premultiplied bitmap; the channel order does not matter.
    private static func boxBlur(_ bitmap: CGContext, sigma: CGFloat) {
        guard sigma > 0.01, let data = bitmap.data, bitmap.bitsPerPixel == 32 else { return }
        let rowBytes = bitmap.bytesPerRow, height = bitmap.height
        guard let scratch = malloc(rowBytes * height) else { return }
        defer { free(scratch) }
        var source = vImage_Buffer(data: data, height: vImagePixelCount(height),
                                   width: vImagePixelCount(bitmap.width), rowBytes: rowBytes)
        var target = vImage_Buffer(data: scratch, height: source.height, width: source.width, rowBytes: rowBytes)
        var size = UInt32(max(1, (sqrt(4 * sigma * sigma + 1)).rounded()))
        if size % 2 == 0 { size += 1 }
        var clear: [UInt8] = [0, 0, 0, 0]
        for _ in 0..<3 {
            vImageBoxConvolve_ARGB8888(&source, &target, nil, 0, 0, size, size, &clear,
                                       vImage_Flags(kvImageBackgroundColorFill))
            swap(&source, &target)
        }
        if source.data != data { memcpy(data, source.data, rowBytes * height) }
    }

    private static func drawNodeUnblurred(_ node: CardSVGNode, in context: CGContext,
                                          outputScale: CGFloat, time: CGFloat, values: [String: CGFloat],
                                          viewBox: CGSize, variantSelection: [String: String],
                                          background: String?, caption: String?, year: Int,
                                          inheritedOpacity: CGFloat, cardTransform: CGAffineTransform) {
        // Draw the node's content in the node's local space, without its transform, clip or blur.
        let opacity = node.opacity * (node.motion.map { motionState($0, node: node, time: time).opacity } ?? 1)
        if case .group(let children) = node.kind {
            let effective = opacity * inheritedOpacity
            if effective < 0.999 && children.count > 1 {
                context.saveGState()
                context.setAlpha(effective)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                for child in children {
                    drawNodeForBlur(child, in: context, outputScale: outputScale, time: time, values: values,
                                    viewBox: viewBox, variantSelection: variantSelection, background: background,
                                    caption: caption, year: year, inheritedOpacity: 1,
                                    cardTransform: cardTransform)
                }
                context.endTransparencyLayer()
                context.restoreGState()
            } else {
                for child in children {
                    drawNodeForBlur(child, in: context, outputScale: outputScale, time: time, values: values,
                                    viewBox: viewBox, variantSelection: variantSelection, background: background,
                                    caption: caption, year: year, inheritedOpacity: effective,
                                    cardTransform: cardTransform)
                }
            }
            return
        }
        let effective = opacity * inheritedOpacity
        switch node.kind {
        case .shape(let path):
            drawPath(path, node: node, in: context, opacity: effective, viewBox: viewBox, background: background)
        case .text(let run):
            if let resolved = CardSVGTextEngine.resolved(run: run, caption: caption, year: year) {
                drawPath(resolved.path, node: node, in: context, opacity: effective, viewBox: viewBox, background: background)
            }
        default: break
        }
    }

    private static func motionState(_ motion: CardSVGMotion, node: CardSVGNode, time: CGFloat) -> CardSVGMotion.State {
        let origin = motion.origin ?? CGPoint(x: node.localBounds.midX, y: node.localBounds.midY)
        return motion.state(time: time, origin: origin)
    }

    /// Draws a child inside a blurred node's offscreen bitmap. The child's transform,
    /// clip and motion still apply; its own blur is folded into the same blur pass.
    private static func drawNodeForBlur(_ child: CardSVGNode, in context: CGContext, outputScale: CGFloat,
                                        time: CGFloat, values: [String: CGFloat], viewBox: CGSize,
                                        variantSelection: [String: String], background: String?,
                                        caption: String?, year: Int, inheritedOpacity: CGFloat,
                                        cardTransform: CGAffineTransform) {
        if let variant = child.variant {
            if let selected = variantSelection[variant.set], selected != variant.name { return }
        }
        var motionTransform = CGAffineTransform.identity
        var motionOpacity: CGFloat = 1
        if let motion = child.motion {
            let state = motionState(motion, node: child, time: time)
            motionTransform = state.transform
            motionOpacity = state.opacity
        }
        context.saveGState()
        defer { context.restoreGState() }
        if let clip = child.clip {
            var inverse = cardTransform.inverted()
            if let inParent = clip.copy(using: &inverse) {
                context.addPath(inParent)
                context.clip()
            }
        }
        let local = CardSVGValues.multiply(child.localTransform, motionTransform)
        if !local.isIdentity { context.concatenate(local) }
        let childCardTransform = CardSVGValues.multiply(cardTransform, local)
        let effective = child.opacity * motionOpacity * inheritedOpacity
        if case .group(let children) = child.kind {
            if effective < 0.999 && children.count > 1 {
                context.saveGState()
                context.setAlpha(effective)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                for grand in children {
                    drawNodeForBlur(grand, in: context, outputScale: outputScale, time: time, values: values,
                                    viewBox: viewBox, variantSelection: variantSelection, background: background,
                                    caption: caption, year: year, inheritedOpacity: 1,
                                    cardTransform: childCardTransform)
                }
                context.endTransparencyLayer()
                context.restoreGState()
            } else {
                for grand in children {
                    drawNodeForBlur(grand, in: context, outputScale: outputScale, time: time, values: values,
                                    viewBox: viewBox, variantSelection: variantSelection, background: background,
                                    caption: caption, year: year, inheritedOpacity: effective,
                                    cardTransform: childCardTransform)
                }
            }
            return
        }
        switch child.kind {
        case .shape(let path):
            drawPath(path, node: child, in: context, opacity: effective, viewBox: viewBox, background: background)
        case .text(let run):
            if let resolved = CardSVGTextEngine.resolved(run: run, caption: caption, year: year) {
                drawPath(resolved.path, node: child, in: context, opacity: effective, viewBox: viewBox, background: background)
            }
        default: break
        }
    }
}
