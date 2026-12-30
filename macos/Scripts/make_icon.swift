// Generates an .iconset for BscPyLGTV by drawing the icon programmatically.
// Usage: swift Scripts/make_icon.swift <output.iconset>
import AppKit
import CoreGraphics
import Foundation

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func drawIcon(ctx: CGContext, size: CGFloat) {
    ctx.scaleBy(x: size / 1024, y: size / 1024)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let canvas = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    let background = CGPath(roundedRect: canvas, cornerWidth: 230, cornerHeight: 230,
                            transform: nil)

    // Background gradient
    ctx.addPath(background)
    ctx.clip()
    if let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [rgb(12, 16, 30), rgb(24, 34, 68), rgb(36, 26, 84)] as CFArray,
        locations: [0, 0.55, 1]
    ) {
        ctx.drawLinearGradient(gradient,
                               start: CGPoint(x: 0, y: 1024),
                               end: CGPoint(x: 1024, y: 0),
                               options: [])
    }

    // Soft glow in the upper left
    if let glow = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [rgb(90, 160, 255, 0.35), rgb(90, 160, 255, 0)] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 300, y: 780), startRadius: 0,
            endCenter: CGPoint(x: 300, y: 780), endRadius: 560,
            options: []
        )
    }

    // Inner rim light
    ctx.saveGState()
    ctx.addPath(background)
    ctx.setStrokeColor(rgb(255, 255, 255, 0.10))
    ctx.setLineWidth(8)
    ctx.strokePath()
    ctx.restoreGState()

    // TV bezel
    let bezel = CGRect(x: 128, y: 286, width: 768, height: 448)
    let bezelPath = CGPath(roundedRect: bezel, cornerWidth: 44, cornerHeight: 44,
                           transform: nil)
    ctx.addPath(bezelPath)
    ctx.setFillColor(rgb(6, 8, 14))
    ctx.fillPath()
    ctx.saveGState()
    ctx.addPath(bezelPath)
    ctx.setStrokeColor(rgb(255, 255, 255, 0.14))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // Screen with SMPTE-style calibration bars
    let screen = CGRect(x: 156, y: 314, width: 712, height: 392)
    let screenPath = CGPath(roundedRect: screen, cornerWidth: 20, cornerHeight: 20,
                            transform: nil)
    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()

    let barColors: [CGColor] = [
        rgb(235, 235, 235), rgb(235, 235, 40), rgb(40, 220, 220),
        rgb(40, 200, 80), rgb(220, 40, 200), rgb(220, 50, 50), rgb(50, 80, 235),
    ]
    let barWidth = screen.width / CGFloat(barColors.count)
    for (index, color) in barColors.enumerated() {
        let rect = CGRect(x: screen.minX + CGFloat(index) * barWidth, y: screen.minY,
                          width: barWidth + 1, height: screen.height)
        ctx.setFillColor(color)
        ctx.fill(rect)
    }

    // Lower band with gray steps (calibration vibe)
    let bandHeight: CGFloat = 96
    let steps = 6
    let stepWidth = screen.width / CGFloat(steps)
    for index in 0..<steps {
        let level = CGFloat(index) / CGFloat(steps - 1)
        let value = level * 210 + 10
        let rect = CGRect(x: screen.minX + CGFloat(index) * stepWidth, y: screen.minY,
                          width: stepWidth + 1, height: bandHeight)
        ctx.setFillColor(rgb(value, value, value))
        ctx.fill(rect)
    }

    // Glass reflection
    if let shine = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [rgb(255, 255, 255, 0.22), rgb(255, 255, 255, 0)] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawLinearGradient(
            shine,
            start: CGPoint(x: screen.minX, y: screen.maxY),
            end: CGPoint(x: screen.maxX, y: screen.minY + screen.height * 0.35),
            options: []
        )
    }
    ctx.restoreGState()

    // Status LED (on the bezel below the screen)
    ctx.setFillColor(rgb(52, 199, 89))
    ctx.fillEllipse(in: CGRect(x: 502, y: 289, width: 20, height: 20))
    ctx.setFillColor(rgb(255, 255, 255, 0.5))
    ctx.fillEllipse(in: CGRect(x: 506, y: 300, width: 7, height: 7))
}

func render(size: CGFloat) -> CGImage? {
    let pixel = Int(size)
    guard let ctx = CGContext(
        data: nil, width: pixel, height: pixel,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .high
    drawIcon(ctx: ctx, size: size)
    return ctx.makeImage()
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make_icon.swift <out.iconset>\n".utf8))
    exit(2)
}

let outputDir = URL(fileURLWithPath: arguments[1])
try? FileManager.default.removeItem(at: outputDir)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let files: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, size) in files {
    guard let image = render(size: size) else {
        FileHandle.standardError.write(Data("failed to render \(name)\n".utf8))
        exit(1)
    }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("failed to encode \(name)\n".utf8))
        exit(1)
    }
    let url = outputDir.appendingPathComponent(name)
    try data.write(to: url)
    print("wrote \(url.path)")
}
