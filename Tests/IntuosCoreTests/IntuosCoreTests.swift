import CoreGraphics
import XCTest
@testable import IntuosCore

final class IntuosCoreTests: XCTestCase {
    // Grip pen 0x802, serial 0x12345678: packed by hand from the bit layout.
    let enterPen: [UInt8] = [0x02, 0xC2, 0x80, 0x21, 0x23, 0x45, 0x67, 0x80, 0x00, 0x00]

    func testEnterAndLeave() {
        var decoder = PacketDecoder()
        let pen = Tool(kind: .pen, id: 0x802, serial: 0x12345678)
        XCTAssertEqual(decoder.decode(enterPen), [.enter(pen)])
        XCTAssertEqual(decoder.decode(enterPen), [], "a repeated enter packet is not a new tool")
        XCTAssertEqual(decoder.decode([0x02, 0x80, 0, 0, 0, 0, 0, 0, 0, 0]), [.leave(pen)])
        XCTAssertEqual(decoder.decode([0x02, 0x80, 0, 0, 0, 0, 0, 0, 0, 0]), [])
    }

    func testEraserAndMouseIDs() {
        var decoder = PacketDecoder()
        guard case .enter(let eraser)? = decoder.decode([0x02, 0xC2, 0x80, 0xA0, 0, 0, 0, 0, 0, 0]).last,
              case .enter(let mouse)? = decoder.decode([0x02, 0xC2, 0x80, 0x60, 0, 0, 0, 0, 0, 0]).last
        else { return XCTFail("expected enter events") }
        XCTAssertEqual(eraser.kind, .eraser)
        XCTAssertEqual(mouse.kind, .mouse)
    }

    func testPenExtremes() {
        var decoder = PacketDecoder()
        _ = decoder.decode(enterPen)
        // x = 65024, y = 40640, full pressure, both buttons, tilt 63/63, distance 63.
        let events = decoder.decode([0x02, 0xE7, 0x7F, 0x00, 0x4F, 0x60, 0xFF, 0xFF, 0xFF, 0xFC])
        guard case .pen(let s, _)? = events.first else { return XCTFail("expected a pen sample") }
        XCTAssertEqual(s, PenSample(x: 65024, y: 40640, pressure: 2047, distance: 63,
                                    tiltX: 63, tiltY: 63, lowerButton: true, upperButton: true))
    }

    func testPenLowBitsAndLevelTilt() {
        var decoder = PacketDecoder()
        let events = decoder.decode([0x02, 0xE0, 0, 0, 0, 0, 0, 0x20, 0x40, 0x03])
        guard events.count == 2, case .enter(let tool) = events[0], case .pen(let s, _) = events[1]
        else { return XCTFail("a pen already on the tablet should enter first") }
        XCTAssertEqual(tool.kind, .pen)
        XCTAssertEqual(s, PenSample(x: 1, y: 1))
    }

    func testMouseWheel() {
        var decoder = PacketDecoder()
        for (byte, wheel) in [(UInt8(0x80), 1), (0x40, -1), (0, 0)] {
            guard case .mouse(let s, _)? = decoder.decode([0x02, 0xEC, 0, 0, 0, 0, 0x05, byte, 0, 0]).last
            else { return XCTFail("expected a mouse sample") }
            XCTAssertEqual(s, MouseSample(left: true, right: true, wheel: wheel))
        }
    }

    func testPad() {
        var decoder = PacketDecoder()
        XCTAssertEqual(decoder.decode([0x0C, 0xC7, 0x01, 0x81, 0, 0, 0, 0, 0, 0]),
                       [.pad(PadSample(expressKeys: 0x81, ringButton: true, ring: 71))])
        XCTAssertEqual(decoder.decode([0x0C, 0, 0, 0, 0, 0, 0, 0, 0, 0]), [.pad(PadSample())])
    }

    func testIgnoresShortAndUnknownReports() {
        var decoder = PacketDecoder()
        XCTAssertEqual(decoder.decode([0x02, 0xE0]), [])
        XCTAssertEqual(decoder.decode([0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0]), [])
    }

    func testRingWrapsAndForgetsOnRelease() {
        var ring = RingTracker(unitsPerStep: 4)
        XCTAssertEqual(ring.update(70), 0)
        XCTAssertEqual(ring.update(2), 1)
        XCTAssertEqual(ring.update(70), -1)
        XCTAssertEqual(ring.update(nil), 0)
        XCTAssertEqual(ring.update(30), 0)
    }

    func testMapping() {
        let screen = CGRect(x: -100, y: 50, width: 1000, height: 1000)
        let full = AreaMapping(model: .ptk840, screen: screen, keepAspectRatio: false, rotated: false)
        XCTAssertEqual(full.point(x: 0, y: 0), CGPoint(x: -100, y: 50))
        XCTAssertEqual(full.point(x: 32512, y: 20320), CGPoint(x: 400, y: 550))
        XCTAssertTrue(screen.contains(full.point(x: 65024, y: 40640)))
        let rotated = AreaMapping(model: .ptk840, screen: screen, keepAspectRatio: false, rotated: true)
        XCTAssertEqual(rotated.point(x: 65024, y: 40640), CGPoint(x: -100, y: 50))
        let square = AreaMapping(model: .ptk840, screen: screen, keepAspectRatio: true, rotated: false)
        XCTAssertEqual(square.tablet.width, square.tablet.height)
    }

    func testPressureCurve() {
        let curve = PressureCurve(threshold: 20, gamma: 1)
        XCTAssertFalse(curve.isTouching(15, wasTouching: false))
        XCTAssertTrue(curve.isTouching(15, wasTouching: true))
        XCTAssertEqual(curve.apply(0), 0)
        XCTAssertEqual(curve.apply(2047), 1)
    }

    func testActions() {
        XCTAssertEqual(Action("click:right"), .click(.right))
        XCTAssertEqual(Action("scroll:down"), .scroll(-1))
        XCTAssertEqual(Action("key:cmd+shift+z"), .key("z", [.command, .shift]))
        XCTAssertEqual(Action("key:shift"), .key(nil, .shift))
        XCTAssertEqual(Action("key:cmd++"), .key("+", .command))
        XCTAssertEqual(Action("key:+"), .key("+", []))
        XCTAssertNil(Action("key:a+b"))
        XCTAssertNil(Action("clik:right"))
    }

    func testStandardConfigIsValidAndRoundTrips() throws {
        XCTAssertEqual(Config.standard.problems(), [])
        XCTAssertEqual(Config.standard.profile(for: .ptk440).expressKeys.count, 6)
        let data = try JSONEncoder().encode(Config.standard)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: data), .standard)
    }

    func testKeyImagePacking() {
        var pixels = [UInt8](repeating: 0, count: 64 * 32)
        pixels[0] = 0xF0             // top left
        pixels[64 + 63] = 0xA0       // second row, far right
        pixels[31 * 64 + 63] = 0x50  // bottom right
        let reports = TabletCommand.keyImage(3, pixels: pixels)
        XCTAssertEqual(reports.map(\.count), [2, 259, 259, 259, 259, 2])
        XCTAssertEqual(reports[0], [0x21, 1])
        XCTAssertEqual(reports[5], [0x21, 0])
        XCTAssertEqual(Array(reports[2].prefix(3)), [0x23, 3, 1])
        XCTAssertEqual(reports[1][3 + 63], 0x0F)
        XCTAssertEqual(reports[1][3], 0xA0)
        XCTAssertEqual(reports[4][3 + 192], 0x50)
    }

    func testActionTextRoundTrips() {
        for text in ["none", "click:middle", "doubleclick", "scroll:up", "scroll:down", "key:shift",
                     "key:shift+cmd+z", "key:cmd++", "key:+", "key:ctrl+option+shift+cmd+f5"] {
            XCTAssertEqual(Action(text)?.text, text)
        }
    }

    func testProfileEditingStaysInRange() {
        var profile = Profile.standard(for: .ptk440)
        XCTAssertEqual(profile[key: 7].action, "none")
        profile[key: 7].action = "key:a"
        XCTAssertEqual(profile.expressKeys.count, 8)
        profile.setRingModeCount(2, for: .ptk440)
        XCTAssertEqual(profile.ringModes.count, 2)
        profile[ring: 3].clockwise = "key:a"
        XCTAssertEqual(profile.ringModes.count, 2)
        profile.setRingModeCount(4, for: .ptk440)
        XCTAssertEqual(profile.ringModes, Profile.standard(for: .ptk440).ringModes)
    }

    func testSaveAndLoad() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config.json")
        XCTAssertEqual(try Config.load(from: url), .standard)
        var config = Config.standard
        config.tablets["PTK-840"]?[key: 0].label = "Größe"
        try config.save(to: url)
        XCTAssertEqual(try Config.load(from: url), config)
    }

    func testCommands() {
        XCTAssertEqual(TabletCommand.ringLED(2), [0x20, 0x06, 10, 20, 10, 0, 0, 0, 0])
    }
}
