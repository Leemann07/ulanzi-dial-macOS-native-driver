import AppKit

@MainActor
enum AppIconChoice: String, CaseIterable {
    case dial
    case device

    var title: String {
        switch self {
        case .device: "D100H"
        case .dial: String(localized: "Dial Only", comment: "Icon choice that shows only the dial.")
        }
    }

    var image: NSImage? {
        switch self {
        case .device: Self.deviceImage
        case .dial: Self.dialImage
        }
    }

    private static let deviceImage = load("AppIcon")
    private static let dialImage = load("AppIconDial")

    private static func load(_ resource: String) -> NSImage? {
        Bundle.main.url(forResource: resource, withExtension: "icns").flatMap(NSImage.init(contentsOf:))
    }
}
