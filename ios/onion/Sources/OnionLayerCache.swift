import UIKit

/// Keeps pictures of the layers that stay the same while a preview is dragged, so a frame only draws what moved.
///
/// Each frame, a layer whose content is the same as in the frame before is static. Consecutive static layers form a
/// run, drawn once into a transparent picture of the whole card and then copied. Drawing normal layers over each other is
/// the same in any grouping, so a run looks exactly as its layers drawn one by one. A layer that blends with what is under
/// it (multiply and the like) and a group are always drawn directly. Only previews use it (`OnionRenderer`).
public final class OnionLayerCache {
    public static let shared = OnionLayerCache()

    public enum Step {
        case direct(AnyOnionLayer)
        /// `image` is nil until the run is drawn once
        case run(key: String, layers: [AnyOnionLayer], image: UIImage?)
    }

    private struct SceneState {
        var keys: Set<String> = []
        var runs: [String: UIImage] = [:]
    }

    private let lock = NSLock()
    private var scenes: [String: SceneState] = [:]
    /// Most recent last; the editor's preview and a thumbnail or two
    private var order: [String] = []
    private static let scenesKept = 3

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    /// Which card at which size: runs of another one never fit
    public static func sceneKey(_ scene: OnionScene, config: OnionRenderConfig) -> String {
        "\(scene.name)|\(config.size.width)x\(config.size.height)@\(config.scale)|\(scene.layers.count)"
    }

    /// What the layer draws, without its id (each frame makes new layers) and without the photo bytes. Nil: never cached.
    public static func key(of layer: AnyOnionLayer) -> String? {
        var stripped = layer
        var photo = ""
        switch layer {
        case .group:
            return nil
        case .image(var image):
            if let blend = image.blendMode, blend != "normal" { return nil }
            if let data = image.imageData {
                // A shared bitmap is named by bitmapId; otherwise tell photos apart by their size and first bytes
                photo = "|\(data.count)-\(image.bitmapId ?? String(data.prefix(4096).hashValue))"
                image.imageData = nil
            }
            stripped = .image(image)
        case .text, .geometry, .svg:
            break
        }
        guard let json = try? encoder.encode(stripped),
              let object = try? JSONSerialization.jsonObject(with: json),
              let data = try? JSONSerialization.data(withJSONObject: withoutIds(object), options: [.sortedKeys])
        else { return nil }
        return String(decoding: data, as: UTF8.self) + photo
    }

    private static func withoutIds(_ object: Any) -> Any {
        if let dictionary = object as? [String: Any] {
            return dictionary.filter { $0.key != "id" }.mapValues(withoutIds)
        }
        if let array = object as? [Any] {
            return array.map(withoutIds)
        }
        return object
    }

    /// How to draw the visible layers, in order
    public func plan(_ layers: [AnyOnionLayer], sceneKey: String) -> (steps: [Step], keys: Set<String>) {
        let keyed = layers.map { ($0, Self.key(of: $0)) }
        let keys = Set(keyed.compactMap(\.1))
        lock.lock()
        let state = scenes[sceneKey] ?? SceneState()
        lock.unlock()

        var steps: [Step] = []
        var run: [(AnyOnionLayer, String)] = []
        func endRun() {
            guard !run.isEmpty else { return }
            let key = run.map(\.1).joined(separator: "\u{1}")
            steps.append(.run(key: key, layers: run.map(\.0), image: state.runs[key]))
            run = []
        }
        for (layer, key) in keyed {
            if let key, state.keys.contains(key) {
                run.append((layer, key))
            } else {
                endRun()
                steps.append(.direct(layer))
            }
        }
        endRun()
        return (steps, keys)
    }

    /// Remembers this frame: its layers, to know next time what stayed, and the runs it drew. Older runs go.
    public func finish(sceneKey: String, keys: Set<String>, runs: [String: UIImage]) {
        lock.lock()
        defer { lock.unlock() }
        scenes[sceneKey] = SceneState(keys: keys, runs: runs)
        order.removeAll { $0 == sceneKey }
        order.append(sceneKey)
        while order.count > Self.scenesKept {
            scenes.removeValue(forKey: order.removeFirst())
        }
    }
}
