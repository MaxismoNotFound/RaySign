import ImageIO
import SwiftUI

/// A picture at the size it shows, and a tiny copy for the glow behind the screen.
final class Picture: Sendable {
    let image: Image
    let glow: UIImage
    fileprivate let cost: Int

    fileprivate init(_ picture: CGImage, scale: CGFloat) {
        image = Image(decorative: picture, scale: scale)
        let whole = UIImage(cgImage: picture)
        glow = whole.preparingThumbnail(of: CGSize(width: 40, height: 40)) ?? whole
        cost = picture.bytesPerRow * picture.height
    }
}

/// Loads pictures and keeps them for the next time they show. AsyncImage does neither: it decodes every
/// screenshot at full size, and again whenever its row comes back.
enum Pictures {
    // NSCache may be used from any thread. The ten cards on Home can need 150 MB, and must not push out the icons.
    nonisolated(unsafe) private static let large = cache(200)
    nonisolated(unsafe) private static let small = cache(40)
    /// A few KB each, so they stay when their pictures have to go.
    nonisolated(unsafe) private static let glows = NSCache<NSString, UIImage>()

    private static func cache(_ megabytes: Int) -> NSCache<NSString, Picture> {
        let cache = NSCache<NSString, Picture>()
        cache.totalCostLimit = megabytes << 20
        return cache
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 200 << 20, directory: .cachesDirectory.appending(path: "Pictures"))
        return URLSession(configuration: configuration)
    }()

    /// The picture if it is already in memory. `box` is the space it has to fill, in points.
    static func ready(_ url: URL, box: CGSize, scale: CGFloat) -> Picture? {
        let name = key(url, box, scale)
        return small.object(forKey: name) ?? large.object(forKey: name)
    }

    /// The icon at any size that was loaded, to show until the right one is ready.
    static func icon(_ url: URL) -> Picture? { small.object(forKey: url.absoluteString as NSString) }

    static func glow(_ url: URL) -> UIImage? { glows.object(forKey: url.absoluteString as NSString) }

    /// Nil when the picture can't be loaded, or isn't needed any more.
    nonisolated static func load(_ url: URL, box: CGSize, scale: CGFloat) async -> Picture? {
        // Many servers, such as GitHub, let a picture count for five minutes, and asking them again can take a second.
        // So a saved one shows right away, and a newer one replaces it for the next time.
        if !url.isFileURL, let saved = try? await session.data(for: URLRequest(url: url, cachePolicy: .returnCacheDataDontLoad)).0,
           !Task.isCancelled, let picture = decode(saved, box: box, scale: scale) {
            Task(priority: .background) { _ = try? await session.data(from: url) }
            return keep(picture, url, box, scale)
        }
        guard !Task.isCancelled, let data = url.isFileURL ? try? Data(contentsOf: url) : try? await session.data(from: url).0,
              !Task.isCancelled, let picture = decode(data, box: box, scale: scale) else { return nil }
        return keep(picture, url, box, scale)
    }

    private static func keep(_ picture: Picture, _ url: URL, _ box: CGSize, _ scale: CGFloat) -> Picture {
        let isSmall = picture.cost < 1 << 20
        (isSmall ? small : large).setObject(picture, forKey: key(url, box, scale), cost: picture.cost)
        // Only icons show at several sizes, and larger pictures would fill the cache twice.
        if isSmall { small.setObject(picture, forKey: url.absoluteString as NSString, cost: picture.cost) }
        glows.setObject(picture.glow, forKey: url.absoluteString as NSString)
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
