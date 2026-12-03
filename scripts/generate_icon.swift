#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let fileManager = FileManager.default
let tempDir = fileManager.temporaryDirectory
    .appendingPathComponent("SSHClientIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: tempDir) }

func renderIconPNG(pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }

    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create NSGraphicsContext"])
    }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let s = CGFloat(pixels)
    cg.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS icon squircle inset (~82% of canvas, centered)
    let inset = s * 0.09
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Drop shadow behind rounded card
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.02),
        blur: s * 0.04,
        color: NSColor.black.withAlphaComponent(0.38).cgColor
    )
    cg.addPath(cardPath)
    cg.setFillColor(NSColor(srgbRed: 0.04, green: 0.06, blue: 0.12, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Gradient background matching SettingsView About icon:
    // top-left (0.08, 0.13, 0.24) -> bottom-right (0.04, 0.06, 0.12)
    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(srgbRed: 0.08, green: 0.13, blue: 0.24, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.04, green: 0.06, blue: 0.12, alpha: 1.0).cgColor,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }
    cg.restoreGState()

    // Subtle 1% inner border stroke
    cg.saveGState()
    cg.addPath(cardPath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.strokePath()
    cg.restoreGState()

    // Inside artwork: solid white cursor block + 3 circular RGB dots (bottom-aligned)
    let w = cardRect.width
    let blockW = w * 0.165
    let blockH = w * 0.305
    let gap = w * 0.070
    let dotD = w * 0.095
    let dotGap = w * 0.045
    let groupW = blockW + gap + (dotD * 3 + dotGap * 2)
    let startX = cardRect.midX - groupW * 0.5
    let baseY = cardRect.midY - blockH * 0.5

    // White terminal cursor block
    let blockRect = CGRect(x: startX, y: baseY, width: blockW, height: blockH)
    let blockRadius = max(1.0, blockW * 0.21)
    let blockPath = CGPath(roundedRect: blockRect, cornerWidth: blockRadius, cornerHeight: blockRadius, transform: nil)
    cg.addPath(blockPath)
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillPath()

    // 3 circular dots: red, yellow, green along bottom baseline of cursor block
    let dotColors: [NSColor] = [
        NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 1.0),
        NSColor(srgbRed: 1.0, green: 0.80, blue: 0.00, alpha: 1.0),
        NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1.0),
    ]
    var dotX = startX + blockW + gap
    for color in dotColors {
        let dotRect = CGRect(x: dotX, y: baseY, width: dotD, height: dotD)
        cg.setFillColor(color.cgColor)
        cg.fillEllipse(in: dotRect)
        dotX += dotD + dotGap
    }

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url, options: .atomic)
}

let entries: [(name: String, pixels: Int)] = [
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

for entry in entries {
    try renderIconPNG(pixels: entry.pixels, to: iconsetDir.appendingPathComponent(entry.name))
}

try fileManager.createDirectory(at: outputICNS.deletingLastPathComponent(), withIntermediateDirectories: true)
if fileManager.fileExists(atPath: outputICNS.path) {
    try fileManager.removeItem(at: outputICNS)
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
let errPipe = Pipe()
proc.standardError = errPipe
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    fputs("iconutil failed: \(errText)\n", stderr)
    exit(proc.terminationStatus)
}
