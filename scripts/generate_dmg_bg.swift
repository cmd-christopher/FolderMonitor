#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_dmg_bg.swift <output.png>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let logicalWidth: CGFloat = 620
let logicalHeight: CGFloat = 400
let scale: CGFloat = 2.0
let pxWidth = Int(logicalWidth * scale)
let pxHeight = Int(logicalHeight * scale)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pxWidth,
    pixelsHigh: pxHeight,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .calibratedRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate bitmap\n", stderr)
    exit(1)
}
rep.size = NSSize(width: logicalWidth, height: logicalHeight)

NSGraphicsContext.saveGraphicsState()
guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
    exit(1)
}
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Clean soft slate-white vertical gradient (macOS installer look)
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bgColors = [
    CGColor(red: 0.93, green: 0.95, blue: 0.98, alpha: 1.0),
    CGColor(red: 0.98, green: 0.99, blue: 1.00, alpha: 1.0)
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(
    bgGrad,
    start: CGPoint(x: logicalWidth / 2, y: 0),
    end: CGPoint(x: logicalWidth / 2, y: logicalHeight),
    options: []
)

// Subtle header title at top
let titleStyle = NSMutableParagraphStyle()
titleStyle.alignment = .center
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
    .foregroundColor: NSColor(calibratedRed: 0.14, green: 0.20, blue: 0.30, alpha: 1.0),
    .paragraphStyle: titleStyle
]
("Install FolderMonitor" as NSString).draw(
    in: NSRect(x: 40, y: logicalHeight - 62, width: logicalWidth - 80, height: 30),
    withAttributes: titleAttrs
)

// Note: CoreGraphics y=0 is bottom; Finder icon y=185 from top corresponds to y = 400 - 185 = 215
let iconCenterY: CGFloat = logicalHeight - 185

// Subtle dashed drop target circle on the right (behind Applications icon)
let targetSize: CGFloat = 148
let targetRect = CGRect(
    x: 455 - targetSize / 2,
    y: iconCenterY - targetSize / 2,
    width: targetSize,
    height: targetSize
)
let targetPath = CGPath(roundedRect: targetRect, cornerWidth: 28, cornerHeight: 28, transform: nil)
ctx.saveGState()
ctx.addPath(targetPath)
ctx.setFillColor(CGColor(red: 0.22, green: 0.50, blue: 0.92, alpha: 0.05))
ctx.fillPath()
ctx.addPath(targetPath)
ctx.setStrokeColor(CGColor(red: 0.22, green: 0.50, blue: 0.92, alpha: 0.26))
ctx.setLineWidth(1.75)
ctx.setLineDash(phase: 0, lengths: [6, 5])
ctx.strokePath()
ctx.restoreGState()

// Crisp curved arrow from left icon (x=165) toward Applications (x=455)
ctx.saveGState()
let arrowColor = CGColor(red: 0.20, green: 0.48, blue: 0.88, alpha: 0.82)
ctx.setStrokeColor(arrowColor)
ctx.setFillColor(arrowColor)
ctx.setLineWidth(3.2)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

let shaftStart = CGPoint(x: 256, y: iconCenterY)
let shaftEnd = CGPoint(x: 356, y: iconCenterY)
ctx.move(to: shaftStart)
ctx.addLine(to: shaftEnd)
ctx.strokePath()

// Arrowhead
let headPath = CGMutablePath()
headPath.move(to: CGPoint(x: shaftEnd.x - 12, y: iconCenterY + 11))
headPath.addLine(to: CGPoint(x: shaftEnd.x + 2, y: iconCenterY))
headPath.addLine(to: CGPoint(x: shaftEnd.x - 12, y: iconCenterY - 11))
ctx.addPath(headPath)
ctx.strokePath()
ctx.restoreGState()

// Helpful footer instruction
let footerAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
    .foregroundColor: NSColor(calibratedRed: 0.36, green: 0.43, blue: 0.53, alpha: 1.0),
    .paragraphStyle: titleStyle
]
("Drag FolderMonitor into Applications to install" as NSString).draw(
    in: NSRect(x: 40, y: 36, width: logicalWidth - 80, height: 24),
    withAttributes: footerAttrs
)

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outputURL)
print("Generated DMG background: \(outputURL.path)")
