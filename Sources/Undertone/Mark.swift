import AppKit

/// Undertone's mark: the island, a capsule, with the voice cut out of it as bars. At rest three bars; while it records, the
/// island grows wider to five, as the island on the screen does.
///
/// Drawn on a grid of whole points, so at 1x and 2x every edge falls on a pixel: the menu bar's island is 20 by 12, its bars
/// 2 wide and 2 apart, as tall as 4, 6 or 8, so each sits centred on whole pixels.
enum Mark {
    struct Shape {
        let width: CGFloat
        let height: CGFloat
        let bars: [CGFloat]
        static let bar: CGFloat = 2
        static let gap: CGFloat = 2
    }

    static let rest = Shape(width: 20, height: 12, bars: [4, 8, 4])
    static let recording = Shape(width: 28, height: 12, bars: [4, 6, 8, 6, 4])

    /// The island with the bars cut out of it, in `rect`, scaled from the grid of `shape`.
    static func path(_ shape: Shape, in rect: CGRect) -> CGPath {
        let unit = rect.height / shape.height
        let path = CGMutablePath()
        path.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
        let barsWidth = CGFloat(shape.bars.count) * Shape.bar + CGFloat(shape.bars.count - 1) * Shape.gap
        var x = rect.minX + (shape.width - barsWidth) / 2 * unit
        for height in shape.bars {
            let bar = CGRect(
                x: x, y: rect.midY - height / 2 * unit, width: Shape.bar * unit, height: height * unit
            )
            path.addRoundedRect(in: bar, cornerWidth: bar.width / 2, cornerHeight: bar.width / 2)
            x += (Shape.bar + Shape.gap) * unit
        }
        return path
    }

    /// For the menu bar: a template image, so macOS tints it for a light or dark bar.
    static func menuBarImage(recording: Bool) -> NSImage {
        let shape = recording ? Self.recording : rest
        let image = NSImage(size: CGSize(width: shape.width, height: shape.height), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path(shape, in: rect))
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = recording ? "Undertone, recording" : "Undertone"
        return image
    }

    /// The app's icon, `pixels` across: on Apple's grid, a light rounded square with the black island across its middle,
    /// as the island hangs dark over whatever is on the screen.
    static func icon(pixels: Int) -> CGImage? {
        let side = CGFloat(pixels)
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let scale = side / 1024
        // Apple's macOS icon grid: an 824 square, 100 in from each side, its corners 185.4 round.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824).applying(CGAffineTransform(scaleX: scale, y: scale))
        let tilePath = CGPath(roundedRect: tile, cornerWidth: 185.4 * scale, cornerHeight: 185.4 * scale, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 20 * scale, color: CGColor(gray: 0, alpha: 0.3))
        context.addPath(tilePath)
        context.setFillColor(CGColor(srgbRed: 0.94, green: 0.935, blue: 0.92, alpha: 1))
        context.fillPath()
        context.restoreGState()
        // The island, 28 grid points to a unit of the menu bar's: 560 across, its bars 56 wide.
        let unit = 28 * scale
        let size = CGSize(width: rest.width * unit, height: rest.height * unit)
        let island = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        context.addPath(path(rest, in: island))
        context.setFillColor(CGColor(gray: 0.03, alpha: 1))
        context.fillPath(using: .evenOdd)
        return context.makeImage()
    }

    /// Writes an .iconset folder that `iconutil -c icns` turns into the app's icon.
    static func writeIconset(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                guard let image = icon(pixels: points * scale) else { continue }
                let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                try data?.write(to: folder.appendingPathComponent(name))
            }
        }
    }
}
