import AppKit
import SwiftUI

struct DocumentationScreenshot {
    let filename: String
    let size: NSSize
    let title: String
    let content: AnyView
}

private let screenshotScale = 2

private enum ScreenshotRenderer: String {
    case appKit = "appkit"
    case native
}

@MainActor
private func capture(
    _ screenshot: DocumentationScreenshot, in directory: URL, defaults: UserDefaults, renderer: ScreenshotRenderer
) throws {
    let size = screenshot.size
    let filename = screenshot.filename
    let controller = NSHostingController(rootView: screenshot.content
        .defaultAppStorage(defaults)
        .environment(\.colorScheme, .light)
        .accentColor(.blue)
        .frame(width: size.width, height: size.height))
    controller.sizingOptions = []
    let frameRect = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: frameRect, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
    controller.view.frame = frameRect
    window.contentViewController = controller
    window.contentMinSize = size
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    window.title = screenshot.title
    window.hasShadow = true
    window.setContentSize(size)
    window.center()
    defer { window.close() }

    // Let SwiftUI lay out native controls, its tables and the device canvases.
    if renderer == .native {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    } else {
        window.order(.below, relativeTo: 0)
        window.makeKey()
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    var frame = controller.view
    while let superview = frame.superview { frame = superview }
    frame.layoutSubtreeIfNeeded()
    window.display()

    let bounds = frame.bounds
    let width = Int(bounds.width * CGFloat(screenshotScale))
    let height = Int(bounds.height * CGFloat(screenshotScale))
    let output = directory.appendingPathComponent(filename)
    guard bounds.width >= size.width, bounds.height >= size.height else { throw CaptureError.bitmap(filename) }
    if renderer == .native {
        guard window.backingScaleFactor >= CGFloat(screenshotScale) else {
            throw CaptureError.native("The demo window is on a display below 2× scale.")
        }
        let png = try nativeWindowCapture(window, minimumWidth: width, minimumHeight: height)
        try png.write(to: output, options: .atomic)
        print("Captured \(filename) with macOS window capture.")
        return
    }

    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw CaptureError.bitmap(filename) }
    bitmap.size = bounds.size
    frame.cacheDisplay(in: bounds, to: bitmap)
    guard let image = bitmap.cgImage, let framed = windowWithShadow(image),
          let png = framed.representation(using: .png, properties: [:]), png.count >= 10_000 else {
        throw CaptureError.bitmap(filename)
    }
    try png.write(to: output, options: .atomic)
    print("Captured \(filename) with the 2× AppKit window renderer.")
}

@MainActor
private func nativeWindowCapture(_ window: NSWindow, minimumWidth: Int, minimumHeight: Int) throws -> Data {
    guard window.windowNumber > 0 else { throw CaptureError.native("The demo window is not visible.") }
    // screencapture requires a visible destination outside the hidden build directory.
    let temporary = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appendingPathComponent("Dial-OSS-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: temporary) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    // Capture the demo window and its native shadow by window ID.
    process.arguments = ["-x", "-a", "-T0", "-tpng", "-l\(window.windowNumber)", temporary.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw CaptureError.native("screencapture exited with status \(process.terminationStatus).")
    }
    let image = try Data(contentsOf: temporary)
    guard let bitmap = NSBitmapImageRep(data: image) else {
        throw CaptureError.native("screencapture did not return a readable PNG.")
    }
    guard image.count >= 10_000, bitmap.hasAlpha,
          bitmap.pixelsWide > minimumWidth, bitmap.pixelsHigh > minimumHeight,
          bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0 else {
        throw CaptureError.native("screencapture returned an unexpected bitmap (\(bitmap.pixelsWide)×\(bitmap.pixelsHigh)).")
    }
    return image
}

private func windowWithShadow(_ image: CGImage) -> NSBitmapImageRep? {
    // Extend the canvas without scaling the cached Retina window.
    let horizontalPadding = 48 * screenshotScale
    let topPadding = 42 * screenshotScale
    let bottomPadding = 58 * screenshotScale
    let width = image.width + 2 * horizontalPadding
    let height = image.height + topPadding + bottomPadding
    let window = CGRect(x: horizontalPadding, y: bottomPadding, width: image.width, height: image.height)
    let radius = CGFloat(screenshotScale) * 17
    let outline = CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil)
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    context.setShadow(offset: CGSize(width: 0, height: -18), blur: 42, color: CGColor(gray: 0, alpha: 0.34))
    context.addPath(outline)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.addPath(outline)
    context.clip()
    context.interpolationQuality = .none
    context.draw(image, in: window)
    context.addPath(outline)
    context.setStrokeColor(CGColor(gray: 0, alpha: 0.20))
    context.setLineWidth(2)
    context.strokePath()
    guard let framed = context.makeImage() else { return nil }
    let bitmap = NSBitmapImageRep(cgImage: framed)
    bitmap.size = NSSize(width: width / screenshotScale, height: height / screenshotScale)
    return bitmap
}

@MainActor
private func captureScreenshots(in directory: URL, renderer: ScreenshotRenderer) throws {
    let suite = "io.github.clementmouchet.dial-oss.screenshots.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { throw CaptureError.preferences }
    defer { defaults.removePersistentDomain(forName: suite) }

    if renderer == .native {
        guard (NSScreen.main?.backingScaleFactor ?? 1) >= CGFloat(screenshotScale),
              CGPreflightScreenCaptureAccess() else {
            throw CaptureError.native("macOS window capture requires existing Screen Recording access and a 2× display.")
        }
    }
    let previousApp = renderer == .native ? NSWorkspace.shared.frontmostApplication : nil
    defer { previousApp?.activate() }

    let screenshots = try settingsDocumentationScreenshots() + editorDocumentationScreenshots()
    let filenames = screenshots.map(\.filename)
    guard !filenames.isEmpty, Set(filenames).count == filenames.count,
          filenames.allSatisfy({ $0.hasSuffix(".png") && !$0.contains("/") }) else {
        throw CaptureError.fixtures
    }
    for screenshot in screenshots {
        try capture(screenshot, in: directory, defaults: defaults, renderer: renderer)
    }
}

private enum CaptureError: LocalizedError {
    case preferences
    case fixtures
    case bitmap(String)
    case native(String)

    var errorDescription: String? {
        switch self {
        case .preferences: "Could not create isolated screenshot preferences."
        case .fixtures: "The screenshot fixtures must use distinct PNG filenames."
        case .bitmap(let filename): "Could not render \(filename)."
        case .native(let reason): reason
        }
    }
}

@main
struct DocumentationScreenshotCommand {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3, let renderer = ScreenshotRenderer(rawValue: arguments[2]) else {
            FileHandle.standardError.write(Data("Usage: capture <staging-directory> <appkit|native>\n".utf8))
            exit(EXIT_FAILURE)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        do {
            let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
            try captureScreenshots(in: directory, renderer: renderer)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
