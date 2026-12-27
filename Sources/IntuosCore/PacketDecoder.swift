public enum ToolKind: Equatable, Sendable { case pen, eraser, mouse, lens }

public struct Tool: Equatable, Sendable {
    public var kind: ToolKind
    public var id: UInt32
    public var serial: UInt32

    public init(kind: ToolKind, id: UInt32, serial: UInt32) {
        self.kind = kind
        self.id = id
        self.serial = serial
    }
}

public struct PenSample: Equatable, Sendable {
    public var x = 0
    public var y = 0
    /// 0...2047
    public var pressure = 0
    /// 0...63
    public var distance = 0
    /// Degrees; positive is to the right.
    public var tiltX = 0
    /// Degrees; positive is towards the user.
    public var tiltY = 0
    public var lowerButton = false
    public var upperButton = false

    public init(x: Int = 0, y: Int = 0, pressure: Int = 0, distance: Int = 0,
                tiltX: Int = 0, tiltY: Int = 0, lowerButton: Bool = false, upperButton: Bool = false) {
        self.x = x
        self.y = y
        self.pressure = pressure
        self.distance = distance
        self.tiltX = tiltX
        self.tiltY = tiltY
        self.lowerButton = lowerButton
        self.upperButton = upperButton
    }
}

public struct MouseSample: Equatable, Sendable {
    public var x = 0
    public var y = 0
    public var left = false
    public var middle = false
    public var right = false
    public var wheel = 0
}

public struct PadSample: Equatable, Sendable {
    /// Bit 0 is the first ExpressKey.
    public var expressKeys: UInt8 = 0
    public var ringButton = false
    /// 0...71 while the ring is touched, otherwise nil.
    public var ring: Int?

    public init(expressKeys: UInt8 = 0, ringButton: Bool = false, ring: Int? = nil) {
        self.expressKeys = expressKeys
        self.ringButton = ringButton
        self.ring = ring
    }
}

public enum TabletEvent: Equatable, Sendable {
    case enter(Tool)
    case leave(Tool)
    case pen(PenSample, Tool)
    case mouse(MouseSample, Tool)
    case pad(PadSample)
}

/// Turns raw 10-byte Intuos4 input reports into events. Byte 0 is the report ID.
public struct PacketDecoder: Sendable {
    public private(set) var tool: Tool?

    public init() {}

    public mutating func reset() { tool = nil }

    public mutating func decode(_ d: [UInt8]) -> [TabletEvent] {
        guard d.count >= 10 else { return [] }
        switch d[0] {
        case 0x0C: return [.pad(Self.pad(d))]
        case 0x02: return decodeTool(d)
        default: return []
        }
    }

    private mutating func decodeTool(_ d: [UInt8]) -> [TabletEvent] {
        if d[1] & 0xFC == 0xC0 {
            let entered = Self.identify(d)
            if entered == tool { return [] }
            let left = tool.map { [TabletEvent.leave($0)] } ?? []
            tool = entered
            return left + [.enter(entered)]
        }
        // In range, but too far away for a position.
        if d[1] & 0xFE == 0x20 { return [] }
        if d[1] & 0xFE == 0x80 {
            guard let old = tool else { return [] }
            tool = nil
            return [.leave(old)]
        }

        let type = (d[1] >> 1) & 0x0F
        guard type <= 3 || type == 6 else { return [] }

        // The driver can start while a tool is already on the tablet, in which
        // case the packet that identifies it was never seen.
        var events: [TabletEvent] = []
        let current: Tool
        if let tool {
            current = tool
        } else {
            current = Tool(kind: type == 6 ? .mouse : .pen, id: 0, serial: 0)
            tool = current
            events.append(.enter(current))
        }

        let x = (Int(d[2]) << 9) | (Int(d[3]) << 1) | Int((d[9] >> 1) & 1)
        let y = (Int(d[4]) << 9) | (Int(d[5]) << 1) | Int(d[9] & 1)

        if type == 6 {
            events.append(.mouse(MouseSample(
                x: x, y: y,
                left: d[6] & 0x01 != 0,
                middle: d[6] & 0x02 != 0,
                right: d[6] & 0x04 != 0,
                wheel: Int(d[7] >> 7) - Int((d[7] >> 6) & 1)), current))
        } else {
            events.append(.pen(PenSample(
                x: x, y: y,
                pressure: (Int(d[6]) << 3) | (Int(d[7] & 0xC0) >> 5) | Int(d[1] & 1),
                distance: Int(d[9] >> 2),
                tiltX: ((Int(d[7]) << 1) & 0x7E | Int(d[8] >> 7)) - 64,
                tiltY: Int(d[8] & 0x7F) - 64,
                lowerButton: d[1] & 0x02 != 0,
                upperButton: d[1] & 0x04 != 0), current))
        }
        return events
    }

    private static func pad(_ d: [UInt8]) -> PadSample {
        PadSample(
            expressKeys: d[3],
            ringButton: d[2] & 0x01 != 0,
            ring: d[1] & 0x80 != 0 ? Int(d[1] & 0x7F) : nil)
    }

    private static func identify(_ d: [UInt8]) -> Tool {
        let serial = (UInt32(d[3] & 0x0F) << 28) | (UInt32(d[4]) << 20) | (UInt32(d[5]) << 12)
            | (UInt32(d[6]) << 4) | UInt32(d[7] >> 4)
        let id = (UInt32(d[2]) << 4) | UInt32(d[3] >> 4)
            | (UInt32(d[7] & 0x0F) << 16) | (UInt32(d[8] & 0xF0) << 8)
        return Tool(kind: kind(of: id), id: id, serial: serial)
    }

    private static func kind(of id: UInt32) -> ToolKind {
        switch id {
        case 0x007, 0x09C, 0x094, 0x017, 0x806: return .mouse
        case 0x096, 0x097, 0x006: return .lens
        // Inking pens, brushes and airbrushes whose IDs could be mistaken for erasers.
        case 0x812, 0x801, 0x12802, 0x012, 0x832, 0x032,
             0xD12, 0x912, 0x112, 0x913, 0x902, 0x10902: return .pen
        default: return id & 0x0008 != 0 ? .eraser : .pen
        }
    }
}
