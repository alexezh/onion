//
//  TextLayer.swift
//  koukii
//
//  Created by alexezh on 8/18/25.
//


import Foundation
import UIKit
import CoreGraphics

public struct TextLayer: OnionLayer {
    public let id: UUID
    public var name: String
    public var transform: LayerTransform
    public var filters: [LayerFilter]
    public var isVisible: Bool
    public var zOrder: Int
    
    // Text-specific properties
    public var text: String
    public var fontName: String
    public var fontSize: CGFloat
    public var textColor: String // hex color string
    public var textAlignment: TextAlignment
    public var lineSpacing: CGFloat
    public var letterSpacing: CGFloat
    public var maxLines: Int? // nil for unlimited
    
    public let layerType: LayerType = .text
    
    public enum TextAlignment: String, Codable, CaseIterable {
        case left = "left"
        case center = "center"
        case right = "right"
        case justified = "justified"
        
        public var displayName: String {
            switch self {
            case .left: return "Left"
            case .center: return "Center"
            case .right: return "Right"
            case .justified: return "Justified"
            }
        }
        
        public var nsTextAlignment: NSTextAlignment {
            switch self {
            case .left: return .left
            case .center: return .center
            case .right: return .right
            case .justified: return .justified
            }
        }
    }
    
    public init(id: UUID = UUID(), name: String = "Text Layer", transform: LayerTransform = LayerTransform()) {
        self.id = id
        self.name = name
        self.transform = transform
        self.filters = []
        self.isVisible = true
        self.zOrder = 0
        self.text = "Your text here"
        self.fontName = "Helvetica"
        self.fontSize = 24
        self.textColor = "#000000"
        self.textAlignment = .left
        self.lineSpacing = 0
        self.letterSpacing = 0
        self.maxLines = nil
    }
    
    public func render(in context: CGContext, bounds: CGRect) throws {
        guard isVisible, !text.isEmpty else { return }
        
        context.saveGState()
        defer { context.restoreGState() }
        
        // Apply transform
        context.concatenate(transform.transformMatrix)
        
        // Apply opacity
        context.setAlpha(transform.opacity)
        
        // Fix text coordinate system - Core Text uses flipped coordinates
        context.translateBy(x: 0, y: transform.size.height)
        context.scaleBy(x: 1, y: -1)
        
        // Create attributed string
        let attributedString = createAttributedString()
        
        // Calculate text bounds
        let textBounds = CGRect(origin: .zero, size: transform.size)
        
        // Draw text using Core Text
        let framesetter = CTFramesetterCreateWithAttributedString(attributedString)
        let path = CGPath(rect: textBounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)

        // A soft shadow under the letters
        var hasShadow = false
        if let shadow = filters.shadow, let color = UIColor(hex: shadow.color) {
            context.setShadow(offset: shadow.offset, blur: shadow.blur, color: color.cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            hasShadow = true
        }
        CTFrameDraw(frame, context)
        if hasShadow {
            context.endTransparencyLayer()
        }
    }
    
    public func naturalSize() -> CGSize {
        let attributedString = createAttributedString()
        let framesetter = CTFramesetterCreateWithAttributedString(attributedString)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRangeMake(0, 0),
            nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            nil
        )
        return size
    }
    
    /// Height of the text when broken into lines of this width
    public func height(forWidth width: CGFloat) -> CGFloat {
        let framesetter = CTFramesetterCreateWithAttributedString(createAttributedString())
        return CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRangeMake(0, 0), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil).height
    }
    
    public var widestWord: CGFloat {
        text.split(whereSeparator: \.isWhitespace).map { word in
            var layer = self
            layer.text = String(word)
            return layer.naturalSize().width
        }.max() ?? 0
    }
    
    public func copy() -> TextLayer {
        var copy = TextLayer(
            id: UUID(),
            name: name,
            transform: transform
        )
        copy.filters = filters
        copy.isVisible = isVisible
        copy.zOrder = zOrder
        copy.text = text
        copy.fontName = fontName
        copy.fontSize = fontSize
        copy.textColor = textColor
        copy.textAlignment = textAlignment
        copy.lineSpacing = lineSpacing
        copy.letterSpacing = letterSpacing
        copy.maxLines = maxLines
        return copy
    }
    
    private func createAttributedString() -> CFAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [:]
        
        // Font
        if let font = UIFont(name: fontName, size: fontSize) {
            attributes[.font] = font
        } else {
            attributes[.font] = UIFont.systemFont(ofSize: fontSize)
        }
        
        // Color
        if let color = UIColor(hex: textColor) {
            attributes[.foregroundColor] = color
        }
        
        // Alignment (handled via paragraph style)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = textAlignment.nsTextAlignment
        paragraphStyle.lineSpacing = lineSpacing
        
        if maxLines != nil {
            paragraphStyle.lineBreakMode = .byTruncatingTail
        }
        
        attributes[.paragraphStyle] = paragraphStyle
        
        // Letter spacing
        if letterSpacing != 0 {
            attributes[.kern] = letterSpacing
        }
        
        return NSAttributedString(string: text, attributes: attributes) as CFAttributedString
    }
}