import AppKit
import IntuosCore

/// Turns one tablet's events into macOS pointer, tablet and keyboard events.
final class TabletSession {
    let device: TabletDevice
    private let source = CGEventSource(stateID: .hidSystemState)
    private var profile: Profile
    private var mapping: AreaMapping
    private var curve: PressureCurve
    private var ring: RingTracker

    private var position = CGPoint.zero
    private var pen = PenSample()
    private var pressure = 0.0
    private var isTouching = false
    private var buttonsDown: Set<MouseButton> = []
    private var penButtons = [false, false]
    private var mouseButtons: [MouseButton: Bool] = [:]
    private var lastMouse: MouseSample?
    private var pad = PadSample()
    private var ringMode = 0
    /// Counted because two buttons may hold the same modifier.
    private var heldModifiers: [Modifiers: Int] = [:]
    /// What each held control pressed, so releasing undoes exactly that.
    private var held: [String: Action] = [:]
    private var lastClick: (button: MouseButton, time: TimeInterval, point: CGPoint, count: Int)?

    init(device: TabletDevice, profile: Profile) {
        self.device = device
        self.profile = profile
        mapping = Self.mapping(device.model, profile)
        curve = PressureCurve(threshold: profile.tipThreshold, gamma: profile.pressureGamma)
        ring = RingTracker(unitsPerStep: profile.ringUnitsPerStep)
        device.onEvent = { [weak self] in self?.handle($0) }
        updateLights()
    }

    func apply(_ profile: Profile) {
        // Nothing is released here: the pen may be dragging a slider in the
        // settings window, and `held` still knows how to undo what is pressed.
        let old = self.profile
        self.profile = profile
        curve = PressureCurve(threshold: profile.tipThreshold, gamma: profile.pressureGamma)
        ring = RingTracker(unitsPerStep: profile.ringUnitsPerStep)
        if ringMode >= max(1, profile.ringModes.count) {
            ringMode = 0
            device.setRingLED(0)
        }
        if old.expressKeys.map(\.label) != profile.expressKeys.map(\.label) || old.leftHanded != profile.leftHanded {
            updateLights()
        }
        displaysChanged()
    }

    func displaysChanged() { mapping = Self.mapping(device.model, profile) }

    func wake() {
        releaseAll()
        device.enterTabletMode()
        updateLights()
    }

    /// Fills every key display with one brightness, or restores the labels.
    func testDisplays(_ brightness: UInt8?) {
        guard device.model.hasKeyDisplays else { return }
        guard let brightness else { return updateLights() }
        let pixels = [UInt8](repeating: brightness, count: KeyLabel.width * KeyLabel.height)
        for index in 0..<device.model.expressKeyCount { device.setKeyImage(index, pixels: pixels) }
    }

    /// The ring LED and, on the PTK-840, the label next to each ExpressKey.
    private func updateLights() {
        var result = device.setRingLED(ringMode)
        if device.model.hasKeyDisplays {
            for index in 0..<device.model.expressKeyCount {
                let label = profile.expressKeys.indices.contains(index) ? profile.expressKeys[index].label : nil
                let sent = device.setKeyLabel(index, label ?? "", rotated: profile.leftHanded)
                if sent != kIOReturnSuccess { result = sent }
            }
        }
        if result != kIOReturnSuccess {
            NSLog("Intuos4Driver: could not update the lights (0x%08x)", UInt32(bitPattern: result))
        }
    }

    /// Never leave a button or modifier stuck when the tablet goes away.
    func releaseAll() {
        for control in Array(held.keys) { release(control) }
        isTouching = false
        pressure = 0
        for button in buttonsDown { setButton(button, down: false) }
        penButtons = [false, false]
        mouseButtons = [:]
        lastMouse = nil
        pad = PadSample()
    }

    private static func mapping(_ model: TabletModel, _ profile: Profile) -> AreaMapping {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        var screen = CGDisplayBounds(CGMainDisplayID())
        if profile.display == "all" {
            screen = ids.reduce(CGRect.null) { $0.union(CGDisplayBounds($1)) }
        } else if let number = Int(profile.display), ids.indices.contains(number - 1) {
            screen = CGDisplayBounds(ids[number - 1])
        }
        if screen.isNull { screen = CGDisplayBounds(CGMainDisplayID()) }
        return AreaMapping(model: model, screen: screen,
                           keepAspectRatio: profile.keepAspectRatio, rotated: profile.leftHanded)
    }

    // MARK: Tablet events

    private func handle(_ event: TabletEvent) {
        switch event {
        case .enter(let tool): postProximity(tool, entering: true)
        case .leave(let tool): leave(tool)
        case .pen(let sample, _): handlePen(sample)
        case .mouse(let sample, _): handleMouse(sample)
        case .pad(let sample): handlePad(sample)
        }
    }

    private func leave(_ tool: Tool) {
        if isTouching {
            isTouching = false
            pressure = 0
            setButton(.left, down: false)
        }
        for (index, down) in penButtons.enumerated() where down { release("pen\(index)") }
        penButtons = [false, false]
        for (button, down) in mouseButtons where down { setButton(button, down: false) }
        mouseButtons = [:]
        lastMouse = nil
        postProximity(tool, entering: false)
    }

    private func handlePen(_ sample: PenSample) {
        pen = sample
        let old = position
        position = mapping.point(x: sample.x, y: sample.y)
        let touching = curve.isTouching(sample.pressure, wasTouching: isTouching)
        pressure = touching ? curve.apply(sample.pressure) : 0

        // Move first, so that clicks land where the pen is now.
        postMove(from: old)
        if touching != isTouching {
            isTouching = touching
            setButton(.left, down: touching)
        }
        for (index, down) in [sample.lowerButton, sample.upperButton].enumerated() where down != penButtons[index] {
            penButtons[index] = down
            if down {
                press("pen\(index)", index == 0 ? profile.lowerPenButton : profile.upperPenButton)
            } else {
                release("pen\(index)")
            }
        }
    }

    /// The Intuos4 mouse moves the pointer relatively, like any other mouse.
    private func handleMouse(_ sample: MouseSample) {
        pen = PenSample(x: sample.x, y: sample.y)
        pressure = 0
        let old = CGEvent(source: nil)?.location ?? position
        if let last = lastMouse, last.x != sample.x || last.y != sample.y {
            let sign = profile.leftHanded ? -1.0 : 1.0
            // Speed 1 moves the pointer 400 points per inch.
            let scale = sign * profile.mouseSpeed * 400 / 5080
            position = clamp(CGPoint(x: old.x + Double(sample.x - last.x) * scale,
                                     y: old.y + Double(sample.y - last.y) * scale), from: old)
            postMove(from: old)
        } else {
            position = old
        }
        lastMouse = sample
        for (button, down) in [(MouseButton.left, sample.left), (.middle, sample.middle), (.right, sample.right)]
        where down != (mouseButtons[button] ?? false) {
            mouseButtons[button] = down
            setButton(button, down: down)
        }
        if sample.wheel != 0 { scroll(sample.wheel) }
    }

    private func clamp(_ point: CGPoint, from old: CGPoint) -> CGPoint {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count > 0 { return point }
        guard CGGetDisplaysWithPoint(old, 1, &id, &count) == .success, count > 0 else { return old }
        let b = CGDisplayBounds(id)
        return CGPoint(x: min(max(point.x, b.minX), b.maxX - 1), y: min(max(point.y, b.minY), b.maxY - 1))
    }

    private func handlePad(_ sample: PadSample) {
        for index in 0..<device.model.expressKeyCount {
            let bit = UInt8(1) << UInt8(index)
            guard (sample.expressKeys ^ pad.expressKeys) & bit != 0 else { continue }
            if sample.expressKeys & bit != 0 {
                if profile.expressKeys.indices.contains(index) { press("key\(index)", profile.expressKeys[index].action) }
            } else {
                release("key\(index)")
            }
        }
        if sample.ringButton, !pad.ringButton, !profile.ringModes.isEmpty {
            ringMode = (ringMode + 1) % min(4, profile.ringModes.count)
            device.setRingLED(ringMode)
        }
        pad = sample

        let steps = ring.update(sample.ring)
        if steps != 0, profile.ringModes.indices.contains(ringMode) {
            let mode = profile.ringModes[ringMode]
            for _ in 0..<abs(steps) {
                press("ring", steps > 0 ? mode.clockwise : mode.counterclockwise)
                release("ring")
            }
        }
    }

    // MARK: Actions

    private func press(_ control: String, _ text: String) {
        guard let action = Action(text) else { return }
        held[control] = action
        switch action {
        case .none: break
        case .click(let button): setButton(button, down: true)
        case .doubleClick:
            for count in 1...2 {
                setButton(.left, down: true, clickCount: count)
                setButton(.left, down: false, clickCount: count)
            }
        case .scroll(let lines): scroll(lines * 3)
        case .key(let key, let modifiers): postKey(key, modifiers, down: true)
        }
    }

    private func release(_ control: String) {
        switch held.removeValue(forKey: control) {
        case .click(let button)?: setButton(button, down: false)
        case .key(let key, let modifiers)?: postKey(key, modifiers, down: false)
        default: break
        }
    }

    private func postKey(_ name: String?, _ modifiers: Modifiers, down: Bool) {
        guard let name else {
            // Modifiers alone are really held, so they combine with pen strokes.
            for (modifier, code, _) in KeyMap.modifierKeys where modifiers.contains(modifier) {
                let count = max(0, (heldModifiers[modifier] ?? 0) + (down ? 1 : -1))
                heldModifiers[modifier] = count
                guard count == (down ? 1 : 0),
                      let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
                else { continue }
                event.flags = heldFlags
                event.post(tap: .cghidEventTap)
            }
            return
        }
        guard let (code, extra) = KeyMap.find(name),
              let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = heldFlags.union(KeyMap.flags(for: modifiers.union(extra)))
        event.post(tap: .cghidEventTap)
    }

    private var heldFlags: CGEventFlags {
        KeyMap.flags(for: heldModifiers.reduce(into: Modifiers()) { if $1.value > 0 { $0.insert($1.key) } })
    }

    private func scroll(_ lines: Int) {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1,
                                  wheel1: Int32(lines), wheel2: 0, wheel3: 0) else { return }
        event.flags = currentFlags
        event.post(tap: .cghidEventTap)
    }

    // MARK: Pointer events

    /// Modifiers held on the keyboard or on the ExpressKeys.
    private var currentFlags: CGEventFlags {
        CGEventSource.flagsState(.combinedSessionState).union(heldFlags)
    }

    private func postMove(from old: CGPoint) {
        let type: CGEventType
        let button: MouseButton
        if buttonsDown.contains(.left) { (type, button) = (.leftMouseDragged, .left) }
        else if buttonsDown.contains(.right) { (type, button) = (.rightMouseDragged, .right) }
        else if buttonsDown.contains(.middle) { (type, button) = (.otherMouseDragged, .middle) }
        else { (type, button) = (.mouseMoved, .left) }
        guard let event = pointerEvent(type, button) else { return }
        event.setDoubleValueField(.mouseEventDeltaX, value: position.x - old.x)
        event.setDoubleValueField(.mouseEventDeltaY, value: position.y - old.y)
        event.post(tap: .cghidEventTap)
    }

    private func setButton(_ button: MouseButton, down: Bool, clickCount: Int? = nil) {
        guard buttonsDown.contains(button) != down else { return }
        if down { buttonsDown.insert(button) } else { buttonsDown.remove(button) }

        if down {
            let now = ProcessInfo.processInfo.systemUptime
            var count = clickCount ?? 1
            if clickCount == nil, let last = lastClick, last.button == button,
               now - last.time <= NSEvent.doubleClickInterval,
               hypot(last.point.x - position.x, last.point.y - position.y) <= 6 {
                count = last.count + 1
            }
            lastClick = (button, now, position, count)
        }
        let type: CGEventType
        switch button {
        case .left: type = down ? .leftMouseDown : .leftMouseUp
        case .right: type = down ? .rightMouseDown : .rightMouseUp
        case .middle: type = down ? .otherMouseDown : .otherMouseUp
        }
        guard let event = pointerEvent(type, button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(lastClick?.count ?? 1))
        event.post(tap: .cghidEventTap)
    }

    /// A mouse event that also carries the tablet data drawing apps read.
    private func pointerEvent(_ type: CGEventType, _ button: MouseButton) -> CGEvent? {
        let cgButton: CGMouseButton = button == .left ? .left : button == .right ? .right : .center
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: position, mouseButton: cgButton) else { return nil }
        event.flags = currentFlags
        event.setIntegerValueField(.mouseEventSubtype, value: Int64(CGEventMouseSubtype.tabletPoint.rawValue))
        event.setDoubleValueField(.mouseEventPressure, value: pressure)
        event.setIntegerValueField(.tabletEventPointX, value: Int64(pen.x))
        event.setIntegerValueField(.tabletEventPointY, value: Int64(pen.y))
        event.setIntegerValueField(.tabletEventPointZ, value: Int64(pen.distance))
        event.setIntegerValueField(.tabletEventPointButtons, value: Int64(
            (isTouching ? 1 : 0) | (pen.lowerButton ? 2 : 0) | (pen.upperButton ? 4 : 0)))
        event.setDoubleValueField(.tabletEventPointPressure, value: pressure)
        // macOS wants -1...1 for ±90°, with positive y pointing away from the user.
        let sign = profile.leftHanded ? -1.0 : 1.0
        event.setDoubleValueField(.tabletEventTiltX, value: sign * Double(pen.tiltX) / 90)
        event.setDoubleValueField(.tabletEventTiltY, value: -sign * Double(pen.tiltY) / 90)
        event.setIntegerValueField(.tabletEventDeviceID, value: Int64(device.model.productID))
        return event
    }

    /// Tells apps which tool is in use; this is how they switch to the eraser.
    private func postProximity(_ tool: Tool, entering: Bool) {
        guard let event = CGEvent(source: source) else { return }
        event.type = .tabletProximity
        let pointerType: NSEvent.PointingDeviceType
        switch tool.kind {
        case .pen: pointerType = .pen
        case .eraser: pointerType = .eraser
        case .mouse, .lens: pointerType = .cursor
        }
        let id = Int64(device.model.productID)
        event.setIntegerValueField(.tabletProximityEventVendorID, value: Int64(TabletModel.vendorID))
        event.setIntegerValueField(.tabletProximityEventTabletID, value: id)
        event.setIntegerValueField(.tabletProximityEventSystemTabletID, value: id)
        event.setIntegerValueField(.tabletProximityEventDeviceID, value: id)
        event.setIntegerValueField(.tabletProximityEventPointerID, value: tool.kind == .eraser ? 2 : 1)
        event.setIntegerValueField(.tabletProximityEventVendorPointerType, value: Int64(tool.id & 0xFFFF))
        event.setIntegerValueField(.tabletProximityEventVendorPointerSerialNumber, value: Int64(tool.serial))
        event.setIntegerValueField(.tabletProximityEventVendorUniqueID, value: Int64(tool.serial))
        // Device ID, x, y, buttons, tilt x, tilt y and pressure (IOLLEvent.h).
        event.setIntegerValueField(.tabletProximityEventCapabilityMask, value: 0x1 | 0x2 | 0x4 | 0x40 | 0x80 | 0x100 | 0x400)
        event.setIntegerValueField(.tabletProximityEventPointerType, value: Int64(pointerType.rawValue))
        event.setIntegerValueField(.tabletProximityEventEnterProximity, value: entering ? 1 : 0)
        event.post(tap: .cghidEventTap)
    }
}
