import AppKit
import Foundation

let fm = FileManager.default
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "")

guard !outputDirectory.path.isEmpty else {
    fputs("usage: swift generate_dev_icon.swift /path/to/AppIconDev.appiconset\n", stderr)
    exit(1)
}

try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

struct IconSpec {
    let points: Int
    let scale: Int

    var pixels: Int { points * scale }
    var filename: String { "icon_\(points)x\(points)@\(scale)x.png" }
}

let specs: [IconSpec] = [
    .init(points: 16, scale: 1),
    .init(points: 16, scale: 2),
    .init(points: 32, scale: 1),
    .init(points: 32, scale: 2),
    .init(points: 128, scale: 1),
    .init(points: 128, scale: 2),
    .init(points: 256, scale: 1),
    .init(points: 256, scale: 2),
    .init(points: 512, scale: 1),
    .init(points: 512, scale: 2),
]

let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let cornerRadius = size * 0.225

    NSColor(calibratedRed: 0.94, green: 0.96, blue: 0.99, alpha: 1).setFill()
    NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()

    let background = NSGradient(colors: [
        NSColor(calibratedRed: 0.10, green: 0.46, blue: 0.86, alpha: 1),
        NSColor(calibratedRed: 0.11, green: 0.71, blue: 0.76, alpha: 1)
    ])!
    background.draw(in: rect.insetBy(dx: size * 0.04, dy: size * 0.04), angle: 90)

    let innerRect = rect.insetBy(dx: size * 0.08, dy: size * 0.08)
    NSColor.white.withAlphaComponent(0.16).setStroke()
    let strokePath = NSBezierPath(roundedRect: innerRect, xRadius: cornerRadius * 0.8, yRadius: cornerRadius * 0.8)
    strokePath.lineWidth = max(2, size * 0.012)
    strokePath.stroke()

    let glyph = NSString(string: "解")
    let glyphFontSize = size * 0.50
    let glyphAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: glyphFontSize, weight: .bold),
        .foregroundColor: NSColor.white,
        .paragraphStyle: paragraph
    ]
    let glyphSize = glyph.size(withAttributes: glyphAttributes)
    let glyphRect = NSRect(
        x: (size - glyphSize.width) / 2,
        y: size * 0.30,
        width: glyphSize.width,
        height: glyphSize.height
    )
    glyph.draw(in: glyphRect, withAttributes: glyphAttributes)

    let badgeWidth = size * 0.44
    let badgeHeight = size * 0.20
    let badgeRect = NSRect(
        x: size - badgeWidth - size * 0.08,
        y: size * 0.08,
        width: badgeWidth,
        height: badgeHeight
    )
    NSColor(calibratedRed: 0.97, green: 0.38, blue: 0.18, alpha: 1).setFill()
    NSBezierPath(roundedRect: badgeRect, xRadius: badgeHeight * 0.46, yRadius: badgeHeight * 0.46).fill()

    let badgeText = NSString(string: "DEV")
    let badgeFontSize = max(7, size * 0.10)
    let badgeAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: badgeFontSize, weight: .bold),
        .foregroundColor: NSColor.white,
        .paragraphStyle: paragraph
    ]
    let badgeTextSize = badgeText.size(withAttributes: badgeAttributes)
    let badgeTextRect = NSRect(
        x: badgeRect.midX - badgeTextSize.width / 2,
        y: badgeRect.midY - badgeTextSize.height / 2 + size * 0.008,
        width: badgeTextSize.width,
        height: badgeTextSize.height
    )
    badgeText.draw(in: badgeTextRect, withAttributes: badgeAttributes)

    image.unlockFocus()
    return image
}

for spec in specs {
    let image = drawIcon(size: CGFloat(spec.pixels))
    guard
        let tiff = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiff),
        let png = bitmap.representation(using: .png, properties: [:])
    else {
        fputs("failed to encode \(spec.filename)\n", stderr)
        exit(1)
    }

    try png.write(to: outputDirectory.appendingPathComponent(spec.filename))
}
