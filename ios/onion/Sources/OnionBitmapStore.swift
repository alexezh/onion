import UIKit

/// Decoded photos and their filtered copies, shared by onion layers.
/// Several layers can cut the same photo into strips or windows without decoding or filtering it again.
public final class OnionBitmapStore: @unchecked Sendable {
    public static let shared = OnionBitmapStore()

    private let images = NSCache<NSString, UIImage>()
    private let filtered = NSCache<NSString, UIImage>()

    private init() {
        images.countLimit = 32
        filtered.countLimit = 128
    }

    public func register(_ image: UIImage, id: String) {
        images.setObject(image, forKey: id as NSString)
    }

    /// - Returns: the id, or nil when the data is not an image
    @discardableResult
    public func register(data: Data, id: String) -> String? {
        if images.object(forKey: id as NSString) != nil { return id }
        guard let image = UIImage(data: data) else { return nil }
        images.setObject(image, forKey: id as NSString)
        return id
    }

    public func image(id: String) -> UIImage? {
        images.object(forKey: id as NSString)
    }

    public func filtered(id: String, key: String) -> UIImage? {
        filtered.object(forKey: "\(id)|\(key)" as NSString)
    }

    public func storeFiltered(_ image: UIImage, id: String, key: String) {
        filtered.setObject(image, forKey: "\(id)|\(key)" as NSString)
    }
}
