/// The supported tablets. Coordinate ranges are in tablet counts (5080 per inch).
public struct TabletModel: Hashable, Sendable {
    public let name: String
    public let productID: Int
    public let maxX: Int
    public let maxY: Int
    public let expressKeyCount: Int
    /// A 64×32 display next to each ExpressKey. The small Intuos4 has none.
    public let hasKeyDisplays: Bool

    public static let vendorID = 0x056A
    public static let maxPressure = 2047
    public static let ringPositions = 72

    public static let ptk440 = TabletModel(
        name: "PTK-440", productID: 0xB8, maxX: 31496, maxY: 19685, expressKeyCount: 6, hasKeyDisplays: false)
    public static let ptk840 = TabletModel(
        name: "PTK-840", productID: 0xBA, maxX: 65024, maxY: 40640, expressKeyCount: 8, hasKeyDisplays: true)

    public static let all = [ptk440, ptk840]

    public static func find(productID: Int) -> TabletModel? {
        all.first { $0.productID == productID }
    }
}

/// Feature reports the driver sends. Byte 0 is always the report ID.
public enum TabletCommand {
    /// Full pressure/tilt reports instead of the plain USB mouse emulation.
    public static let tabletMode: [UInt8] = [0x02, 0x02]
    /// The power-on state: a plain USB mouse.
    public static let mouseMode: [UInt8] = [0x02, 0x01]

    /// Selects which of the four ring LEDs is lit. Brightness values are 0...127.
    public static func ringLED(_ index: Int, idle: UInt8 = 10, active: UInt8 = 20, display: UInt8 = 10) -> [UInt8] {
        [0x20, UInt8(index & 0x03) | 0x04, idle & 0x7F, active & 0x7F, display & 0x7F, 0, 0, 0, 0]
    }

    /// The reports that show an image next to an ExpressKey. `pixels` holds
    /// 64×32 brightness values, row by row from the top left.
    public static func keyImage(_ key: Int, pixels: [UInt8]) -> [[UInt8]] {
        precondition(pixels.count == 64 * 32)
        // Each byte covers two rows (low nibble first), and columns run right to left.
        var packed = [UInt8](repeating: 0, count: 1024)
        for pair in 0..<16 {
            for column in 0..<64 {
                let top = pixels[pair * 128 + 63 - column] >> 4
                let bottom = pixels[pair * 128 + 64 + 63 - column] >> 4
                packed[pair * 64 + column] = bottom << 4 | top
            }
        }
        let chunks = (0..<4).map { [0x23, UInt8(key & 7), UInt8($0)] + packed[$0 * 256..<($0 + 1) * 256] }
        return [[0x21, 1]] + chunks + [[0x21, 0]]
    }
}
