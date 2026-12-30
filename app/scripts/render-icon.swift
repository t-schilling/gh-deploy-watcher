#!/usr/bin/env swift
// Usage: render-icon.swift <svg> <out.iconset>   writes the 10 standard iconset PNGs
import AppKit

func render(_ image: NSImage, px: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { throw NSError(domain: "render", code: 1) }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    NSColor.clear.set()
    NSRect(x: 0, y: 0, width: px, height: px).fill(using: .copy)
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px),
               from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:])
    else { throw NSError(domain: "render", code: 2) }
    try png.write(to: url)
}

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    if args.count == 2 {
        guard let img = NSImage(contentsOfFile: args[0]) else { fail("cannot load \(args[0])") }
        let dir = URL(fileURLWithPath: args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            try render(img, px: base, to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
            try render(img, px: base * 2, to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
        }
    } else {
        fail("usage: render-icon.swift <svg> <out.iconset>")
    }
} catch {
    fail("error: \(error)")
}
