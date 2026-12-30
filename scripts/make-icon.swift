// Draws the MacExplorer icon (spec §11) and writes it as an .iconset for iconutil.
// usage: swift scripts/make-icon.swift <out.iconset> [preview-1024.png]
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
guard let out = arguments.first else {
    print("usage: make-icon.swift <out.iconset> [preview-1024.png]")
    exit(2)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
    let channel = { (shift: Int) in CGFloat((hex >> shift) & 0xFF) / 255 }
    return CGColor(colorSpace: space, components: [channel(16), channel(8), channel(0), alpha])!
}

/// The icon at `pixels` square, drawn on Apple's 1024 grid.
func render(_ pixels: Int) -> Data {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(pixels) / 1024
    let body = CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let shape = CGPath(roundedRect: body, cornerWidth: 185 * scale, cornerHeight: 185 * scale, transform: nil)

    // Drop shadow. Its offset and blur are in pixels, so they are scaled by hand.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale, color: color(0, alpha: 0.3))
    context.addPath(shape)
    context.setFillColor(color(0x1E6FD9))
    context.fillPath()
    context.restoreGState()

    // Background: two halves, each shaded from top to bottom.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let halves = [(body.minX, 0x7FCEF9, 0x5DB6EE), (body.midX, 0x2A7DE4, 0x1261C8)]
    for (x, top, bottom) in halves {
        context.saveGState()
        context.clip(to: CGRect(x: x, y: body.minY, width: body.width / 2, height: body.height))
        let gradient = CGGradient(colorsSpace: space, colors: [color(top), color(bottom)] as CFArray, locations: nil)!
        context.drawLinearGradient(
            gradient, start: CGPoint(x: x, y: body.maxY), end: CGPoint(x: x, y: body.minY), options: []
        )
        context.restoreGState()
    }
    context.restoreGState()

    // The window: four panes, 46% of the body across, snapped to whole pixels so that
    // the gap survives at 16 and 32 px.
    let gap = max(1, (30 * scale).rounded())
    let pane = ((body.width * 0.46 - gap) / 2).rounded()
    let grid = 2 * pane + gap
    let origin = ((CGFloat(pixels) - grid) / 2).rounded()
    context.setFillColor(color(0xFFFFFF))
    for column in 0..<2 {
        for row in 0..<2 {
            let rect = CGRect(
                x: origin + CGFloat(column) * (pane + gap), y: origin + CGFloat(row) * (pane + gap),
                width: pane, height: pane
            )
            // The corner on the outside of the window is much rounder than the other three,
            // which gives the icon a silhouette of its own.
            let corners = [(0, 0), (1, 0), (1, 1), (0, 1)].map { x, y in
                (
                    point: CGPoint(x: x == 0 ? rect.minX : rect.maxX, y: y == 0 ? rect.minY : rect.maxY),
                    radius: (x == column && y == row ? 96 : 20) * scale
                )
            }
            context.move(to: CGPoint(x: rect.midX, y: rect.minY))
            for index in 1...4 {
                let corner = corners[index % 4]
                context.addArc(
                    tangent1End: corner.point, tangent2End: corners[(index + 1) % 4].point, radius: corner.radius
                )
            }
            context.closePath()
        }
    }
    context.fillPath()

    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    return bitmap.representation(using: .png, properties: [:])!
}

let iconset = URL(filePath: out, directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let suffix = factor == 2 ? "@2x" : ""
        let file = iconset.appending(path: "icon_\(points)x\(points)\(suffix).png")
        try render(points * factor).write(to: file)
    }
}
if arguments.count > 1 {
    try render(1024).write(to: URL(filePath: arguments[1]))
}
