import SwiftUI
import CoreImage.CIFilterBuiltins

/// QR code rendered via lightweight CPU CoreImage context so opening the modal
/// never stalls `@MainActor` compiling Metal shaders.
struct QRCodeView: View {
    let text: String

    private static let context = CIContext(options: [.useSoftwareRenderer: true])
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    var body: some View {
        Group {
            if let image = Self.image(for: text) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .background(Theme.qrPaper, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                    .accessibilityLabel("订阅链接二维码")
            } else {
                Theme.fill
            }
        }
    }

    static func image(for text: String) -> NSImage? {
        let key = text as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = context.createCGImage(output, from: output.extent) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
        cache.setObject(image, forKey: key)
        return image
    }

    /// Render at integral pixels per QR module, including a quiet zone. Avoid
    /// NSImage drawing APIs that inherit the main display's backing scale.
    static func exportImage(for text: String) -> NSImage? {
        let size = 480
        guard let source = image(for: text)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let bitmap = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let scale = size / (max(source.width, source.height) + 8)
        guard scale > 0 else { return nil }
        let edge = scale * source.width
        let offset = (size - edge) / 2
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: size, height: size))
        bitmap.interpolationQuality = .none
        bitmap.setShouldAntialias(false)
        bitmap.draw(source, in: CGRect(x: offset, y: offset, width: edge, height: edge))
        guard let result = bitmap.makeImage() else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: size, height: size))
    }
}
