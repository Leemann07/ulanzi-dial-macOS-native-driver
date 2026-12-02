enum ButtonRepeatMode: Codable, Equatable {
    case once
    case hold
    case interval(milliseconds: Int)

    static let intervalRange = 17...10_000
    static let defaultInterval = 120
}
