//
//  OnionRenderer.swift
//  koukii
//
//  Created by Claude on 8/17/25.
//

import Foundation
import UIKit
import CoreGraphics
import CoreImage
import SwiftUI

// MARK: - Rendering Configuration

public struct OnionRenderConfig {
    public let size: CGSize
    public let scale: CGFloat
    public let backgroundColor: UIColor
    public let quality: RenderQuality
    public let format: RenderFormat
    
    public enum RenderQuality: String, CaseIterable {
        case preview = "preview"     // Low quality, fast rendering
        case standard = "standard"   // Standard quality
        case high = "high"          // High quality, slower rendering
        case print = "print"        // Print quality, highest resolution
        
        public var displayName: String {
            switch self {
            case .preview: return "Preview"
            case .standard: return "Standard"
            case .high: return "High Quality"
            case .print: return "Print Quality"
            }
        }
        
        public var scaleFactor: CGFloat {
            switch self {
            case .preview: return 0.5
            case .standard: return 1.0
            case .high: return 2.0
            case .print: return 3.0
            }
        }
        
        public var compressionQuality: CGFloat {
            switch self {
            case .preview: return 0.6
            case .standard: return 0.8
            case .high: return 0.9
            case .print: return 0.95
            }
        }
    }
    
    public enum RenderFormat: String, CaseIterable {
        case jpeg = "jpeg"
        case png = "png"
        case heic = "heic"
        
        public var displayName: String {
            switch self {
            case .jpeg: return "JPEG"
            case .png: return "PNG"
            case .heic: return "HEIC"
            }
        }
        
        public var supportsTransparency: Bool {
            switch self {
            case .jpeg, .heic: return false
            case .png: return true
            }
        }
    }
    
    public init(scene: OnionScene, quality: RenderQuality = .standard, format: RenderFormat = .jpeg) {
        self.size = scene.size
        self.scale = quality.scaleFactor * UIScreen.main.scale
        self.backgroundColor = UIColor(hex: scene.backgroundColor) ?? .white
        self.quality = quality
        self.format = format
    }
    
    public init(size: CGSize, quality: RenderQuality = .standard, format: RenderFormat = .jpeg, backgroundColor: UIColor = .white) {
        self.size = size
        self.scale = quality.scaleFactor * UIScreen.main.scale
        self.backgroundColor = backgroundColor
        self.quality = quality
        self.format = format
    }
    
    public var renderSize: CGSize {
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

// MARK: - Rendering Result

public struct OnionRenderResult {
    public let image: UIImage
    public let data: Data
    public let config: OnionRenderConfig
    public let renderTime: TimeInterval
    public let statistics: RenderStatistics
    
    public struct RenderStatistics {
        public let totalLayers: Int
        public var visibleLayers: Int
        public var skippedLayers: Int
        public var filterApplications: Int
        public var memoryUsage: Int64 // bytes
        public let renderSize: CGSize
    }
}

// MARK: - Rendering Errors

public enum OnionRenderError: LocalizedError {
    case invalidScene
    case invalidLayer(UUID)
    case renderingFailed(String)
    case imageConversionFailed
    case insufficientMemory
    case cancelled
    
    public var errorDescription: String? {
        switch self {
        case .invalidScene:
            return "Invalid scene configuration"
        case .invalidLayer(let id):
            return "Invalid layer: \(id)"
        case .renderingFailed(let message):
            return "Rendering failed: \(message)"
        case .imageConversionFailed:
            return "Failed to convert rendered image"
        case .insufficientMemory:
            return "Insufficient memory for rendering"
        case .cancelled:
            return "Rendering was cancelled"
        }
    }
}

// MARK: - Onion Renderer

public class OnionRenderer: ObservableObject {
    public static let shared = OnionRenderer()
    
    @Published public var isRendering: Bool = false
    @Published public var renderProgress: Float = 0.0
    @Published public var currentOperation: String = ""
    
    private var renderTasks: [UUID: Task<OnionRenderResult, Error>] = [:]
    private let renderQueue = DispatchQueue(label: "com.koukii.onion.render", qos: .userInitiated)
    private let taskLock = NSLock()
    
    private init() {}
    
    // MARK: - Public Rendering Interface
    
    /// Render scene to UIImage for preview
    public func renderPreview(scene: OnionScene) async throws -> UIImage {
        let config = OnionRenderConfig(scene: scene, quality: .preview)
        let result = try await render(scene: scene, config: config, encodeOutput: false)
        return result.image
    }
    
    /// Render scene to high-quality image data
    public func renderHighQuality(scene: OnionScene, format: OnionRenderConfig.RenderFormat = .jpeg) async throws -> OnionRenderResult {
        let config = OnionRenderConfig(scene: scene, quality: .high, format: format)
        return try await render(scene: scene, config: config)
    }
    
    /// Render scene with custom configuration
    public func render(scene: OnionScene, config: OnionRenderConfig, encodeOutput: Bool = true) async throws -> OnionRenderResult {
        let taskId = UUID()
        
        return try await withTaskCancellationHandler {
            let task = Task {
                return try await performRender(scene: scene, config: config, taskId: taskId, encodeOutput: encodeOutput)
            }
            
            taskLock.lock()
            renderTasks[taskId] = task
            taskLock.unlock()
            
            defer {
                taskLock.lock()
                renderTasks.removeValue(forKey: taskId)
                taskLock.unlock()
            }
            
            return try await task.value
        } onCancel: {
            Task {
                taskLock.lock()
                renderTasks[taskId]?.cancel()
                renderTasks.removeValue(forKey: taskId)
                taskLock.unlock()
            }
        }
    }
    
    /// Cancel all ongoing renders
    public func cancelAllRenders() {
        DispatchQueue.main.async {
            self.taskLock.lock()
            for task in self.renderTasks.values {
                task.cancel()
            }
            self.renderTasks.removeAll()
            self.taskLock.unlock()
            self.isRendering = false
            self.renderProgress = 0.0
            self.currentOperation = ""
        }
    }
    
    // MARK: - Core Rendering Implementation
    
    private func performRender(scene: OnionScene, config: OnionRenderConfig, taskId: UUID, encodeOutput: Bool) async throws -> OnionRenderResult {
        let startTime = Date()
        
        // A preview renders on every move of a finger: no progress for it, which costs a trip to the main thread
        let reportsProgress = config.quality != .preview
        func report(_ value: Float, _ operation: String) async {
            if reportsProgress { await updateProgress(value, operation: operation) }
        }
        await report(0.0, "Preparing render...")
        
        // Validate scene
        guard !scene.layers.isEmpty else {
            throw OnionRenderError.invalidScene
        }
        
        // Check for cancellation
        try Task.checkCancellation()
        
        await report(0.1, "Creating render context...")
        
        // Create graphics context
        let renderSize = config.renderSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = config.scale
        format.opaque = !config.format.supportsTransparency
        // Wide color only for the finished card: it doubles the memory a frame takes, which a preview does not need
        format.preferredRange = config.quality == .preview ? .standard : .extended
        
        let renderer = UIGraphicsImageRenderer(size: config.size, format: format)
        
        // Prepare statistics
        var statistics = OnionRenderResult.RenderStatistics(
            totalLayers: scene.layers.count,
            visibleLayers: 0,
            skippedLayers: 0,
            filterApplications: 0,
            memoryUsage: 0,
            renderSize: renderSize
        )
        
        await report(0.2, "Rendering layers...")
        
        // Render image
        let image = try renderer.image { context in
            let cgContext = context.cgContext
            
            // Use standard top-left coordinate system for consistent layer positioning
            
            // Set background
            cgContext.setFillColor(config.backgroundColor.cgColor)
            cgContext.fill(CGRect(origin: .zero, size: config.size))
            
            // Sort layers by z-order
            let sortedLayers = scene.layers.sorted { $0.zOrder < $1.zOrder }

            // A preview draws the layers that did not change since its last frame from pictures (OnionLayerCache)
            if config.quality == .preview {
                let bounds = CGRect(origin: .zero, size: config.size)
                let sceneKey = OnionLayerCache.sceneKey(scene, config: config)
                let visible = sortedLayers.filter(\.isVisible)
                statistics.visibleLayers = visible.count
                statistics.skippedLayers = sortedLayers.count - visible.count
                let (steps, keys) = OnionLayerCache.shared.plan(visible, sceneKey: sceneKey)
                var runs: [String: UIImage] = [:]
                let runFormat = UIGraphicsImageRendererFormat()
                runFormat.scale = config.scale
                runFormat.opaque = false
                runFormat.preferredRange = .standard
                for step in steps {
                    if Task.isCancelled { return } // The caller drops a cancelled frame
                    switch step {
                    case .direct(let layer):
                        do {
                            try self.renderLayer(layer, in: cgContext, bounds: bounds, config: config)
                        } catch {
                            print("⚠️ OnionRenderer: Failed to render layer \(layer.id): \(error)")
                        }
                    case .run(let key, let layers, let cached):
                        let picture = cached ?? UIGraphicsImageRenderer(size: config.size, format: runFormat).image { run in
                            for layer in layers {
                                do {
                                    try self.renderLayer(layer, in: run.cgContext, bounds: bounds, config: config)
                                } catch {
                                    print("⚠️ OnionRenderer: Failed to render layer \(layer.id): \(error)")
                                }
                            }
                        }
                        runs[key] = picture
                        UIGraphicsPushContext(cgContext)
                        picture.draw(in: bounds)
                        UIGraphicsPopContext()
                    }
                }
                OnionLayerCache.shared.finish(sceneKey: sceneKey, keys: keys, runs: runs)
                let drawn = steps.reduce(0) { count, step in
                    if case .direct = step { return count + 1 }
                    if case .run(_, let layers, nil) = step { return count + layers.count }
                    return count
                }
                print("🧅 OnionRenderer: \(drawn) of \(visible.count) layers drawn, the rest from \(runs.count) cached pictures")
                return
            }

            // Render each layer
            for (index, layer) in sortedLayers.enumerated() {
                do {
                    if Task.isCancelled {
                        throw OnionRenderError.cancelled
                    }
                    
                    if layer.isVisible {
                        try self.renderLayer(layer, in: cgContext, bounds: CGRect(origin: .zero, size: config.size), config: config)
                        statistics.visibleLayers += 1
                        statistics.filterApplications += layer.filters.count
                    } else {
                        statistics.skippedLayers += 1
                    }
                    
                    if reportsProgress {
                        let progress = 0.2 + (0.6 * Float(index + 1) / Float(sortedLayers.count))
                        Task {
                            await self.updateProgress(progress, operation: "Rendering layer \(index + 1) of \(sortedLayers.count)")
                        }
                    }
                    
                } catch {
                    print("⚠️ OnionRenderer: Failed to render layer \(layer.id): \(error)")
                    statistics.skippedLayers += 1
                }
            }
        }
        
        await report(0.8, "Converting to output format...")
        
        // Convert to data
        let imageData: Data
        if !encodeOutput {
            imageData = Data()
        } else {
            switch config.format {
            case .jpeg:
                guard let data = image.jpegData(compressionQuality: config.quality.compressionQuality) else {
                    throw OnionRenderError.imageConversionFailed
                }
                imageData = data

            case .png:
                guard let data = image.pngData() else {
                    throw OnionRenderError.imageConversionFailed
                }
                imageData = data

            case .heic:
                // HEIC conversion would require additional implementation
                guard let data = image.jpegData(compressionQuality: config.quality.compressionQuality) else {
                    throw OnionRenderError.imageConversionFailed
                }
                imageData = data
            }
        }

        await report(0.9, "Finalizing...")
        
        // Calculate memory usage estimate
        statistics.memoryUsage = Int64(renderSize.width * renderSize.height * 4) // 4 bytes per pixel
        
        let renderTime = Date().timeIntervalSince(startTime)
        
        await report(1.0, "Complete")
        
        print("🧅 OnionRenderer: Rendered scene '\(scene.name)' in \(String(format: "%.2f", renderTime))s")
        print("🧅 OnionRenderer: \(statistics.visibleLayers) visible layers, \(statistics.skippedLayers) skipped")
        print("🧅 OnionRenderer: Output size: \(renderSize), Memory: \(statistics.memoryUsage / 1024 / 1024)MB")
        
        return OnionRenderResult(
            image: image,
            data: imageData,
            config: config,
            renderTime: renderTime,
            statistics: statistics
        )
    }
    
    // MARK: - Layer Rendering
    
    private func renderLayer(_ layer: AnyOnionLayer, in context: CGContext, bounds: CGRect, config: OnionRenderConfig) throws {
        context.saveGState()
        defer { context.restoreGState() }
        
        try layer.render(in: context, bounds: bounds)
        
        // Apply filters if any
        if !layer.filters.isEmpty {
            // Filter application would require additional Core Image integration
            // For now, we skip filter application in the renderer
        }
    }
    
    // MARK: - Progress Tracking
    
    @MainActor
    private func updateProgress(_ progress: Float, operation: String) {
        isRendering = progress < 1.0
        renderProgress = progress
        currentOperation = operation
    }
    
    // MARK: - Utility Functions
    
    /// Get recommended render size for target use case
    public static func recommendedSize(for useCase: RenderUseCase, baseSize: CGSize) -> CGSize {
        let scale = useCase.recommendedScale
        return CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
    }
    
    /// Get memory estimate for rendering configuration
    public static func estimateMemoryUsage(config: OnionRenderConfig) -> Int64 {
        let renderSize = config.renderSize
        return Int64(renderSize.width * renderSize.height * 4) // 4 bytes per pixel (RGBA)
    }
    
    /// Check if device can handle rendering configuration
    public static func canRender(config: OnionRenderConfig) -> Bool {
        let estimatedMemory = estimateMemoryUsage(config: config)
        let availableMemory = ProcessInfo.processInfo.physicalMemory / 4 // Use 25% of device memory as limit
        return estimatedMemory < Int64(availableMemory)
    }
}

// MARK: - Render Use Cases

public enum RenderUseCase: String, CaseIterable {
    case thumbnail = "thumbnail"
    case preview = "preview"
    case share = "share"
    case export = "export"
    case print = "print"
    
    public var displayName: String {
        switch self {
        case .thumbnail: return "Thumbnail"
        case .preview: return "Preview"
        case .share: return "Share"
        case .export: return "Export"
        case .print: return "Print"
        }
    }
    
    public var recommendedScale: CGFloat {
        switch self {
        case .thumbnail: return 0.25
        case .preview: return 0.5
        case .share: return 1.0
        case .export: return 2.0
        case .print: return 3.0
        }
    }
    
    public var recommendedQuality: OnionRenderConfig.RenderQuality {
        switch self {
        case .thumbnail, .preview: return .preview
        case .share: return .standard
        case .export: return .high
        case .print: return .print
        }
    }
    
    public var recommendedFormat: OnionRenderConfig.RenderFormat {
        switch self {
        case .thumbnail, .preview, .share: return .jpeg
        case .export, .print: return .png
        }
    }
}

// MARK: - Environment Integration

private struct OnionRendererKey: EnvironmentKey {
    static let defaultValue = OnionRenderer.shared
}

extension EnvironmentValues {
    public var onionRenderer: OnionRenderer {
        get { self[OnionRendererKey.self] }
        set { self[OnionRendererKey.self] = newValue }
    }
}