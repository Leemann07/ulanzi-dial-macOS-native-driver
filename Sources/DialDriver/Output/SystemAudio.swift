import AudioToolbox
import CoreAudio
import Foundation

/// Controls the current macOS output route, including devices that expose
/// separate channel controls in place of a main volume or mute control.
struct SystemAudio {
    private let device: AudioDeviceID

    static func perform(_ action: MediaKey) -> Bool {
        guard action == .volumeUp || action == .volumeDown || action == .mute else { return false }
        let output = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        guard let device = read(on: AudioObjectID(kAudioObjectSystemObject), at: output, initial: AudioDeviceID(0)),
              device != kAudioObjectUnknown else { return false }

        let audio = SystemAudio(device: device)
        let step: Float32 = 1 / 16
        switch action {
        case .volumeUp: return audio.stepVolume(by: step)
        case .volumeDown: return audio.stepVolume(by: -step)
        case .mute: return audio.toggleMute()
        default: return false
        }
    }

    private func stepVolume(by step: Float32) -> Bool {
        let virtual = control(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, initial: Float32(0))
        if let virtual, applyVolumeStep(step, to: [virtual]) { return true }

        let physical = controls(kAudioDevicePropertyVolumeScalar, initial: Float32(0))
        return applyVolumeStep(step, to: physical)
    }

    private func applyVolumeStep(_ step: Float32, to controls: [Control<Float32>]) -> Bool {
        guard let peak = controls.map(\.value).max() else { return false }
        let target = min(1, max(0, peak + step))
        var handled = false
        for control in controls {
            // Keep the relative channel levels when only per-channel volume is available.
            let level = peak > 0 ? (control.value / peak) * target : target
            if write(level, at: control.address) { handled = true }
        }
        if handled && target > 0 {
            for mute in controlsForMute() where mute.value != 0 {
                _ = write(UInt32(0), at: mute.address)
            }
        }
        return handled
    }

    private func toggleMute() -> Bool {
        let controls = controlsForMute()
        let muted: UInt32 = controls.allSatisfy { $0.value != 0 } ? 0 : 1
        var handled = false
        for control in controls {
            if write(muted, at: control.address) { handled = true }
        }
        return handled
    }

    private func controlsForMute() -> [Control<UInt32>] {
        controls(kAudioDevicePropertyMute, initial: UInt32(0))
    }

    private struct Control<Value> {
        let address: AudioObjectPropertyAddress
        let value: Value
    }

    private func controls<Value>(_ selector: AudioObjectPropertySelector, initial: Value) -> [Control<Value>] {
        if let main = control(selector, initial: initial) { return [main] }
        let count = outputChannelCount()
        guard count > 0 else { return [] }
        return (1...count).compactMap { control(selector, element: $0, initial: initial) }
    }

    private func control<Value>(
        _ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        initial: Value
    ) -> Control<Value>? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: element)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue,
              let value = Self.read(on: device, at: address, initial: initial) else { return nil }
        return Control(address: address, value: value)
    }

    private func outputChannelCount() -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let data = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { data.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, data) == noErr else { return 0 }
        let buffers = UnsafeMutableAudioBufferListPointer(data.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + $1.mNumberChannels }
    }

    private static func read<Value>(
        on object: AudioObjectID, at property: AudioObjectPropertyAddress, initial: Value
    ) -> Value? {
        var address = property
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutableBytes(of: &value) { bytes in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, bytes.baseAddress!)
        }
        return status == noErr && size == MemoryLayout<Value>.size ? value : nil
    }

    private func write<Value>(_ value: Value, at property: AudioObjectPropertyAddress) -> Bool {
        var address = property
        return withUnsafeBytes(of: value) { bytes in
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(bytes.count), bytes.baseAddress!) == noErr
        }
    }
}
