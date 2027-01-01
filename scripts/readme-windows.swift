// usage: swift readme-windows.swift <pid> <out.png>
// One picture of all the windows of one process (window, open menu, Quick Look panel), each taken
// by its window id and laid out as on screen. Unlike a picture of a screen region, it cannot show
// another app, the desktop or a notification, whatever is on top at the time.
import AppKit

let arguments = CommandLine.arguments
let pid = pid_t(arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
// The list is front to back.
let windows: [(id: CGWindowID, frame: CGRect)] = list.reversed().compactMap { info in
    guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
          let frame = CGRect(dictionaryRepresentation: info[kCGWindowBounds as String] as! CFDictionary),
          frame.width > 100, frame.height > 100,
          info[kCGWindowAlpha as String] as? Double != 0
    else { return nil }
    return (info[kCGWindowNumber as String] as! CGWindowID, frame)
}
// A menu or panel that has closed must fail the run, not give a picture without it.
guard windows.count >= 2 else { fatalError("expected a second window, found \(windows.count)") }

let pictures: [(image: CGImage, frame: CGRect)] = windows.map { window in
    let file = FileManager.default.temporaryDirectory.appending(path: "readme-window-\(window.id).png")
    let capture = try! Process.run(
        URL(filePath: "/usr/sbin/screencapture"), arguments: ["-x", "-o", "-a", "-l", String(window.id), file.path]
    )
    capture.waitUntilExit()
    let image = NSBitmapImageRep(data: try! Data(contentsOf: file))!.cgImage!
    try? FileManager.default.removeItem(at: file)
    return (image, window.frame)
}
let union = windows.dropFirst().reduce(windows[0].frame) { $0.union($1.frame) }
let scale = CGFloat(pictures[0].image.width) / pictures[0].frame.width
let context = CGContext(
    data: nil, width: Int(union.width * scale), height: Int(union.height * scale), bitsPerComponent: 8,
    bytesPerRow: 0, space: pictures[0].image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!
for (index, picture) in pictures.enumerated() {
    if index > 0 {
        context.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 24 * scale,
                          color: CGColor(gray: 0, alpha: 0.35))
    }
    context.draw(picture.image, in: CGRect(
        x: (picture.frame.minX - union.minX) * scale, y: (union.maxY - picture.frame.maxY) * scale,
        width: picture.frame.width * scale, height: picture.frame.height * scale
    ))
}
try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(filePath: arguments[2]))
