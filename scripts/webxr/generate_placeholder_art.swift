#!/usr/bin/env swift
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Generates WebXR Browser placeholder art (an isometric cube mark) in place of
// the Firefox app icons and logos. Replace with real art by editing this script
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
