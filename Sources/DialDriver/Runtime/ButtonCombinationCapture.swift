struct ButtonCombinationCapture {
    private var pressed: Set<D100HControl> = []
    private(set) var combination: ButtonCombination?

    mutating func receive(_ event: D100HEvent) {
        guard combination == nil else { return }
        let control = event.control
        if control.supportsHold {
            switch event.phase {
            case .down: pressed.insert(control)
            case .up:
                if pressed.contains(control), pressed.count >= 2 {
                    combination = ButtonCombination(buttons: pressed)
                }
                pressed.remove(control)
            case .step: break
            }
        } else if !pressed.isEmpty,
                  (control == .dialPress && event.phase == .down) || (control.isRotation && event.phase == .step) {
            combination = ButtonCombination(buttons: pressed, dial: control)
        }
    }

    mutating func clearPressedButtons() { pressed.removeAll() }

    mutating func takeCombination() -> ButtonCombination? {
        defer { combination = nil }
        return combination
    }
}
