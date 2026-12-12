import AppKit

// Orbit icon in the default Glacier palette.
for platform in ["Mac", "Phone"] {
    let mac = platform == "Mac"
    let root = URL(fileURLWithPath: "\(platform)/Assets.xcassets/AppIcon.appiconset")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var icons = [[String: String]]()
    for size in mac ? [16,32,128,256,512] : [1024] {
        for scale in mac ? [1,2] : [1] {
            let width = size * scale
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            let ctx = NSGraphicsContext.current!.cgContext
            let factor = CGFloat(width) / 1024
            ctx.scaleBy(x: factor, y: factor)
            if mac {
                ctx.translateBy(x: 100, y: 100)
                ctx.scaleBy(x: 0.805, y: 0.805)
                ctx.setShadow(offset: CGSize(width: 0, height: -12 * factor), blur: 24 * factor)
            }
            NSColor(srgbRed: 0.039, green: 0.067, blue: 0.133, alpha: 1).setFill()
            let radius: CGFloat = mac ? 224 : 0
            NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024),
                xRadius: radius, yRadius: radius).fill()
            NSColor(srgbRed: 0.57, green: 0.78, blue: 1.0, alpha: 1).setFill()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            for tick in 0..<56 {
                let angle = Double(tick) * 2 * Double.pi / 56
                let radius = 396.0
                let depth = 38 + 62 * abs(sin(4 * angle) * cos(7 * angle))
                let line = NSBezierPath()
                line.lineCapStyle = .round
                line.lineWidth = 19
                line.move(to: CGPoint(x: 512 + cos(angle) * radius, y: 512 + sin(angle) * radius))
                line.line(to: CGPoint(x: 512 + cos(angle) * (radius-depth), y: 512 + sin(angle) * (radius-depth)))
                NSColor(srgbRed: 0.57, green: 0.78, blue: 1, alpha: 0.82).setStroke()
                line.stroke()
            }
            for (i, h) in [110, 273, 174, 335, 110].enumerated() {
                NSBezierPath(roundedRect: CGRect(x: 284 + i*100, y: 512-h/2, width: 56, height: h),
                    xRadius: 28, yRadius: 28).fill()
            }
            NSGraphicsContext.current = nil
            let name = "Icon-\(width).png"
            try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
            var entry = ["idiom": mac ? "mac" : "universal", "size": "\(size)x\(size)", "filename": name]
            if mac { entry["scale"] = "\(scale)x" } else { entry["platform"] = "ios" }
            icons.append(entry)
        }
    }
    let info = ["author": "xcode", "version": 1] as [String: Any]
    try JSONSerialization.data(withJSONObject: ["images": icons, "info": info], options: [.prettyPrinted,.sortedKeys])
        .write(to: root.appendingPathComponent("Contents.json"))
    try JSONSerialization.data(withJSONObject: ["info": info]).write(to: root.deletingLastPathComponent().appendingPathComponent("Contents.json"))
}
