import Foundation
import IntuosCore
import IOKit.hid

/// One connected tablet: opens it, switches it to tablet mode and delivers events.
final class TabletDevice {
    let model: TabletModel
    let hid: IOHIDDevice
    var onEvent: ((TabletEvent) -> Void)?

    private var decoder = PacketDecoder()
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private(set) var isOpen = false

    init(model: TabletModel, hid: IOHIDDevice) {
        self.model = model
        self.hid = hid
    }

    deinit { buffer.deallocate() }

    func open() -> IOReturn {
        // Take the tablet exclusively when macOS allows it, so its mouse
        // emulation cannot fight with this driver. Sharing it works too.
        var result = IOHIDDeviceOpen(hid, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        if result != kIOReturnSuccess {
            result = IOHIDDeviceOpen(hid, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        guard result == kIOReturnSuccess else { return result }
        isOpen = true
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(hid, buffer, 64, { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess else { return }
            let device = Unmanaged<TabletDevice>.fromOpaque(context).takeUnretainedValue()
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            for event in device.decoder.decode(bytes) { device.onEvent?(event) }
        }, context)
        result = enterTabletMode()
        if result != kIOReturnSuccess { close() }
        return result
    }

    /// Also needed after sleep, when the tablet may have lost power.
    @discardableResult
    func enterTabletMode() -> IOReturn {
        decoder.reset()
        var result = kIOReturnError
        for _ in 0..<5 {
            result = send(TabletCommand.tabletMode)
            if result == kIOReturnSuccess { break }
            usleep(20_000)
        }
        return result
    }

    @discardableResult
    func setRingLED(_ index: Int) -> IOReturn { send(TabletCommand.ringLED(index)) }

    @discardableResult
    func setKeyLabel(_ key: Int, _ text: String, rotated: Bool) -> IOReturn {
        setKeyImage(key, pixels: KeyLabel.render(text, rotated: rotated))
    }

    @discardableResult
    func setKeyImage(_ key: Int, pixels: [UInt8]) -> IOReturn {
        var result = kIOReturnSuccess
        for report in TabletCommand.keyImage(key, pixels: pixels) {
            let sent = send(report)
            if sent != kIOReturnSuccess { result = sent }
        }
        return result
    }

    /// Hands the tablet back to macOS as a plain mouse.
    func close() {
        guard isOpen else { return }
        isOpen = false
        _ = send(TabletCommand.mouseMode)
        detach()
    }

    /// For a tablet that was unplugged: there is nothing left to talk to.
    func detach() {
        isOpen = false
        IOHIDDeviceRegisterInputReportCallback(hid, buffer, 64, nil, nil)
        IOHIDDeviceClose(hid, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func send(_ report: [UInt8]) -> IOReturn {
        IOHIDDeviceSetReport(hid, kIOHIDReportTypeFeature, CFIndex(report[0]), report, report.count)
    }
}

/// Watches for supported tablets being plugged in and unplugged.
final class TabletMonitor {
    var onConnect: ((TabletDevice) -> Void)?
    var onDisconnect: ((TabletDevice) -> Void)?
    private(set) var devices: [TabletDevice] = []
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    func start() {
        let matches = TabletModel.all.map {
            [kIOHIDVendorIDKey: TabletModel.vendorID, kIOHIDProductIDKey: $0.productID]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, hid in
            Unmanaged<TabletMonitor>.fromOpaque(context!).takeUnretainedValue().added(hid)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, hid in
            Unmanaged<TabletMonitor>.fromOpaque(context!).takeUnretainedValue().removed(hid)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func added(_ hid: IOHIDDevice) {
        guard !devices.contains(where: { $0.hid === hid }),
              let id = IOHIDDeviceGetProperty(hid, kIOHIDProductIDKey as CFString) as? Int,
              let model = TabletModel.find(productID: id) else { return }
        let device = TabletDevice(model: model, hid: hid)
        devices.append(device)
        onConnect?(device)
    }

    private func removed(_ hid: IOHIDDevice) {
        guard let index = devices.firstIndex(where: { $0.hid === hid }) else { return }
        let device = devices.remove(at: index)
        onDisconnect?(device)
        device.detach()
    }
}
