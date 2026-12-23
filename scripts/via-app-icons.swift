import AppKit

/// The same two folded strokes for Finder, the Dock and the settings tiles.
@main
enum ViaIconRenderer {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        for icon in ViaAppIcon.options {
            guard let tint = icon.tint else { continue }
            let picture = try png(tint, pixels: 512)
            try picture.write(to: output.appendingPathComponent("\(icon.id).png"))
            guard icon.id == ViaAppIcon.defaultID else { continue }
            try png(tint, pixels: 512, surface: .mark).write(to: output.appendingPathComponent("via-mark.png"))
            try png(tint, pixels: 256, surface: .mono).write(to: output.appendingPathComponent("via-mark-mono.png"))
            for points in [16, 32, 128, 256, 512] {
                for scale in 1...2 {
                    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                    let data = try png(tint, pixels: points * scale)
                    try data.write(to: output.appendingPathComponent("AppIcon.iconset/\(name)"))
                }
            }
        }
    }

    private enum Surface { case tile, mark, mono }

    private static func png(_ tint: UInt32, pixels: Int, surface: Surface = .tile) throws -> Data {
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
        let ink = NSColor(srgbRed: CGFloat(tint >> 16) / 255, green: CGFloat(tint >> 8 & 255) / 255,
                          blue: CGFloat(tint & 255) / 255, alpha: 1)
        let light = surface == .mark || ink.brightnessComponent > 0.94
        func mix(_ fraction: CGFloat, _ other: NSColor) -> NSColor { ink.blended(withFraction: fraction, of: other) ?? ink }
        func paint(_ shape: NSBezierPath, _ colors: [NSColor], angle: CGFloat, shadow: CGFloat) {
            if surface == .mono {
                NSColor.black.setFill()
                shape.fill()
                return
            }
            cg.saveGState()
            if surface == .tile {
                cg.setShadow(offset: CGSize(width: 0, height: -scale * shadow * 0.55),
                             blur: scale * shadow, color: NSColor.black.withAlphaComponent(0.27).cgColor)
            }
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
        if surface == .tile {
            let tile = NSBezierPath(roundedRect: NSRect(x: 6.25, y: 6.25, width: 51.5, height: 51.5), xRadius: 11.5, yRadius: 11.5)
            paint(tile, [mix(0.36, .white), ink, mix(light ? 0.09 : 0.5, .black)], angle: -65, shadow: 1.8)
        } else {
            cg.translateBy(x: 32, y: 32)
            cg.scaleBy(x: 1.55, y: 1.55)
            cg.translateBy(x: -32, y: -32)
        }

        let back = NSBezierPath()
        back.move(to: NSPoint(x: 15.5, y: 40))
        back.curve(to: NSPoint(x: 25, y: 44.5), controlPoint1: NSPoint(x: 12.6, y: 46.6), controlPoint2: NSPoint(x: 22, y: 51.1))
        back.line(to: NSPoint(x: 37.2, y: 20.5))
        back.curve(to: NSPoint(x: 26.8, y: 18.6), controlPoint1: NSPoint(x: 37.3, y: 14.8), controlPoint2: NSPoint(x: 29, y: 14.2))
        back.close()
        let blue = NSColor(srgbRed: 0.0, green: 0.40, blue: 0.70, alpha: 1)
        let cyan = NSColor(srgbRed: 0.08, green: 0.74, blue: 0.90, alpha: 1)
        let rear = light ? [blue, blue, cyan] : [mix(0.14, .white), mix(0.55, .white), .white]
        paint(back, rear, angle: 112, shadow: 1.5)

        let front = NSBezierPath()
        front.move(to: NSPoint(x: 26.8, y: 18.6))
        front.curve(to: NSPoint(x: 37.2, y: 18.6), controlPoint1: NSPoint(x: 28.9, y: 14.1), controlPoint2: NSPoint(x: 35.1, y: 14.1))
        front.line(to: NSPoint(x: 48.5, y: 40))
        front.curve(to: NSPoint(x: 39, y: 44.5), controlPoint1: NSPoint(x: 51.4, y: 46.6), controlPoint2: NSPoint(x: 42, y: 51.1))
        // The inside edge turns under the left stroke at the base of the V.
        front.line(to: NSPoint(x: 28.6, y: 23))
        front.curve(to: NSPoint(x: 26.8, y: 18.6), controlPoint1: NSPoint(x: 27.8, y: 21.4), controlPoint2: NSPoint(x: 27.4, y: 20.2))
        front.close()
        let face = light ? [blue, NSColor(srgbRed: 0.02, green: 0.54, blue: 0.97, alpha: 1), cyan] : [mix(0.72, .white), .white, .white]
        paint(front, face, angle: 66, shadow: 1.2)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return png
    }
}
