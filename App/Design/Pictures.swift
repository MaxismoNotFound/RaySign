import ImageIO
import SwiftUI

/// A picture at the size it shows, and a tiny copy for the glow behind the screen.
final class Picture: Sendable {
    let image: Image
    let glow: Image
    fileprivate let cost: Int

    fileprivate init(_ picture: CGImage, scale: CGFloat) {
        image = Image(decorative: picture, scale: scale)
        glow = UIImage(cgImage: picture).preparingThumbnail(of: CGSize(width: 40, height: 40)).map(Image.init(uiImage:)) ?? image
        cost = picture.bytesPerRow * picture.height
    }
}

/// Loads pictures and keeps them for the next time they show. AsyncImage does neither: it decodes every
/// screenshot at full size, and again whenever its row comes back.
enum Pictures {
    // NSCache may be used from any thread.
    nonisolated(unsafe) private static let kept: NSCache<NSString, Picture> = {
        let cache = NSCache<NSString, Picture>()
        cache.totalCostLimit = 120 << 20
        return cache
    }()

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 200 << 20, directory: .cachesDirectory.appending(path: "Pictures"))
        return URLSession(configuration: configuration)
    }()

    /// The picture if it is already in memory. `box` is the space it has to fill, in points.
    static func ready(_ url: URL, box: CGSize, scale: CGFloat) -> Picture? { kept.object(forKey: key(url, box, scale)) }

    /// The icon at any size that was loaded, to show until the right one is ready.
    static func icon(_ url: URL) -> Picture? { kept.object(forKey: url.absoluteString as NSString) }

    /// Nil when the picture can't be loaded, or isn't needed any more.
    nonisolated static func load(_ url: URL, box: CGSize, scale: CGFloat) async -> Picture? {
        guard let data = url.isFileURL ? try? Data(contentsOf: url) : try? await session.data(from: url).0,
              !Task.isCancelled, let picture = decode(data, box: box, scale: scale) else { return nil }
        kept.setObject(picture, forKey: key(url, box, scale), cost: picture.cost)
        // Only icons show at several sizes, and larger pictures would fill the cache twice.
        if picture.cost < 1 << 20 { kept.setObject(picture, forKey: url.absoluteString as NSString, cost: picture.cost) }
        return picture
    }

    private static func key(_ url: URL, _ box: CGSize, _ scale: CGFloat) -> NSString {
        "\(url.absoluteString) \(box.width)x\(box.height)@\(scale)" as NSString
    }

    private static func decode(_ data: Data, box: CGSize, scale: CGFloat) -> Picture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        let share = min(1, max(box.width * scale / width, box.height * scale / height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(1, (max(width, height) * share).rounded(.up))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { Picture($0, scale: scale) }
    }
}
