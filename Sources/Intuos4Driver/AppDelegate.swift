import AppKit
import IntuosCore
import IOKit.hid
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = TabletMonitor()
    private var sessions: [TabletSession] = []
    private var failures: [String: String] = [:]
    private let settings = SettingsModel()
    private lazy var settingsWindow = SettingsWindow(model: settings)
    private var statusItem: NSStatusItem!
    private var retry: Timer?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Intuos4")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        settings.onChange = { [weak self] config in
            self?.sessions.forEach { $0.apply(config.profile(for: $0.device.model)) }
        }
        settings.onTestDisplays = { [weak self] brightness in
            self?.sessions.forEach { $0.testDisplays(brightness) }
        }
        settings.load()
        NSApp.mainMenu = SettingsWindow.mainMenu()
        monitor.onConnect = { [weak self] _ in self?.startSessions() }
        monitor.onDisconnect = { [weak self] device in
            self?.sessions.first { $0.device === device }?.releaseAll()
            self?.sessions.removeAll { $0.device === device }
            self?.failures[device.model.name] = nil
            self?.updateActive()
        }
        monitor.start()

        if !hasPermissions {
            CGRequestPostEventAccess()
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        // Picks the tablet up once permission is granted, or after a failed open.
        retry = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.startSessions() }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.sessions.forEach { $0.displaysChanged() } } }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.sessions.forEach { $0.wake() } } }

        // `kill` and Ctrl-C must also hand the tablet back as a mouse.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        settings.flush()
        for session in sessions {
            session.releaseAll()
            session.device.close()
        }
    }

    private var hasPermissions: Bool {
        CGPreflightPostEventAccess() && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// Without permission the tablet stays a plain mouse rather than going dead.
    private func startSessions() {
        guard CGPreflightPostEventAccess() else { return }
        for device in monitor.devices where !device.isOpen {
            let result = device.open()
            if result == kIOReturnSuccess {
                failures[device.model.name] = nil
                sessions.append(TabletSession(device: device, profile: settings.config.profile(for: device.model)))
                updateActive()
            } else {
                failures[device.model.name] = String(format: "could not open (0x%08x)", UInt32(bitPattern: result))
            }
        }
    }

    private func updateActive() { settings.active = Set(sessions.map(\.device.model.name)) }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if monitor.devices.isEmpty { menu.addItem(label("No tablet connected")) }
        for device in monitor.devices {
            let state = device.isOpen ? "active" : failures[device.model.name] ?? "waiting for permission"
            menu.addItem(label("\(device.model.name): \(state)"))
        }
        if let configProblem = settings.problem { menu.addItem(label("⚠️ \(configProblem)")) }
        menu.addItem(.separator())
        if !CGPreflightPostEventAccess() {
            menu.addItem(item("Allow Accessibility…", #selector(openAccessibility)))
        }
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            menu.addItem(item("Allow Input Monitoring…", #selector(openInputMonitoring)))
        }
        menu.addItem(item("Settings…", #selector(openSettings)))
        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func label(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openAccessibility() { openPrivacy("Privacy_Accessibility") }
    @objc private func openInputMonitoring() { openPrivacy("Privacy_ListenEvent") }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    @objc private func openSettings() { settingsWindow.show() }

    /// Opening the app again while it runs shows its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
