import Foundation

enum VirtualShuttleOverlayAppearance: String, CaseIterable {
    case clear
    case tinted
    case classic

    static var supportsLiquidGlass: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    init(storedValue: String?, supportsLiquidGlass: Bool = Self.supportsLiquidGlass) {
        self = supportsLiquidGlass ? (storedValue.flatMap(Self.init(rawValue:)) ?? .clear) : .classic
    }

    var title: String {
        switch self {
        case .clear: String(localized: "Clear Glass", comment: "Virtual Shuttle overlay appearance option.")
        case .tinted: String(localized: "Tinted Glass", comment: "Virtual Shuttle overlay appearance option.")
        case .classic: String(localized: "Classic", comment: "Original Virtual Shuttle overlay appearance option.")
        }
    }
}
