import ImageIO
import SwiftUI
import UIKit

/// Miniature già decodificate, così la griglia scorre senza lavoro sul thread principale.
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    private let cache = NSCache<NSString, UIImage>()

    private init() { cache.totalCostLimit = 160 * 1024 * 1024 }

    private func key(_ id: UUID, _ pixels: Int) -> NSString { "\(id.uuidString)-\(pixels)" as NSString }

    static let gridPixels = 600

    func cached(_ id: UUID, pixels: Int = gridPixels) -> UIImage? { cache.object(forKey: key(id, pixels)) }

    func thumbnail(_ id: UUID, pixels: Int = gridPixels) async -> UIImage? {
        if let hit = cached(id, pixels: pixels) { return hit }
        let image = await Task.detached(priority: .userInitiated) {
            Self.decode(Folders.front(id), maxPixels: pixels).map { UIImage(cgImage: $0) }
        }.value
        if let image {
            cache.setObject(image, forKey: key(id, pixels), cost: Int(image.size.width * image.size.height) * 4)
        }
        return image
    }

    func forget(_ id: UUID) { cache.removeObject(forKey: key(id, Self.gridPixels)) }

    static func decode(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Copertina quadrata di un disco.
struct CoverImage: View {
    let record: Record
    @State private var image: UIImage?

    init(record: Record) {
        self.record = record
        _image = State(initialValue: ImageStore.shared.cached(record.id))
    }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Rectangle().fill(.quaternary)
                        .overlay {
                            if !record.hasFront {
                                Text(record.title)
                                    .font(.caption.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                    .padding(8)
                            }
                        }
                }
            }
            .clipped()
            .task(id: record.hasFront) {
                guard image == nil, record.hasFront else { return }
                image = await ImageStore.shared.thumbnail(record.id)
            }
            .accessibilityHidden(true)
    }
}
