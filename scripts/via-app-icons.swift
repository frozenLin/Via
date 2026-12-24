import AppKit

/// Use the original artwork for the Dock, Settings, Finder and the transparent Via mark.
@main
enum ViaIconRenderer {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        for icon in ViaAppIcon.all {
            let file = output.appendingPathComponent("\(icon.id).png")
            switch icon.artwork {
            case .automatic: continue
            case .tint(let tint):
                try png(512) { classic(tint, in: $0) }.write(to: file)
            case .image:
                let source = URL(fileURLWithPath: "brand/via-icons/\(icon.id).png")
                let data = try Data(contentsOf: source)
                guard let image = NSBitmapImageRep(data: data)?.cgImage, image.width == 1024, image.height == 1024 else {
                    throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: source.path])
                }
                func scaled(_ size: Int) throws -> Data {
                    if size == 1024 { return data }
                    return try png(size) { $0.draw(image, in: canvas) }
                }
                try scaled(512).write(to: file)
                guard icon.id == ViaAppIcon.defaultID else { continue }
                try mark(image).write(to: output.appendingPathComponent("via-mark.png"))
                try mark(nil).write(to: output.appendingPathComponent("via-mark-mono.png"))
                for points in [16, 32, 128, 256, 512] {
                    for scale in 1...2 {
                        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                        try scaled(points * scale).write(to: output.appendingPathComponent("AppIcon.iconset/\(name)"))
                    }
                }
            }
        }
    }

    private static let canvas = CGRect(x: 0, y: 0, width: 64, height: 64)

    private static func png(_ pixels: Int, draw: (CGContext) -> Void) throws -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let cg = context.cgContext
        let scale = CGFloat(pixels) / 64
        cg.scaleBy(x: scale, y: scale)
        cg.interpolationQuality = .high
        draw(cg)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    private static func strokes() -> (NSBezierPath, NSBezierPath) {
        let back = NSBezierPath()
        back.move(to: NSPoint(x: 15.5, y: 40))
        back.curve(to: NSPoint(x: 25, y: 44.5), controlPoint1: NSPoint(x: 12.6, y: 46.6), controlPoint2: NSPoint(x: 22, y: 51.1))
        back.line(to: NSPoint(x: 37.2, y: 20.5))
        back.curve(to: NSPoint(x: 26.8, y: 18.6), controlPoint1: NSPoint(x: 37.3, y: 14.8), controlPoint2: NSPoint(x: 29, y: 14.2))
        back.close()

        let front = NSBezierPath()
        front.move(to: NSPoint(x: 26.8, y: 18.6))
        front.curve(to: NSPoint(x: 37.2, y: 18.6), controlPoint1: NSPoint(x: 28.9, y: 14.1), controlPoint2: NSPoint(x: 35.1, y: 14.1))
        front.line(to: NSPoint(x: 48.5, y: 40))
        front.curve(to: NSPoint(x: 39, y: 44.5), controlPoint1: NSPoint(x: 51.4, y: 46.6), controlPoint2: NSPoint(x: 42, y: 51.1))
        // The inside edge turns under the left stroke at the base of the V.
        front.line(to: NSPoint(x: 28.6, y: 23))
        front.curve(to: NSPoint(x: 26.8, y: 18.6), controlPoint1: NSPoint(x: 27.8, y: 21.4), controlPoint2: NSPoint(x: 27.4, y: 20.2))
        front.close()
        return (back, front)
    }

    private static func mark(_ image: CGImage?) throws -> Data {
        try png(image == nil ? 256 : 512) { cg in
            cg.translateBy(x: 32, y: 32)
            cg.scaleBy(x: 1.55, y: 1.55)
            cg.translateBy(x: -32, y: -32)
            let (back, front) = strokes()
            for path in [back, front] {
                if let image {
                    cg.saveGState()
                    path.addClip()
                    cg.draw(image, in: canvas)
                    cg.restoreGState()
                } else {
                    NSColor.black.setFill()
                    path.fill()
                }
            }
        }
    }

    private static func classic(_ tint: UInt32, in cg: CGContext) {
        let scale = cg.ctm.a
        let ink = NSColor(srgbRed: CGFloat(tint >> 16) / 255, green: CGFloat(tint >> 8 & 255) / 255,
                          blue: CGFloat(tint & 255) / 255, alpha: 1)
        let light = ink.brightnessComponent > 0.94
        func mix(_ fraction: CGFloat, _ other: NSColor) -> NSColor { ink.blended(withFraction: fraction, of: other) ?? ink }
        func paint(_ shape: NSBezierPath, _ colors: [NSColor], angle: CGFloat, shadow: CGFloat) {
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -scale * shadow * 0.55),
                         blur: scale * shadow, color: NSColor.black.withAlphaComponent(0.27).cgColor)
            colors[1].setFill()
            shape.fill()
            cg.restoreGState()
            NSGradient(colors: colors)?.draw(in: shape, angle: angle)
            cg.saveGState()
            shape.addClip()
            shape.lineWidth = 0.55
            NSColor.white.withAlphaComponent(0.25).setStroke()
            shape.stroke()
            cg.restoreGState()
        }

        // 824/1024 of the canvas. All measurements below use a 64-point square, origin bottom left.
        let tile = NSBezierPath(roundedRect: canvas.insetBy(dx: 6.25, dy: 6.25), xRadius: 11.5, yRadius: 11.5)
        paint(tile, [mix(0.36, .white), ink, mix(light ? 0.09 : 0.5, .black)], angle: -65, shadow: 1.8)
        let (back, front) = strokes()
        let blue = NSColor(srgbRed: 0.0, green: 0.40, blue: 0.70, alpha: 1)
        let cyan = NSColor(srgbRed: 0.08, green: 0.74, blue: 0.90, alpha: 1)
        let rear = light ? [blue, blue, cyan] : [mix(0.14, .white), mix(0.55, .white), .white]
        paint(back, rear, angle: 112, shadow: 1.5)
        let face = light ? [blue, NSColor(srgbRed: 0.02, green: 0.54, blue: 0.97, alpha: 1), cyan] : [mix(0.72, .white), .white, .white]
        paint(front, face, angle: 66, shadow: 1.2)
    }
}
