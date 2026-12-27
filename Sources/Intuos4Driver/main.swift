import AppKit
import IntuosCore

/// `--probe [seconds]` prints what the tablet sends without moving the pointer.
func probe(seconds: Double) -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    let monitor = TabletMonitor()
    monitor.onConnect = { device in
        let result = device.open()
        print("\(device.model.name): open", String(format: "0x%08x", UInt32(bitPattern: result)))
        device.onEvent = { print($0) }
        guard result == kIOReturnSuccess else { return }
        print("ring LED:", String(format: "0x%08x", UInt32(bitPattern: device.setRingLED(0))))
        if device.model.hasKeyDisplays {
            for key in 0..<device.model.expressKeyCount {
                let sent = device.setKeyLabel(key, "Key \(key + 1)", rotated: false)
                print("label \(key + 1):", String(format: "0x%08x", UInt32(bitPattern: sent)))
            }
        }
    }
    monitor.start()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    if monitor.devices.isEmpty { print("No supported tablet found") }
    monitor.devices.forEach { $0.close() }
    exit(monitor.devices.isEmpty ? 1 : 0)
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--probe") {
    probe(seconds: arguments.dropFirst(index + 1).first.flatMap(Double.init) ?? 20)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
