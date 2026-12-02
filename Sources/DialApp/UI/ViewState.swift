import SwiftUI

// Use the property wrapper when the SDK also exports a State macro.
typealias ViewState<Value> = SwiftUI.State<Value>
