#!/usr/bin/env swift
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Generates WebXR Browser placeholder art (an isometric cube mark, and a person
// wearing an AR headset for illustrations) in place of the Firefox icons, logos
// and fox illustrations. Replace with real art by editing this script
// or overwriting the generated files.
//
// Usage: swift scripts/webxr/generate_placeholder_art.swift

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let fx = root.appendingPathComponent("firefox-ios")
let browserKit = root.appendingPathComponent("BrowserKit/Sources")

struct RGB {
    let r, g, b: CGFloat
    init(_ hex: UInt32) {
        r = CGFloat((hex >> 16) & 0xff) / 255
        g = CGFloat((hex >> 8) & 0xff) / 255
        b = CGFloat(hex & 0xff) / 255
    }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var hex: String { String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255)) }
}

struct Palette {
    let start: RGB
    let end: RGB
}

let release = Palette(start: RGB(0x6D28D9), end: RGB(0x0EA5E9))
let releaseDark = Palette(start: RGB(0x2E1065), end: RGB(0x0C4A6E))
let developer = Palette(start: RGB(0xF97316), end: RGB(0xDB2777))
let developerDark = Palette(start: RGB(0x7C2D12), end: RGB(0x831843))
let glyphColor = RGB(0x6D28D9)
let white = RGB(0xFFFFFF)

// MARK: - Cube geometry (unit square, y down)

func cubeSegments(radius r: CGFloat) -> (hexagon: [CGPoint], spokes: [CGPoint]) {
    let c = CGPoint(x: 0.5, y: 0.5)
    let dx = r * cos(.pi / 6), dy = r / 2
    let top = CGPoint(x: c.x, y: c.y - r)
    let upperRight = CGPoint(x: c.x + dx, y: c.y - dy)
    let lowerRight = CGPoint(x: c.x + dx, y: c.y + dy)
    let bottom = CGPoint(x: c.x, y: c.y + r)
    let lowerLeft = CGPoint(x: c.x - dx, y: c.y + dy)
    let upperLeft = CGPoint(x: c.x - dx, y: c.y - dy)
    return ([top, upperRight, lowerRight, bottom, lowerLeft, upperLeft], [upperLeft, upperRight, bottom])
}

func cubePath(size: CGFloat, radius: CGFloat) -> CGPath {
    let (hexagon, spokes) = cubeSegments(radius: radius)
    let path = CGMutablePath()
    path.addLines(between: hexagon.map { CGPoint(x: $0.x * size, y: $0.y * size) })
    path.closeSubpath()
    for spoke in spokes {
        path.move(to: CGPoint(x: 0.5 * size, y: 0.5 * size))
        path.addLine(to: CGPoint(x: spoke.x * size, y: spoke.y * size))
    }
    return path
}

// MARK: - Drawing

func drawGradient(_ ctx: CGContext, size: CGSize, palette: Palette) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(colorsSpace: space, colors: [palette.start.cg, palette.end.cg] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
}

func strokeCube(_ ctx: CGContext, size: CGFloat, radius: CGFloat, lineWidth: CGFloat, color: RGB) {
    ctx.saveGState()
    // Flip to y-down so the unit geometry matches SVG.
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: 1, y: -1)
    ctx.addPath(cubePath(size: size, radius: radius))
    ctx.setStrokeColor(color.cg)
    ctx.setLineWidth(lineWidth * size)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

enum Background {
    case none
    case solid(RGB)
    case gradient(Palette)
}

func drawIcon(_ ctx: CGContext, size: CGFloat, background: Background, glyph: RGB, cornerRadius: CGFloat = 0) {
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    if cornerRadius > 0 {
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius * size, cornerHeight: cornerRadius * size, transform: nil))
        ctx.clip()
    }
    switch background {
    case .none: break
    case .solid(let color):
        ctx.setFillColor(color.cg)
        ctx.fill(rect)
    case .gradient(let palette):
        drawGradient(ctx, size: rect.size, palette: palette)
    }
    let standalone: Bool
    if case .none = background { standalone = true } else { standalone = false }
    strokeCube(ctx, size: size, radius: standalone ? 0.44 : 0.30, lineWidth: standalone ? 0.07 : 0.055, color: glyph)
}

// MARK: - Output

func writePNG(_ url: URL, pixels: Int, opaque: Bool, draw: (CGContext, CGFloat) -> Void) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
    draw(ctx, CGFloat(pixels))
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
    print("wrote \(url.path.replacingOccurrences(of: root.path + "/", with: ""))")
}

func writePDF(_ url: URL, size: CGSize, draw: (CGContext) -> Void) {
    var box = CGRect(origin: .zero, size: size)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    draw(ctx)
    ctx.endPDFPage()
    ctx.closePDF()
    print("wrote \(url.path.replacingOccurrences(of: root.path + "/", with: ""))")
}

func writeText(_ url: URL, _ text: String) {
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    } catch {
        fatalError("failed to write \(url.path): \(error)")
    }
    print("wrote \(url.path.replacingOccurrences(of: root.path + "/", with: ""))")
}

// MARK: - Liquid Glass .icon bundles

func cubeSVG() -> String {
    let (hexagon, spokes) = cubeSegments(radius: 0.30)
    let s: CGFloat = 1024
    let points = hexagon.map { String(format: "%.1f,%.1f", $0.x * s, $0.y * s) }.joined(separator: " ")
    let lines = spokes.map { String(format: "<line x1=\"512\" y1=\"512\" x2=\"%.1f\" y2=\"%.1f\"/>", $0.x * s, $0.y * s) }.joined()
    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">\
    <g fill="none" stroke="#FFFFFF" stroke-width="\(Int(0.055 * s))" stroke-linecap="round" stroke-linejoin="round">\
    <polygon points="\(points)"/>\(lines)</g></svg>

    """
}

func iconJSON(_ palette: Palette, dark: Palette) -> String {
    func color(_ c: RGB) -> String { String(format: "srgb:%.5f,%.5f,%.5f,1.00000", c.r, c.g, c.b) }
    return """
    {
      "fill-specializations" : [
        {
          "value" : {
            "linear-gradient" : [
              "\(color(palette.start))",
              "\(color(palette.end))"
            ]
          }
        },
        {
          "appearance" : "dark",
          "value" : {
            "linear-gradient" : [
              "\(color(dark.start))",
              "\(color(dark.end))"
            ]
          }
        }
      ],
      "groups" : [
        {
          "layers" : [
            {
              "image-name" : "cube.svg",
              "name" : "cube"
            }
          ],
          "shadow" : {
            "kind" : "neutral",
            "opacity" : 0.5
          },
          "translucency" : {
            "enabled" : true,
            "value" : 0.5
          }
        }
      ],
      "supported-platforms" : {
        "circles" : [
          "watchOS"
        ],
        "squares" : "shared"
      }
    }

    """
}

func writeIconBundle(_ name: String, palette: Palette, dark: Palette) {
    let bundle = fx.appendingPathComponent("Client/Assets/LiquidGlassAppIcons/\(name).icon")
    try? FileManager.default.removeItem(at: bundle.appendingPathComponent("Assets"))
    writeText(bundle.appendingPathComponent("Assets/cube.svg"), cubeSVG())
    writeText(bundle.appendingPathComponent("icon.json"), iconJSON(palette, dark: dark))
}

func writeAppIconSet(_ name: String, palette: Palette, dark: Palette) {
    let dir = fx.appendingPathComponent("Client/Assets/AppIcons.xcassets/\(name).appiconset")
    writePNG(dir.appendingPathComponent("appstore.png"), pixels: 1024, opaque: true) {
        drawIcon($0, size: $1, background: .gradient(palette), glyph: white)
    }
    writePNG(dir.appendingPathComponent("appstore-dark.png"), pixels: 1024, opaque: true) {
        drawIcon($0, size: $1, background: .gradient(dark), glyph: white)
    }
    writePNG(dir.appendingPathComponent("appstore-tinted.png"), pixels: 1024, opaque: true) {
        drawIcon($0, size: $1, background: .solid(RGB(0x000000)), glyph: white)
    }
}

// MARK: - Logos

func writeScaledPNGs(_ dir: URL, base: String, points: Int, draw: @escaping (CGContext, CGFloat) -> Void) {
    for scale in 1...3 {
        let suffix = scale == 1 ? "" : "@\(scale)x"
        writePNG(dir.appendingPathComponent("\(base)\(suffix).png"), pixels: points * scale, opaque: false, draw: draw)
    }
}

func writeGlyphPDF(_ url: URL, size: CGSize) {
    writePDF(url, size: size) { ctx in
        let side = min(size.width, size.height)
        ctx.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
        drawIcon(ctx, size: side, background: .none, glyph: glyphColor)
    }
}

func writeWordmarkPDF(_ url: URL, text: String, height: CGFloat) {
    let font = CTFontCreateUIFontForLanguage(.system, 100, nil)!
    let bold = CTFontCreateCopyWithSymbolicTraits(font, 100, nil, .traitBold, .traitBold) ?? font
    let attributes = [kCTFontAttributeName: bold, kCTForegroundColorAttributeName: RGB(0x000000).cg] as CFDictionary
    let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let scale = height / bounds.height
    writePDF(url, size: CGSize(width: ceil(bounds.width * scale), height: height)) { ctx in
        ctx.scaleBy(x: scale, y: scale)
        ctx.textPosition = CGPoint(x: -bounds.minX, y: -bounds.minY)
        CTLineDraw(line, ctx)
    }
}

// MARK: - Illustrations

/// A stylized person wearing an AR headset, waving at a floating cube, drawn in a 100 x 120 box (y down).
func drawHeadsetPerson(_ ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func fill(_ path: CGPath, _ color: RGB) {
        ctx.addPath(path)
        ctx.setFillColor(color.cg)
        ctx.fillPath()
    }
    func fill(_ path: CGPath, _ palette: Palette) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let box = path.boundingBox
        let gradient = CGGradient(colorsSpace: space, colors: [palette.start.cg, palette.end.cg] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: box.minX, y: box.minY),
                               end: CGPoint(x: box.maxX, y: box.maxY), options: [])
        ctx.restoreGState()
    }
    func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    func limb(from start: CGPoint, to end: CGPoint, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)
        return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
    func sparkle(_ center: CGPoint, _ radius: CGFloat, _ color: RGB) {
        let path = CGMutablePath()
        let inner = radius * 0.28
        for i in 0..<8 {
            let angle = CGFloat(i) * .pi / 4 - .pi / 2
            let r = i.isMultiple(of: 2) ? radius : inner
            let point = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        fill(path, color)
    }

    let skin = RGB(0xE8B48F), hair = RGB(0x3B2A20), trousers = RGB(0x3B0764), shoes = RGB(0x1E1B4B)

    fill(CGPath(ellipseIn: CGRect(x: 4, y: 16, width: 92, height: 96), transform: nil), RGB(0xEDE9FE))

    fill(rounded(CGRect(x: 38, y: 82, width: 10, height: 30), 5), trousers)
    fill(rounded(CGRect(x: 52, y: 82, width: 10, height: 30), 5), trousers)
    fill(CGPath(ellipseIn: CGRect(x: 33, y: 108, width: 16, height: 7), transform: nil), shoes)
    fill(CGPath(ellipseIn: CGRect(x: 51, y: 108, width: 16, height: 7), transform: nil), shoes)

    fill(limb(from: CGPoint(x: 35, y: 57), to: CGPoint(x: 27, y: 80), width: 8), developer)
    fill(CGPath(ellipseIn: CGRect(x: 22.5, y: 78, width: 9, height: 9), transform: nil), skin)
    fill(limb(from: CGPoint(x: 65, y: 57), to: CGPoint(x: 79, y: 39), width: 8), developer)
    fill(CGPath(ellipseIn: CGRect(x: 75.5, y: 31, width: 9, height: 9), transform: nil), skin)

    fill(rounded(CGRect(x: 31, y: 50, width: 38, height: 38), 11), developer)
    fill(rounded(CGRect(x: 46, y: 45, width: 8, height: 8), 3), skin)

    fill(CGPath(ellipseIn: CGRect(x: 37, y: 23, width: 26, height: 27), transform: nil), skin)
    let hairPath = CGMutablePath()
    hairPath.addArc(center: CGPoint(x: 50, y: 36), radius: 13.6, startAngle: .pi * 1.05, endAngle: .pi * 1.95, clockwise: false)
    hairPath.addQuadCurve(to: CGPoint(x: 37, y: 33), control: CGPoint(x: 50, y: 27))
    hairPath.closeSubpath()
    fill(hairPath, hair)

    fill(rounded(CGRect(x: 34, y: 34.5, width: 4, height: 6), 2), trousers)
    fill(rounded(CGRect(x: 62, y: 34.5, width: 4, height: 6), 2), trousers)
    fill(rounded(CGRect(x: 36, y: 31, width: 28, height: 12), 6), release)
    fill(limb(from: CGPoint(x: 41, y: 34.5), to: CGPoint(x: 47, y: 34.5), width: 1.6), white)

    ctx.saveGState()
    ctx.translateBy(x: 74, y: 4)
    ctx.translateBy(x: 0, y: 22)
    ctx.scaleBy(x: 1, y: -1)
    strokeCube(ctx, size: 22, radius: 0.44, lineWidth: 0.09, color: glyphColor)
    ctx.restoreGState()

    sparkle(CGPoint(x: 66, y: 14), 3.5, RGB(0xDB2777))
    sparkle(CGPoint(x: 96, y: 34), 2.8, RGB(0xF97316))
    sparkle(CGPoint(x: 14, y: 40), 3.2, RGB(0x0EA5E9))
}

/// Replaces an image set's contents with one vector PDF of the headset person, centred at the set's original size.
func writeIllustration(_ imageset: URL, size: CGSize) {
    let manager = FileManager.default
    for name in (try? manager.contentsOfDirectory(atPath: imageset.path)) ?? [] {
        try? manager.removeItem(at: imageset.appendingPathComponent(name))
    }
    let file = imageset.deletingPathExtension().lastPathComponent + ".pdf"
    writePDF(imageset.appendingPathComponent(file), size: size) { ctx in
        let scale = min(size.width / 100, size.height / 120)
        ctx.translateBy(x: (size.width - 100 * scale) / 2, y: size.height - (size.height - 120 * scale) / 2)
        ctx.scaleBy(x: scale, y: -scale)
        drawHeadsetPerson(ctx)
    }
    writeText(imageset.appendingPathComponent("Contents.json"), """
    {
      "images" : [ { "filename" : "\(file)", "idiom" : "universal" } ],
      "info" : { "author" : "xcode", "version" : 1 },
      "properties" : { "preserves-vector-representation" : true }
    }

    """)
}

writeIconBundle("AppIcon", palette: release, dark: releaseDark)
writeIconBundle("AppIcon_Developer", palette: developer, dark: developerDark)
writeAppIconSet("AppIcon", palette: release, dark: releaseDark)
writeAppIconSet("AppIcon_Developer", palette: developer, dark: developerDark)
writePNG(fx.appendingPathComponent("Extensions/ActionExtension/Media.xcassets/AppIconExtension-iOS.appiconset/ActionExtensionIcons.png"),
         pixels: 1024, opaque: true) {
    drawIcon($0, size: $1, background: .gradient(release), glyph: white)
}

for target in ["Client/Assets/Images.xcassets", "WidgetKit/Assets.xcassets"] {
    writeScaledPNGs(fx.appendingPathComponent("\(target)/faviconFox.imageset"), base: "back-panel-home", points: 29) {
        drawIcon($0, size: $1, background: .gradient(release), glyph: white, cornerRadius: 0.22)
    }
}
for dir in ["Client/Assets/Images.xcassets/splash.imageset", "CredentialProvider/CredentialAssets.xcassets/logo-glyph.imageset"] {
    writeScaledPNGs(fx.appendingPathComponent(dir), base: "splash", points: 134) {
        drawIcon($0, size: $1, background: .none, glyph: glyphColor)
    }
}
for dir in [fx.appendingPathComponent("Client/Assets/Images.xcassets"), browserKit.appendingPathComponent("OnboardingKit/Media.xcassets")] {
    writeGlyphPDF(dir.appendingPathComponent("fxHomeHeaderLogoBall.imageset/fxLogo.pdf"), size: CGSize(width: 80, height: 80))
}
writeGlyphPDF(browserKit.appendingPathComponent("OnboardingKit/Media.xcassets/firefoxLoader.imageset/firefoxLoader.pdf"),
              size: CGSize(width: 121, height: 125))
for dir in ["Client/Assets/Images.xcassets", "Extensions/ShareTo/Images.xcassets"] {
    writeGlyphPDF(fx.appendingPathComponent("\(dir)/logoFirefoxLarge.imageset/logoFirefoxLarge.pdf"), size: CGSize(width: 24, height: 24))
}
writeWordmarkPDF(fx.appendingPathComponent("Client/Assets/Images.xcassets/fxHomeHeaderLogoText.imageset/fxHomeHeaderLogoText.pdf"),
                 text: "WebXR Browser", height: 20)

let illustrations: [(String, CGSize)] = [
    ("Client/Assets/Images.xcassets/Onboarding/Headers/onboardingWelcome", CGSize(width: 327, height: 315)),
    ("Client/Assets/Images.xcassets/Onboarding/Headers/onboardingFoxyWindow", CGSize(width: 240, height: 263)),
    ("Client/Assets/Images.xcassets/Onboarding/Headers/onboardingNotification", CGSize(width: 327, height: 315)),
    ("Client/Assets/Images.xcassets/Onboarding/Headers/onboardingSync", CGSize(width: 327, height: 315)),
    ("Client/Assets/Images.xcassets/Onboarding/Headers/signin-sync", CGSize(width: 203, height: 188)),
    ("Client/Assets/Images.xcassets/Onboarding/ContinuousOnboarding/kitOnboardingNotifications", CGSize(width: 393, height: 364)),
    ("Client/Assets/Images.xcassets/Onboarding/ContinuousOnboarding/kitOnboardingSync", CGSize(width: 393, height: 364)),
    ("Client/Assets/Images.xcassets/foxWithStars", CGSize(width: 78, height: 88)),
    ("Client/Assets/Images.xcassets/foxConfirmation", CGSize(width: 148, height: 135)),
    ("Client/Assets/Images.xcassets/foxDefaultBrowser", CGSize(width: 156, height: 106)),
].map { (fx.appendingPathComponent($0.0 + ".imageset").path, $0.1) } + [
    ("onboardingWelcomeBrandRefresh", CGSize(width: 172, height: 201)),
    ("onboardingWelcomeJapan", CGSize(width: 238, height: 238)),
    ("onboardingSyncWithIcons", CGSize(width: 108, height: 150)),
    ("onboardingSyncWithIconsBrandRefresh", CGSize(width: 302, height: 150)),
    ("onboardingSyncWithIconsJapan", CGSize(width: 660, height: 300)),
    ("onboardingTrackers", CGSize(width: 85, height: 150)),
    ("onboardingTrackersBrandRefresh", CGSize(width: 193, height: 250)),
    ("onboardingTrackersJapan", CGSize(width: 340, height: 439)),
].map { (browserKit.appendingPathComponent("OnboardingKit/Media.xcassets/\($0.0).imageset").path, $0.1) }
for (path, size) in illustrations {
    writeIllustration(URL(fileURLWithPath: path), size: size)
}
