//
//  OnionModels.swift
//  koukii
//
//  Created by Claude on 8/17/25.
//

import Foundation
import UIKit
import CoreGraphics

// MARK: - Layer Transform

public struct LayerTransform: Codable, Equatable {
    public var position: CGPoint = .zero
    public var size: CGSize = CGSize(width: 100, height: 100)
    public var rotation: CGFloat = 0 // in radians
    public var scale: CGFloat = 1.0
    public var opacity: CGFloat = 1.0
    public var anchorPoint: CGPoint = CGPoint(x: 0.5, y: 0.5) // normalized (0-1)
    
    public init(position: CGPoint = .zero, size: CGSize = CGSize(width: 100, height: 100)) {
        self.position = position
        self.size = size
    }
    
    /// Calculate the transformation matrix for this layer
    public var transformMatrix: CGAffineTransform {
        // Scale and rotate around the anchor point, then move into place
        let anchorX = size.width * anchorPoint.x
        let anchorY = size.height * anchorPoint.y
        return CGAffineTransform(translationX: position.x + anchorX, y: position.y + anchorY)
            .rotated(by: rotation)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -anchorX, y: -anchorY)
    }
    
    /// Calculate the bounding rect after transformation
    public var transformedBounds: CGRect {
        let rect = CGRect(origin: .zero, size: size)
        return rect.applying(transformMatrix)
    }
}

/// Moves, scales and turns the image inside its layer, as a crop
public struct ImageContentTransform: Codable, Equatable {
    /// 1 shows the whole aspect-filled image
    public var scale: CGFloat = 1
    /// Offset to the right, as a fraction of the layer's width
    public var offsetX: CGFloat = 0
    /// Offset down, as a fraction of the layer's height
    public var offsetY: CGFloat = 0
    /// Degrees clockwise
    public var rotation: CGFloat = 0
    /// Mirror the photo horizontally before rotation. Nil means false for older saved projects.
    public var mirrored: Bool? = nil

    public init(scale: CGFloat = 1, offsetX: CGFloat = 0, offsetY: CGFloat = 0, rotation: CGFloat = 0,
                mirrored: Bool? = nil) {
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.rotation = rotation
        self.mirrored = mirrored
    }

    public static let identity = ImageContentTransform()

    public var isIdentity: Bool {
        mirrored != true && abs(scale - 1) < 0.001 && abs(offsetX) < 0.001 && abs(offsetY) < 0.001 && abs(rotation) < 0.05
    }

    /// The closest crop to this one in which the photo still covers the whole frame.
    /// The photo is drawn aspect-filled in the frame, so it can only move or turn when it is large enough.
    public func covering(imageSize: CGSize, slotSize: CGSize) -> ImageContentTransform {
        guard imageSize.width > 0, imageSize.height > 0, slotSize.width > 0, slotSize.height > 0 else { return self }
        let fill = max(slotSize.width / imageSize.width, slotSize.height / imageSize.height)
        let drawnWidth = imageSize.width * fill
        let drawnHeight = imageSize.height * fill
        let theta = rotation * .pi / 180
        let c = cos(theta), s = sin(theta)
        let ac = abs(c), asin = abs(s)
        let halfX = slotSize.width / 2 * ac + slotSize.height / 2 * asin
        let halfY = slotSize.width / 2 * asin + slotSize.height / 2 * ac
        // A turned photo needs a little extra, so no sliver of the frame shows at its rounded corners
        let needed = max(2 * halfX / drawnWidth, 2 * halfY / drawnHeight)
        let minimumScale = needed > 1.0001 ? needed * 1.001 : 1

        var result = self
        result.scale = max(scale, minimumScale)

        func covers(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let halfWidth = drawnWidth * result.scale / 2
            let halfHeight = drawnHeight * result.scale / 2
            for qx in [-slotSize.width / 2, slotSize.width / 2] {
                for qy in [-slotSize.height / 2, slotSize.height / 2] {
                    let dx = qx - x, dy = qy - y
                    let ux = c * dx + s * dy
                    let uy = -s * dx + c * dy
                    if abs(ux) > halfWidth || abs(uy) > halfHeight { return false }
                }
            }
            return true
        }

        let ox = offsetX * slotSize.width
        let oy = offsetY * slotSize.height
        if covers(ox, oy) {
            result.offsetX = offsetX
            result.offsetY = offsetY
        } else {
            // Slide back toward the middle until the frame is covered again
            var low: CGFloat = 0, high: CGFloat = 1
            for _ in 0..<20 {
                let mid = (low + high) / 2
                if covers(ox * mid, oy * mid) { low = mid } else { high = mid }
            }
            result.offsetX = offsetX * low
            result.offsetY = offsetY * low
        }
        return result
    }
}

// MARK: - Layer Filter

public enum LayerFilter: Codable, Equatable, CaseIterable {
    case none
    case blur(radius: CGFloat)
    case brightness(amount: CGFloat) // -1.0 to 1.0
    case contrast(amount: CGFloat)   // 0.0 to 2.0
    case saturation(amount: CGFloat) // 0.0 to 2.0
    case sepia(intensity: CGFloat)   // 0.0 to 1.0
    case blackAndWhite
    case newsprint
    case ink(color: String)
    case separation(color: String, channel: Int)
    case vintage
    case warm
    case cool
    case shadow(offset: CGSize, blur: CGFloat, color: String) // color as hex string

    public static var allCases: [LayerFilter] {
        return [
            .none,
            .blur(radius: 5.0),
            .brightness(amount: 0.2),
            .contrast(amount: 1.2),
            .saturation(amount: 1.3),
            .sepia(intensity: 0.8),
            .blackAndWhite,
            .newsprint,
            .ink(color: "#24324A"),
            .separation(color: "#00A8E8", channel: 0),
            .vintage,
            .warm,
            .cool,
            .shadow(offset: CGSize(width: 2, height: 2), blur: 4, color: "#000000")
        ]
    }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .blur: return "Blur"
        case .brightness: return "Brightness"
        case .contrast: return "Contrast"
        case .saturation: return "Saturation"
        case .sepia: return "Sepia"
        case .blackAndWhite: return "Black & White"
        case .newsprint: return "Newsprint"
        case .ink: return "Ink"
        case .separation: return "Separation"
        case .vintage: return "Vintage"
        case .warm: return "Warm"
        case .cool: return "Cool"
        case .shadow: return "Shadow"
        }
    }
}

extension LayerFilter {
    /// A shadow's offset, blur and color, when this filter is a shadow
    public var shadow: (offset: CGSize, blur: CGFloat, color: String)? {
        if case .shadow(let offset, let blur, let color) = self { return (offset, blur, color) }
        return nil
    }
}

extension Array where Element == LayerFilter {
    /// The first shadow on a layer
    public var shadow: (offset: CGSize, blur: CGFloat, color: String)? {
        compactMap(\.shadow).first
    }
}

// MARK: - Base Layer Protocol

public protocol OnionLayer: Codable, Identifiable, Equatable {
    var id: UUID { get }
    var name: String { get set }
    var transform: LayerTransform { get set }
    var filters: [LayerFilter] { get set }
    var isVisible: Bool { get set }
    var zOrder: Int { get set }
    var layerType: LayerType { get }
    
    /// Render this layer to a CGContext with the given bounds
    func render(in context: CGContext, bounds: CGRect) throws
    
    /// Get the natural size of this layer content
    func naturalSize() -> CGSize
    
    /// Create a copy of this layer
    func copy() -> Self
}

// MARK: - Layer Type Enum

public enum LayerType: String, Codable, CaseIterable {
    case image = "image"
    case text = "text"
    case geometry = "geometry"
    case group = "group"
    case svg = "svg"
    
    public var displayName: String {
        switch self {
        case .image: return "Image"
        case .text: return "Text"
        case .geometry: return "Shape"
        case .group: return "Group"
        case .svg: return "SVG"
        }
    }
}

// MARK: - Type-Erased Layer Wrapper


