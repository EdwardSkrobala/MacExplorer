#!/bin/bash
# Rebuilds the made-up folder that the README screenshots show. It is outside the home folder, so
# no user name or personal file can appear in them. Only this one path is ever removed.
set -euo pipefail

DEMO="/private/tmp/MacExplorer Demo"
rm -rf "/private/tmp/MacExplorer Demo"
mkdir -p "$DEMO/Design" "$DEMO/Invoices 2026" "$DEMO/Photos" "$DEMO/website/.git" "$DEMO/website/src" "$DEMO/infra"

# Flat landscape pictures, drawn here so that the repository ships no one else's artwork.
swift - "$DEMO" <<'SWIFT'
import AppKit
let root = URL(filePath: CommandLine.arguments[1])
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func picture(_ path: String, _ palette: [Int], _ shift: CGFloat) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1000, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: color(palette[1]), ending: color(palette[0]))!
        .draw(in: NSRect(x: 0, y: 0, width: 1600, height: 1000), angle: 90)
    color(0xfff1c9).setFill()
    NSBezierPath(ovalIn: NSRect(x: 980 - shift, y: 560, width: 190, height: 190)).fill()
    for (index, hex) in palette[2...].enumerated() {
        let base = 520 - CGFloat(index) * 150
        let hill = NSBezierPath()
        hill.move(to: NSPoint(x: 0, y: 0))
        hill.line(to: NSPoint(x: 0, y: base - 60))
        hill.curve(to: NSPoint(x: 800, y: base - 40), controlPoint1: NSPoint(x: 250 + shift, y: base + 190),
                   controlPoint2: NSPoint(x: 520, y: base - 130))
        hill.curve(to: NSPoint(x: 1600, y: base - 20), controlPoint1: NSPoint(x: 1100 - shift, y: base + 150),
                   controlPoint2: NSPoint(x: 1350, y: base - 100))
        hill.line(to: NSPoint(x: 1600, y: 0))
        hill.fill(with: color(hex))
    }
    let type: NSBitmapImageRep.FileType = path.hasSuffix(".png") ? .png : .jpeg
    try! rep.representation(using: type, properties: [:])!.write(to: root.appending(path: path))
}
extension NSBezierPath {
    func fill(with color: NSColor) { color.setFill(); fill() }
}
picture("Sunset.jpg", [0x3b3a78, 0xf59e6c, 0x8a4f7d, 0x5b3566, 0x33234a], 0)
picture("Hero banner.png", [0x2f7fd1, 0xcdeafa, 0x5fae8c, 0x37856b, 0x1f5c4d], 180)
picture("Photos/IMG_0421.jpg", [0x2568b0, 0xbfe3f5, 0x7fb0c9, 0x3f7f9f, 0x21506b], 60)
picture("Photos/IMG_0422.jpg", [0x5a4a9c, 0xf7b7a3, 0xc9708a, 0x8d4a75, 0x4d2d58], 240)
picture("Photos/IMG_0423.jpg", [0x4c9bd9, 0xe9f6d8, 0x9cc46a, 0x5f9447, 0x35612f], 120)
picture("Photos/IMG_0424.jpg", [0xe2763f, 0xfbe0a6, 0xd59a4e, 0xa7652f, 0x6b3b22], 330)
picture("Design/Moodboard.png", [0x1d2b53, 0x7e8ad1, 0x5560a8, 0x3b447d, 0x252c55], 90)
SWIFT

cd "$DEMO"
printf '# Demo project\n\nA made-up folder for screenshots.\n' > README.md
printf '# Roadmap\n\n- Ship the new landing page\n- Review the invoices\n' > Roadmap.md
printf 'Meeting notes\n\n1. Colours for the banner\n2. Photo selection\n' > "Meeting notes.txt"
cupsfilter "Meeting notes.txt" > Report.pdf 2>/dev/null
zip -q Assets.zip README.md Roadmap.md "Hero banner.png"
cp Report.pdf "Invoices 2026/Invoice 001.pdf"
cp Report.pdf "Invoices 2026/Invoice 002.pdf"
printf 'item,amount\nhosting,12\ndomain,9\n' > "Invoices 2026/Summary.csv"
cp Roadmap.md "Design/Style guide.md"
printf '{ "name": "website", "private": true }\n' > website/package.json
printf '<!doctype html>\n<title>Demo</title>\n' > website/src/index.html
printf 'terraform {\n  required_version = ">= 1.5"\n}\n' > infra/main.tf

# Finder colour tags: "Name\ncolour number".
tag() {
    local plist="<plist version=\"1.0\"><array><string>$2
$3</string></array></plist>"
    xattr -wx com.apple.metadata:_kMDItemUserTags \
        "$(printf '%s' "$plist" | plutil -convert binary1 -o - - | xxd -p | tr -d '\n')" "$1"
}
tag Design Purple 3
tag "Invoices 2026" Orange 7
tag Roadmap.md Green 2
tag Report.pdf Red 6
tag Sunset.jpg Blue 4

# Fixed dates; folders last, since writing into one changes its date.
touch -t 202611020915 README.md
touch -t 202612181442 Roadmap.md
touch -t 202612221030 "Meeting notes.txt"
touch -t 202612151705 Report.pdf
touch -t 202612090820 Assets.zip
touch -t 202612201912 Sunset.jpg
touch -t 202612211100 "Hero banner.png"
touch -t 202610120930 Photos/IMG_0421.jpg
touch -t 202610120934 Photos/IMG_0422.jpg
touch -t 202610121502 Photos/IMG_0423.jpg
touch -t 202610131848 Photos/IMG_0424.jpg
find Design "Invoices 2026" website infra -type f -exec touch -t 202612141200 {} +
touch -t 202612121015 Design
touch -t 202612031640 "Invoices 2026"
touch -t 202610131850 Photos
touch -t 202612231720 website
touch -t 202611270955 infra
