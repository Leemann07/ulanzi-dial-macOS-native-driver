import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconDesign {
    case device, dial

    var resource: String { self == .device ? "AppIcon" : "AppIconDial" }
    var title: String { self == .device ? "Full Device" : "Dial Only" }
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, opacity: CGFloat = 1, space: CGColorSpace? = nil) -> CGColor {
    let red = CGFloat((hex >> 16) & 0xFF) / 255
    let green = CGFloat((hex >> 8) & 0xFF) / 255
    let blue = CGFloat(hex & 0xFF) / 255
    if let space {
        return CGColor(colorSpace: space, components: [red, green, blue, opacity])!
    }
    return CGColor(red: red, green: green, blue: blue, alpha: opacity)
}

func bitmap(width: Int, height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
              space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func path(_ draw: (CGMutablePath) -> Void) -> CGPath {
    let result = CGMutablePath()
    draw(result)
    return result
}

func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                             width: radius * 2, height: radius * 2), transform: nil)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

struct IconDrawing {
    let context: CGContext

    func fill(_ path: CGPath, _ color: CGColor) {
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
    }

    func stroke(_ path: CGPath, _ color: CGColor, _ width: CGFloat) {
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    func shade(_ path: CGPath, _ colors: [UInt32], start: CGPoint? = nil, end: CGPoint? = nil,
               locations: [CGFloat]? = nil, sourceSpace: CGColorSpace? = nil) {
        let bounds = path.boundingBoxOfPath
        context.saveGState()
        context.addPath(path)
        context.clip()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors.map { color($0, space: sourceSpace) } as CFArray,
                                  locations: locations)!
        context.drawLinearGradient(gradient,
                                   start: start ?? CGPoint(x: bounds.minX, y: bounds.minY),
                                   end: end ?? CGPoint(x: bounds.midX, y: bounds.maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func radial(_ path: CGPath, _ colors: [UInt32], start: CGPoint, end: CGPoint, radius: CGFloat) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors.map { color($0) } as CFArray, locations: nil)!
        context.drawRadialGradient(gradient, startCenter: start, startRadius: 0,
                                   endCenter: end, endRadius: radius,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func shadow(_ path: CGPath, offset: CGFloat, blur: CGFloat, opacity: CGFloat, fillColor: UInt32) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -offset), blur: blur,
                          color: color(0x0E1115, opacity: opacity))
        fill(path, color(fillColor))
        context.restoreGState()
    }

    func tile() {
        // Match the plate, housing gradient, and edge gradient in the Shuttle OSS icons.
        let outline = path { tile in
            tile.move(to: CGPoint(x: 512, y: 94))
            let curves: [(CGPoint, CGPoint, CGPoint)] = [
                (CGPoint(x: 149, y: 149), CGPoint(x: 269, y: 94), CGPoint(x: 204, y: 94)),
                (CGPoint(x: 94, y: 512), CGPoint(x: 94, y: 204), CGPoint(x: 94, y: 269)),
                (CGPoint(x: 149, y: 875), CGPoint(x: 94, y: 755), CGPoint(x: 94, y: 820)),
                (CGPoint(x: 512, y: 930), CGPoint(x: 204, y: 930), CGPoint(x: 269, y: 930)),
                (CGPoint(x: 875, y: 875), CGPoint(x: 755, y: 930), CGPoint(x: 820, y: 930)),
                (CGPoint(x: 930, y: 512), CGPoint(x: 930, y: 820), CGPoint(x: 930, y: 755)),
                (CGPoint(x: 875, y: 149), CGPoint(x: 930, y: 269), CGPoint(x: 930, y: 204)),
                (CGPoint(x: 512, y: 94), CGPoint(x: 820, y: 94), CGPoint(x: 755, y: 94))
            ]
            for (end, first, second) in curves {
                tile.addCurve(to: end, control1: first, control2: second)
            }
            tile.closeSubpath()
        }
        var shadowOffset = CGAffineTransform(translationX: 0, y: 12)
        fill(outline.copy(using: &shadowOffset)!, color(0x0E1012, opacity: 0.24, space: colorSpace))
        let bounds = outline.boundingBoxOfPath
        let topLeft = CGPoint(x: bounds.minX, y: bounds.minY)
        shade(outline, [0xA7AEB4, 0x858D94, 0x626B74], start: topLeft,
              end: CGPoint(x: bounds.minX + bounds.width * 0.65, y: bounds.maxY),
              locations: [0, 0.54, 1], sourceSpace: colorSpace)

        let edge = outline.copy(strokingWithWidth: 8, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
        shade(edge, [0xC3C9CE, 0x949DA4, 0x4E5861], start: topLeft,
              end: CGPoint(x: bounds.minX + bounds.width * 0.6, y: bounds.maxY),
              locations: [0, 0.45, 1], sourceSpace: colorSpace)
    }

    func wheel(center: CGPoint, radius: CGFloat, isolated: Bool) {
        let rim = circle(center, radius)
        shadow(rim, offset: radius * 0.045, blur: radius * 0.085, opacity: 0.61, fillColor: 0x171B1F)
        shade(rim, [0x737B82, 0x343A40, 0x1B1F23, 0x444B52])
        stroke(rim, color(0x191C20), radius * 0.009)

        let grip = path { ring in
            for index in 0..<112 {
                let angle = CGFloat(index) * 2 * .pi / 112
                let horizontal = cos(angle)
                let vertical = sin(angle)
                ring.move(to: CGPoint(x: center.x + horizontal * radius * 0.951,
                                      y: center.y + vertical * radius * 0.951))
                ring.addLine(to: CGPoint(x: center.x + horizontal * radius * 0.993,
                                         y: center.y + vertical * radius * 0.993))
            }
        }
        stroke(grip, color(0x121517, opacity: 0.65), radius * 0.015)
        let faceEdge = circle(center, radius * 0.944)
        shade(faceEdge, [0xB2BAC1, 0x50585F, 0x272C31, 0x535D65])
        let face = circle(center, radius * 0.93)
        shade(face, isolated ? [0x525A61, 0x363D44, 0x242A30] : [0x4A5259, 0x31383D, 0x242A2F])

        let thumb = CGPoint(x: center.x, y: center.y - radius * 0.528)
        shade(circle(thumb, radius * 0.214), [0x1A1E22, 0x2D343A, 0x7F8992])
        radial(circle(thumb, radius * 0.202), [0x747E87, 0x444E57, 0x242A30, 0x181C20],
               start: CGPoint(x: thumb.x - radius * 0.095, y: thumb.y + radius * 0.15),
               end: thumb, radius: radius * 0.225)
    }

    func device() {
        context.saveGState()
        defer { context.restoreGState() }
        // Device drawing and reference photo share a 528 by 583 top view.
        context.translateBy(x: 512, y: 508)
        context.scaleBy(x: 1.24, y: 1.24)
        context.translateBy(x: -264, y: -291.5)

        let housing = path { body in
            body.move(to: CGPoint(x: 58, y: 2))
            body.addLine(to: CGPoint(x: 470, y: 2))
            body.addQuadCurve(to: CGPoint(x: 515, y: 53), control: CGPoint(x: 515, y: 3))
            body.addLine(to: CGPoint(x: 515, y: 523))
            body.addQuadCurve(to: CGPoint(x: 467, y: 581), control: CGPoint(x: 515, y: 582))
            body.addLine(to: CGPoint(x: 61, y: 581))
            body.addQuadCurve(to: CGPoint(x: 13, y: 523), control: CGPoint(x: 13, y: 582))
            body.addLine(to: CGPoint(x: 13, y: 53))
            body.addQuadCurve(to: CGPoint(x: 58, y: 2), control: CGPoint(x: 13, y: 3))
            body.closeSubpath()
        }
        shadow(housing, offset: 11, blur: 23, opacity: 0.5, fillColor: 0x262C31)

        for x in [2.0, 514.0] {
            for y in [172.0, 306.0] {
                let key = rounded(CGRect(x: x, y: y, width: 12, height: 120), 3)
                shade(key, [0x656E76, 0x32383D, 0x22262B])
                stroke(key, color(0x20252A), 1.6)
            }
        }

        shade(housing, [0x596168, 0x383F45, 0x272D32])
        stroke(housing, color(0x1C2125), 2.5)
        context.saveGState()
        context.addPath(housing)
        context.clip()
        let faceHighlight = path { line in
            line.move(to: CGPoint(x: 15, y: 169))
            line.addLine(to: CGPoint(x: 512, y: 169))
        }
        stroke(faceHighlight, color(0x7A838B, opacity: 0.58), 1.5)
        context.restoreGState()

        let cornerKey = path { key in
            key.move(to: CGPoint(x: 176, y: 10))
            key.addLine(to: CGPoint(x: 58, y: 10))
            key.addQuadCurve(to: CGPoint(x: 20, y: 55), control: CGPoint(x: 20, y: 10))
            key.addLine(to: CGPoint(x: 20, y: 157))
            key.addLine(to: CGPoint(x: 176, y: 157))
            key.closeSubpath()
        }
        var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 528, ty: 0)
        let keys = [cornerKey,
                    rounded(CGRect(x: 181, y: 10, width: 166, height: 147), 3),
                    cornerKey.copy(using: &mirror)!]
        for key in keys {
            shade(key, [0x70787E, 0x555D63, 0x434A50, 0x272D31])
            stroke(key, color(0x22262A), 2.4)
        }
        let ridge = rounded(CGRect(x: 231, y: 28, width: 66, height: 8), 4)
        shade(ridge, [0x9DA5AB, 0x525A60, 0x262B30])
        stroke(ridge, color(0x24282C), 1)

        let indicator = circle(CGPoint(x: 403, y: 196), 6.6)
        shade(indicator, [0xE1E8EC, 0xB2BCC4, 0x717C86])
        stroke(indicator, color(0x21272B), 1.8)
        wheel(center: CGPoint(x: 264, y: 370), radius: 157, isolated: false)
    }
}

func render(_ design: IconDesign) -> CGImage {
    let context = bitmap(width: 1024, height: 1024)
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)
    let drawing = IconDrawing(context: context)
    drawing.tile()
    switch design {
    case .device: drawing.device()
    case .dial: drawing.wheel(center: CGPoint(x: 512, y: 506), radius: 338, isolated: true)
    }
    return context.makeImage()!
}

func png(_ image: CGImage) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

func resized(_ image: CGImage, to size: Int) -> CGImage {
    if size == image.width { return image }
    let context = bitmap(width: size, height: size)
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context.makeImage()!
}

func chunk(_ type: String, _ payload: Data) -> Data {
    var result = Data(type.utf8)
    var length = UInt32(8 + payload.count).bigEndian
    withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
    result.append(payload)
    return result
}

func iconFamily(_ image: CGImage) -> Data {
    // PNG entries for the standard and Retina Finder and Dock icon sizes.
    let entries = [("icp4", 16), ("icp5", 32), ("ic11", 32), ("ic12", 64), ("ic07", 128),
                   ("ic08", 256), ("ic13", 256), ("ic09", 512), ("ic14", 512), ("ic10", 1024)]
    var images: [Int: Data] = [:]
    var family = Data()
    for (type, size) in entries {
        let data = images[size] ?? png(resized(image, to: size))
        images[size] = data
        family.append(chunk(type, data))
    }
    return chunk("icns", family)
}

func comparison(_ icons: [(IconDesign, CGImage)]) -> CGImage {
    let context = bitmap(width: 960, height: 540)
    context.setFillColor(color(0xF2F4F7))
    context.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
    context.interpolationQuality = .high
    for (index, item) in icons.enumerated() {
        let left = CGFloat(32 + index * 448)
        context.draw(item.1, in: CGRect(x: left, y: 69, width: 448, height: 448))
        let font = CTFontCreateWithName("Helvetica Neue" as CFString, 24, nil)
        let title = NSAttributedString(string: item.0.title, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(0x29323A)
        ])
        let line = CTLineCreateWithAttributedString(title)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: left + 224 - width / 2, y: 45)
        CTLineDraw(line, context)
    }
    return context.makeImage()!
}

if let output = CommandLine.arguments.dropFirst().first {
    // Keep the original one-argument entry point for a standalone PNG.
    try png(render(.device)).write(to: URL(fileURLWithPath: output), options: .atomic)
} else {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let resources = repository.appendingPathComponent("Resources", isDirectory: true)
    let output = repository.appendingPathComponent("build", isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let icons = [IconDesign.device, .dial].map { ($0, render($0)) }
    for (design, image) in icons {
        try iconFamily(image).write(to: resources.appendingPathComponent("\(design.resource).icns"), options: .atomic)
    }
    try png(comparison(icons)).write(to: output.appendingPathComponent("dial-oss-icon-options.png"), options: .atomic)
}
