import AppKit

/// Draws the text for the small displays next to the ExpressKeys.
enum KeyLabel {
    static let width = 64
    static let height = 32

    /// Brightness values, row by row from the top left.
    static func render(_ text: String, rotated: Bool) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            if rotated {
                context.translateBy(x: CGFloat(width), y: CGFloat(height))
                context.scaleBy(x: -1, y: -1)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            // Shrink long labels until they fit.
            var size: CGFloat = 16
            var string = NSAttributedString()
            repeat {
                string = NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: .medium),
                    .foregroundColor: NSColor.white, .paragraphStyle: style,
                ])
                size -= 1
            } while size >= 8 && (string.size().width > CGFloat(width - 2) || string.size().height > CGFloat(height))
            let textHeight = string.size().height
            string.draw(in: CGRect(x: 0, y: (CGFloat(height) - textHeight) / 2,
                                   width: CGFloat(width), height: textHeight))
            NSGraphicsContext.restoreGraphicsState()
        }
        return pixels
    }
}
