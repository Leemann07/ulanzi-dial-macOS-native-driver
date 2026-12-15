import Foundation
import IOKit.hid
import OSLog

/// The Dual-Mode D100H has a dedicated, unnumbered vendor interface alongside its keyboard and mouse.
@MainActor
final class D100HUSBHID: D100HUSBInterface {
    private static let mode = CFRunLoopMode.commonModes.rawValue
    private static let size = D100HTransport.usb.packetSize
    private static let options = IOOptionBits(kIOHIDOptionsTypeNone)
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "DialOSS", category: "USB")
    private let output = DispatchQueue(label: "DialOSS.USBOutput", qos: .userInitiated)
    private var manager: IOHIDManager?
    private var connection: Connection?
    private var writing = false

    // The output queue retains the original handle until the last write and close have completed.
    // Only the immutable device reference crosses queues. Callbacks and the input buffer stay on main.
    private final class Connection: @unchecked Sendable {
        let device: IOHIDDevice
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: D100HTransport.usb.packetSize)
        @MainActor weak var owner: D100HUSBHID?

        init(_ device: IOHIDDevice) { self.device = device }
        deinit { buffer.deallocate() }
    }

    var onAttach: (() -> Void)?
    var onDetach: (() -> Void)?
    var onReport: ((Data) -> Void)?
    var onWriteComplete: ((Bool) -> Void)?

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        let matching: [String: Any] = [
            kIOHIDTransportKey: "USB", kIOHIDVendorIDKey: 0xfff1, kIOHIDProductIDKey: 0x00de,
            kIOHIDDeviceUsagePageKey: 0xfffe, kIOHIDDeviceUsageKey: 1
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, device in
            guard result == kIOReturnSuccess, let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<D100HUSBHID>.fromOpaque(context).takeUnretainedValue().attach(device)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<D100HUSBHID>.fromOpaque(context).takeUnretainedValue().removed(device)
            }
        }, context)
        let result = IOHIDManagerOpen(manager, Self.options)
        guard result == kIOReturnSuccess else {
            log.error("Unable to monitor the D100H USB interface (\(result)).")
            return
        }
        self.manager = manager
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), Self.mode)
        openAttachedDevice()
    }

    func stop() {
        guard let manager else { return }
        self.manager = nil
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), Self.mode)
        IOHIDManagerClose(manager, Self.options)
        close()
    }

    private func openAttachedDevice() {
        guard let manager, let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return }
        for device in devices where connection == nil { attach(device) }
    }

    private func attach(_ device: IOHIDDevice) {
        guard manager != nil, connection == nil, IOHIDDeviceConformsTo(device, 0xfffe, 1),
              IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int == Self.size,
              IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int == Self.size else { return }

        let result = IOHIDDeviceOpen(device, Self.options)
        guard result == kIOReturnSuccess else {
            log.error("Unable to open the D100H USB interface (\(result)).")
            return
        }
        let link = Connection(device)
        link.owner = self
        connection = link
        IOHIDDeviceRegisterInputReportCallback(device, link.buffer, Self.size, {
            context, result, _, type, id, report, count in
            guard result == kIOReturnSuccess, type == kIOHIDReportTypeInput, id == 0,
                  count == D100HTransport.usb.packetSize, let context else { return }
            MainActor.assumeIsolated {
                let link = Unmanaged<Connection>.fromOpaque(context).takeUnretainedValue()
                guard let owner = link.owner, owner.connection === link else { return }
                owner.onReport?(Data(bytes: report, count: count))
            }
        }, Unmanaged.passUnretained(link).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), Self.mode)
        onAttach?()
    }

    private func removed(_ device: IOHIDDevice) {
        guard connection?.device === device else { return }
        close()
        onDetach?()
        openAttachedDevice()
    }

    private func close() {
        guard let link = connection else { return }
        connection = nil
        writing = false
        link.owner = nil
        IOHIDDeviceUnscheduleFromRunLoop(link.device, CFRunLoopGetMain(), Self.mode)
        IOHIDDeviceRegisterInputReportCallback(link.device, link.buffer, Self.size, nil, nil)
        let options = Self.options
        output.async { IOHIDDeviceClose(link.device, options) }
    }

    func write(_ report: Data) -> Bool {
        guard !writing, let link = connection, report.count == Self.size else { return false }
        writing = true
        // SetReport is synchronous. Keep one write in flight and resume queued work on the main run loop.
        output.async { [weak self] in
            let result = report.withUnsafeBytes { bytes in
                IOHIDDeviceSetReport(link.device, kIOHIDReportTypeOutput, 0,
                                     bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count)
            }
            DispatchQueue.main.async {
                guard let self, self.connection === link else { return }
                self.writing = false
                self.onWriteComplete?(result == kIOReturnSuccess)
            }
        }
        return true
    }
}
