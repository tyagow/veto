#!/usr/bin/env swift
// Draws the icon of Veto: the mint mark of the windows on their dark color. The points are the ones of `VetoMark`, and a test compares them.
import AppKit

guard CommandLine.arguments.count == 2 else { fputs("Usage: generate-icon.swift <output_iconset_dir>\n", stderr); exit(1) }
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func png(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(side), inset = s * 0.098, card = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    NSGradient(starting: NSColor(srgbRed: 34 / 255, green: 40 / 255, blue: 50 / 255, alpha: 1), ending: NSColor(srgbRed: 17 / 255, green: 20 / 255, blue: 25 / 255, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: card, xRadius: card.width * 0.225, yRadius: card.width * 0.225), angle: -90)
    NSColor(srgbRed: 112 / 255, green: 227 / 255, blue: 193 / 255, alpha: 1).setFill()
    let pieces: [[(CGFloat, CGFloat)]] = [[(1, 4), (6, 4), (12, 15), (9.5, 20)], [(12, 12), (16, 4), (22, 4), (14, 20), (11, 15)]]
    // The mark goes from 1 to 22 and from 4 to 20, and grows down.
    let unit = card.width * 0.66 / 21
    for piece in pieces {
        let path = NSBezierPath()
        for (index, point) in piece.enumerated() {
            let place = NSPoint(x: card.midX + (point.0 - 11.5) * unit, y: card.midY - (point.1 - 12) * unit)
            if index == 0 { path.move(to: place) } else { path.line(to: place) }
        }
        path.close()
        path.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
