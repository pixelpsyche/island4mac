#!/usr/bin/env swift
// Generates the native macOS AppIcon for island4mac using pure Swift + CoreGraphics.
//
// Outputs:
//   island4mac/Resources/Assets.xcassets/AppIcon.appiconset/icon_*.png (16..1024)
//   island4mac/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json
//   island4mac/Resources/AppIcon.icns (built via iconutil)
//
// Optional:
//   --preview <path.png>  Also render a multi-size light/dark contact sheet for visual QA.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - CLI

let args = CommandLine.arguments
var previewPath: String?
var i = 1
while i < args.count {
    if args[i] == "--preview", i + 1 < args.count {
        previewPath = args[i + 1]
        i += 2
    } else {
        i += 1
    }
}

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let appiconsetURL = repoRoot
    .appendingPathComponent("island4mac/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
let icnsURL = repoRoot
    .appendingPathComponent("island4mac/Resources/AppIcon.icns")

// MARK: - Geometry Helpers

/// Apple's exact native macOS continuous rounded-square icon silhouette via SwiftUI.
func makeSquirclePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect).cgPath
}

func makeCapsulePath(in rect: CGRect) -> CGPath {
    let r = min(rect.width, rect.height) * 0.5
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
}

func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((value >> 16) & 0xFF) / 255.0
    let g = CGFloat((value >> 8) & 0xFF) / 255.0
    let b = CGFloat(value & 0xFF) / 255.0
    return rgba(r, g, b, alpha)
}

func linearGradient(_ colors: [(CGColor, CGFloat)]) -> CGGradient {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let cgColors = colors.map(\.0) as CFArray
    let locs = colors.map(\.1)
    return CGGradient(colorsSpace: space, colors: cgColors, locations: locs)!
}

// MARK: - Renderer (1024x1024 master canvas)

func drawRadialGlow(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    colors: [(CGColor, CGFloat)]
) {
    let grad = linearGradient(colors)
    ctx.drawRadialGradient(
        grad,
        startCenter: center, startRadius: 0,
        endCenter: center, endRadius: radius,
        options: [.drawsAfterEndLocation]
    )
}

func renderMasterIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let scale = s / 1024.0
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext for size \(size)")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))
    ctx.scaleBy(x: scale, y: scale)

    // Standard macOS icon body: 824x824 centered in 1024x1024 (100px safe margin).
    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = makeSquirclePath(in: bodyRect, cornerRadius: 185)

    // 1. Subtle outer elevation shadow under squircle (kept inside 1024 canvas).
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: rgba(0, 0, 0, 0.44))
    ctx.addPath(squircle)
    ctx.setFillColor(hex(0x0B0E14))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: rgba(0, 0, 0, 0.30))
    ctx.addPath(squircle)
    ctx.setFillColor(hex(0x0B0E14))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped interior of the dark anodized obsidian squircle.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Base deep vertical metallic gradient.
    let bgGrad = linearGradient([
        (hex(0x1E2536), 0.0),
        (hex(0x111622), 0.46),
        (hex(0x0A0D14), 0.78),
        (hex(0x06080D), 1.0),
    ])
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: []
    )

    // Subtle atmospheric blue-cyan glow behind the Dynamic Island pill so it floats cleanly.
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 344, y: 500),
        radius: 360,
        colors: [
            (hex(0x0A84FF, alpha: 0.44), 0.0),
            (hex(0x1D4ED8, alpha: 0.16), 0.52),
            (hex(0x000000, alpha: 0.0), 1.0),
        ]
    )
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 688, y: 518),
        radius: 330,
        colors: [
            (hex(0x10B981, alpha: 0.24), 0.0),
            (hex(0x06B6D4, alpha: 0.14), 0.48),
            (hex(0x000000, alpha: 0.0), 1.0),
        ]
    )
    // Soft overhead display specular falloff (gives a subtle MacBook Pro glass screen depth).
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 512, y: 900),
        radius: 520,
        colors: [
            (rgba(1.0, 1.0, 1.0, 0.11), 0.0),
            (hex(0x60A5FA, alpha: 0.04), 0.55),
            (rgba(1.0, 1.0, 1.0, 0.0), 1.0),
        ]
    )

    // Whisper-clean top optical bezel reflection curve (soft gradient, zero clipped edge).
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 512, y: 955),
        radius: 340,
        colors: [
            (rgba(1.0, 1.0, 1.0, 0.09), 0.0),
            (hex(0x93C5FD, alpha: 0.04), 0.48),
            (rgba(1.0, 1.0, 1.0, 0.0), 1.0),
        ]
    )

    // Subtle crisp inner glass bevel highlight around the squircle edge.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let borderStrokeGrad = linearGradient([
        (rgba(1.0, 1.0, 1.0, 0.36), 0.0),
        (rgba(0.75, 0.88, 1.0, 0.16), 0.32),
        (rgba(1.0, 1.0, 1.0, 0.05), 0.68),
        (hex(0x60A5FA, alpha: 0.22), 1.0),
    ])
    ctx.addPath(squircle)
    ctx.setLineWidth(7.0)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        borderStrokeGrad,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: []
    )
    ctx.restoreGState()

    // Hairline dark outer inset shadow for razor-sharp edge precision.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setStrokeColor(rgba(0.0, 0.0, 0.0, 0.55))
    ctx.setLineWidth(2.0)
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Hero Dynamic Island Capsule.
    let pillRect = CGRect(x: 202, y: 404, width: 620, height: 216)
    let pillPath = makeCapsulePath(in: pillRect)

    // Soft colored ambient reflection floating beneath the pill.
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 512, y: 392),
        radius: 260,
        colors: [
            (hex(0x38BDF8, alpha: 0.22), 0.0),
            (hex(0x2563EB, alpha: 0.08), 0.55),
            (hex(0x000000, alpha: 0.0), 1.0),
        ]
    )

    // Pill elevation shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: rgba(0, 0, 0, 0.72))
    ctx.addPath(pillPath)
    ctx.setFillColor(hex(0x030406))
    ctx.fillPath()
    ctx.restoreGState()

    // Pill body + interior Liquid Glass reflection.
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.clip()

    let pillGrad = linearGradient([
        (hex(0x0E1118), 0.0),
        (hex(0x050608), 0.45),
        (hex(0x020203), 1.0),
    ])
    ctx.drawLinearGradient(
        pillGrad,
        start: CGPoint(x: 512, y: pillRect.maxY),
        end: CGPoint(x: 512, y: pillRect.minY),
        options: []
    )

    // Smooth full-capsule glass sheen fading seamlessly to zero (no hard mid-pill seam).
    let sheenGrad = linearGradient([
        (rgba(1.0, 1.0, 1.0, 0.13), 0.0),
        (rgba(1.0, 1.0, 1.0, 0.04), 0.32),
        (rgba(1.0, 1.0, 1.0, 0.0), 0.62),
        (rgba(1.0, 1.0, 1.0, 0.0), 1.0),
    ])
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: 512, y: pillRect.maxY),
        end: CGPoint(x: 512, y: pillRect.minY),
        options: []
    )

    // Interior localized glow on capsule floor from left beacon and right waveform.
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 314, y: 512),
        radius: 132,
        colors: [
            (hex(0x0A84FF, alpha: 0.30), 0.0),
            (hex(0x38BDF8, alpha: 0.08), 0.55),
            (hex(0x000000, alpha: 0.0), 1.0),
        ]
    )
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: 700, y: 512),
        radius: 128,
        colors: [
            (hex(0x34D399, alpha: 0.22), 0.0),
            (hex(0x38BDF8, alpha: 0.08), 0.55),
            (hex(0x000000, alpha: 0.0), 1.0),
        ]
    )

    ctx.restoreGState() // end pill clip

    // Subtle Liquid Glass optical rim around the capsule (vertical specular + gentle horizontal dispersion).
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setLineWidth(5.0)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    // Cool cyan-blue left to soft emerald-ice right subtle horizontal optical sheen.
    let rimHorizGrad = linearGradient([
        (hex(0x60A5FA, alpha: 0.85), 0.0),
        (rgba(1.0, 1.0, 1.0, 0.55), 0.32),
        (rgba(1.0, 1.0, 1.0, 0.65), 0.5),
        (rgba(1.0, 1.0, 1.0, 0.52), 0.68),
        (hex(0x5EEAD4, alpha: 0.82), 1.0),
    ])
    ctx.drawLinearGradient(
        rimHorizGrad,
        start: CGPoint(x: pillRect.minX, y: pillRect.midY),
        end: CGPoint(x: pillRect.maxX, y: pillRect.midY),
        options: []
    )
    // Modulate top vs bottom rim brightness.
    let rimVertOverlay = linearGradient([
        (rgba(1.0, 1.0, 1.0, 0.30), 0.0),
        (rgba(0.0, 0.0, 0.0, 0.0), 0.45),
        (rgba(0.0, 0.0, 0.0, 0.42), 1.0),
    ])
    ctx.drawLinearGradient(
        rimVertOverlay,
        start: CGPoint(x: 512, y: pillRect.maxY),
        end: CGPoint(x: 512, y: pillRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Razor-crisp top hairline catchlight on the pill.
    ctx.saveGState()
    let highlightRect = pillRect.insetBy(dx: 1.5, dy: 1.5)
    ctx.addPath(makeCapsulePath(in: highlightRect))
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.24))
    ctx.setLineWidth(1.5)
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Left Element — Glowing AI / Live Activity Beacon.
    let orbCenter = CGPoint(x: 314, y: 512)
    // Outer soft halo ring.
    drawRadialGlow(
        in: ctx,
        center: orbCenter,
        radius: 86,
        colors: [
            (hex(0x38BDF8, alpha: 0.55), 0.0),
            (hex(0x0A84FF, alpha: 0.24), 0.5),
            (hex(0x0A84FF, alpha: 0.0), 1.0),
        ]
    )
    // Subtle crisp orbital ring around the glowing dot.
    ctx.saveGState()
    let ringRect = CGRect(x: orbCenter.x - 50, y: orbCenter.y - 50, width: 100, height: 100)
    ctx.addEllipse(in: ringRect)
    ctx.setStrokeColor(hex(0x60A5FA, alpha: 0.34))
    ctx.setLineWidth(4.5)
    ctx.strokePath()
    ctx.restoreGState()

    // Luminous orb sphere.
    let orbRadius: CGFloat = 34
    let orbRect = CGRect(x: orbCenter.x - orbRadius, y: orbCenter.y - orbRadius, width: orbRadius * 2, height: orbRadius * 2)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: hex(0x38BDF8, alpha: 0.78))
    ctx.addEllipse(in: orbRect)
    ctx.clip()
    let orbGrad = linearGradient([
        (hex(0xE0F2FE), 0.0),
        (hex(0x38BDF8), 0.35),
        (hex(0x0A84FF), 0.8),
        (hex(0x1D4ED8), 1.0),
    ])
    ctx.drawRadialGradient(
        orbGrad,
        startCenter: CGPoint(x: orbCenter.x - 10, y: orbCenter.y + 13),
        startRadius: 2,
        endCenter: orbCenter,
        endRadius: orbRadius * 1.15,
        options: [.drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Tiny sharp specular highlight on the orb.
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: orbCenter.x - 16, y: orbCenter.y + 7, width: 18, height: 13))
    ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.72))
    ctx.fillPath()
    ctx.restoreGState()

    // 5. Center Element — Understated MacBook Camera Lens.
    let camCenter = CGPoint(x: 512, y: 512)
    let camOuter: CGFloat = 29
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: camCenter.x - camOuter, y: camCenter.y - camOuter, width: camOuter * 2, height: camOuter * 2))
    ctx.setFillColor(hex(0x121620))
    ctx.fillPath()
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.14))
    ctx.setLineWidth(2.2)
    ctx.strokePath()
    ctx.restoreGState()

    let camGlass: CGFloat = 17
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: camCenter.x - camGlass, y: camCenter.y - camGlass, width: camGlass * 2, height: camGlass * 2))
    ctx.clip()
    let lensGrad = linearGradient([
        (hex(0x1E3A8A), 0.0),
        (hex(0x0B1020), 0.55),
        (hex(0x03040A), 1.0),
    ])
    ctx.drawRadialGradient(
        lensGrad,
        startCenter: CGPoint(x: camCenter.x - 5, y: camCenter.y + 6),
        startRadius: 1,
        endCenter: camCenter,
        endRadius: camGlass,
        options: [.drawsAfterEndLocation]
    )
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: camCenter.x - 7, y: camCenter.y + 4, width: 7, height: 6))
    ctx.setFillColor(hex(0x93C5FD, alpha: 0.65))
    ctx.fillPath()
    ctx.restoreGState()

    // 6. Right Element — Crisp 3-Bar Luminous Waveform (Music / Live Signal).
    let barSpecs: [(x: CGFloat, h: CGFloat)] = [
        (652, 54),
        (696, 98),
        (740, 68),
    ]
    let barWidth: CGFloat = 24
    for spec in barSpecs {
        let rect = CGRect(x: spec.x - barWidth * 0.5, y: 512 - spec.h * 0.5, width: barWidth, height: spec.h)
        let path = makeCapsulePath(in: rect)

        // Subtle luminous halo.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 16, color: hex(0x38BDF8, alpha: 0.52))
        ctx.addPath(path)
        ctx.setFillColor(hex(0x38BDF8))
        ctx.fillPath()
        ctx.restoreGState()

        // Crisp vertical gradient fill.
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let barGrad = linearGradient([
            (hex(0xF0F9FF), 0.0),
            (hex(0x7DD3FC), 0.36),
            (hex(0x34D399), 1.0),
        ])
        ctx.drawLinearGradient(
            barGrad,
            start: CGPoint(x: spec.x, y: rect.maxY),
            end: CGPoint(x: spec.x, y: rect.minY),
            options: []
        )
        ctx.restoreGState()
    }

    ctx.restoreGState() // end squircle clip

    guard let image = ctx.makeImage() else {
        fatalError("Failed to make CGImage for size \(size)")
    }
    return image
}

func downsample(_ source: CGImage, to size: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create downsample context for \(size)")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "generate-appicon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create PNG destination \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "generate-appicon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to write PNG \(url.path)"])
    }
}

// MARK: - Generate Iconset + Assets.xcassets + ICNS

let fm = FileManager.default
try fm.createDirectory(at: appiconsetURL, withIntermediateDirectories: true)

let master = renderMasterIcon(size: 1024)

struct IconSpec {
    let sizePt: Int
    let scale: Int
    var pixels: Int { sizePt * scale }
    var filename: String {
        scale == 1 ? "icon_\(sizePt)x\(sizePt).png" : "icon_\(sizePt)x\(sizePt)@2x.png"
    }
}

let specs: [IconSpec] = [
    .init(sizePt: 16, scale: 1),
    .init(sizePt: 16, scale: 2),
    .init(sizePt: 32, scale: 1),
    .init(sizePt: 32, scale: 2),
    .init(sizePt: 128, scale: 1),
    .init(sizePt: 128, scale: 2),
    .init(sizePt: 256, scale: 1),
    .init(sizePt: 256, scale: 2),
    .init(sizePt: 512, scale: 1),
    .init(sizePt: 512, scale: 2),
]

let tmpIconset = fm.temporaryDirectory.appendingPathComponent("island4mac-AppIcon-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: tmpIconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpIconset) }

var imagesJSON: [[String: String]] = []
for spec in specs {
    let img = spec.pixels == 1024 ? master : downsample(master, to: spec.pixels)
    let assetFile = appiconsetURL.appendingPathComponent(spec.filename)
    let icnsFile = tmpIconset.appendingPathComponent(spec.filename)
    try writePNG(img, to: assetFile)
    try writePNG(img, to: icnsFile)
    imagesJSON.append([
        "filename": spec.filename,
        "idiom": "mac",
        "scale": "\(spec.scale)x",
        "size": "\(spec.sizePt)x\(spec.sizePt)",
    ])
}

let contentsDict: [String: Any] = [
    "images": imagesJSON,
    "info": [
        "author": "xcode",
        "version": 1,
    ],
]
let jsonData = try JSONSerialization.data(withJSONObject: contentsDict, options: [.prettyPrinted, .sortedKeys])
try jsonData.write(to: appiconsetURL.appendingPathComponent("Contents.json"))

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset.path, "-o", icnsURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("error: iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}

// Optional visual QA contact sheet (dark + light backgrounds, 512 down to 16px).
if let previewPath {
    let w = 1520
    let h = 600
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    // Dark half (left) and Light half (right)
    ctx.setFillColor(hex(0x16181D))
    ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
    ctx.setFillColor(hex(0xF1F3F6))
    ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))

    let smallRow: [Int] = [128, 64, 32, 16]
    for side in 0...1 {
        let baseX = side == 0 ? 44 : w / 2 + 44
        // Hero 400px icon
        ctx.draw(master, in: CGRect(x: baseX, y: 140, width: 380, height: 380))
        // Clean horizontal row of 128, 64, 32, 16px icons on the right half of each panel
        var curX = baseX + 412
        let midY = 330
        for sz in smallRow {
            let img = downsample(master, to: sz)
            ctx.draw(img, in: CGRect(x: curX, y: midY - sz / 2, width: sz, height: sz))
            curX += sz + 22
        }
        // Plus a 256px reference below wait — just draw 200px at bottom-right? Keep super clean:
        let img192 = downsample(master, to: 192)
        ctx.draw(img192, in: CGRect(x: baseX + 446, y: 68, width: 192, height: 192))
    }
    try writePNG(ctx.makeImage()!, to: URL(fileURLWithPath: previewPath))
    print("Wrote preview: \(previewPath)")
}

print("Generated AppIcon.appiconset (10 sizes) and \(icnsURL.path)")
