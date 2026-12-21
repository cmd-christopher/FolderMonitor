#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let tempRoot = FileManager.default.temporaryDirectory
    .appendingPathComponent("FolderMonitorIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempRoot.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempRoot) }

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS icon inset & continuous rounded rect
    let inset = s * 0.08
    let bgRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let cornerRadius = bgRect.width * 0.225
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Deep slate-blue gradient backdrop
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let bgColors = [
        CGColor(red: 0.10, green: 0.16, blue: 0.28, alpha: 1.0),
        CGColor(red: 0.16, green: 0.30, blue: 0.52, alpha: 1.0),
        CGColor(red: 0.22, green: 0.45, blue: 0.72, alpha: 1.0)
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: bgRect.minX, y: bgRect.minY),
        end: CGPoint(x: bgRect.maxX, y: bgRect.maxY),
        options: []
    )
    ctx.restoreGState()

    // Subtle inner highlight border
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, s * 0.014))
    ctx.strokePath()
    ctx.restoreGState()

    // Folder back tab
    let fLeft = s * 0.20
    let fRight = s * 0.80
    let fBottom = s * 0.22
    let fTop = s * 0.67
    let tabWidth = (fRight - fLeft) * 0.42
    let tabHeight = s * 0.08
    let r = s * 0.04

    let backPath = CGMutablePath()
    backPath.move(to: CGPoint(x: fLeft + r, y: fBottom))
    backPath.addLine(to: CGPoint(x: fRight - r, y: fBottom))
    backPath.addQuadCurve(to: CGPoint(x: fRight, y: fBottom + r), control: CGPoint(x: fRight, y: fBottom))
    backPath.addLine(to: CGPoint(x: fRight, y: fTop - r))
    backPath.addQuadCurve(to: CGPoint(x: fRight - r, y: fTop), control: CGPoint(x: fRight, y: fTop))
    backPath.addLine(to: CGPoint(x: fLeft + tabWidth + s * 0.04, y: fTop))
    backPath.addLine(to: CGPoint(x: fLeft + tabWidth, y: fTop + tabHeight))
    backPath.addLine(to: CGPoint(x: fLeft + r, y: fTop + tabHeight))
    backPath.addQuadCurve(to: CGPoint(x: fLeft, y: fTop + tabHeight - r), control: CGPoint(x: fLeft, y: fTop + tabHeight))
    backPath.addLine(to: CGPoint(x: fLeft, y: fBottom + r))
    backPath.addQuadCurve(to: CGPoint(x: fLeft + r, y: fBottom), control: CGPoint(x: fLeft, y: fBottom))
    backPath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(backPath)
    ctx.setFillColor(CGColor(red: 0.36, green: 0.64, blue: 0.96, alpha: 0.88))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp white document sheet emerging from folder
    let docRect = CGRect(x: s * 0.30, y: s * 0.36, width: s * 0.40, height: s * 0.42)
    let docPath = CGPath(roundedRect: docRect, cornerWidth: s * 0.03, cornerHeight: s * 0.03, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.035, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.25))
    ctx.addPath(docPath)
    ctx.setFillColor(CGColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Document text lines (representing OCR)
    ctx.saveGState()
    ctx.setFillColor(CGColor(red: 0.68, green: 0.76, blue: 0.86, alpha: 1.0))
    for i in 0..<3 {
        let lineY = docRect.maxY - s * (0.095 + CGFloat(i) * 0.055)
        let lineW = docRect.width * (i == 2 ? 0.52 : 0.72)
        let lineRect = CGRect(x: docRect.minX + docRect.width * 0.14, y: lineY, width: lineW, height: max(1.5, s * 0.022))
        let linePath = CGPath(roundedRect: lineRect, cornerWidth: lineRect.height / 2, cornerHeight: lineRect.height / 2, transform: nil)
        ctx.addPath(linePath)
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Front folder flap
    let frontRect = CGRect(x: fLeft, y: fBottom, width: fRight - fLeft, height: (fTop - fBottom) * 0.78)
    let frontPath = CGPath(roundedRect: frontRect, cornerWidth: r, cornerHeight: r, transform: nil)
    ctx.saveGState()
    ctx.addPath(frontPath)
    ctx.clip()
    let frontColors = [
        CGColor(red: 0.26, green: 0.56, blue: 0.95, alpha: 1.0),
        CGColor(red: 0.45, green: 0.77, blue: 1.0, alpha: 1.0)
    ] as CFArray
    let frontGrad = CGGradient(colorsSpace: colorSpace, colors: frontColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        frontGrad,
        start: CGPoint(x: frontRect.midX, y: frontRect.minY),
        end: CGPoint(x: frontRect.midX, y: frontRect.maxY),
        options: []
    )
    ctx.restoreGState()

    // Luminous scan line across the folder/document seam
    let scanY = frontRect.maxY
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.45, green: 0.96, blue: 0.88, alpha: 0.95))
    ctx.setLineWidth(max(1.5, s * 0.018))
    ctx.setShadow(offset: .zero, blur: s * 0.03, color: CGColor(red: 0.30, green: 0.95, blue: 0.88, alpha: 0.9))
    ctx.move(to: CGPoint(x: fLeft + s * 0.03, y: scanY))
    ctx.addLine(to: CGPoint(x: fRight - s * 0.03, y: scanY))
    ctx.strokePath()
    ctx.restoreGState()

    // Four-point AI sparkle star on front-right
    let cx = s * 0.67
    let cy = s * 0.38
    let outerR = s * 0.10
    let innerR = s * 0.028
    let star = CGMutablePath()
    star.move(to: CGPoint(x: cx, y: cy + outerR))
    star.addQuadCurve(to: CGPoint(x: cx + outerR, y: cy), control: CGPoint(x: cx + innerR, y: cy + innerR))
    star.addQuadCurve(to: CGPoint(x: cx, y: cy - outerR), control: CGPoint(x: cx + innerR, y: cy - innerR))
    star.addQuadCurve(to: CGPoint(x: cx - outerR, y: cy), control: CGPoint(x: cx - innerR, y: cy - innerR))
    star.addQuadCurve(to: CGPoint(x: cx, y: cy + outerR), control: CGPoint(x: cx - innerR, y: cy + innerR))
    star.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.025, color: CGColor(red: 1.0, green: 0.96, blue: 0.72, alpha: 0.7))
    ctx.addPath(star)
    ctx.setFillColor(CGColor(red: 1.0, green: 0.98, blue: 0.88, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in entries {
    let png = renderIcon(size: px)
    try png.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fputs("iconutil failed with exit code \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated \(outputICNS.path)")
