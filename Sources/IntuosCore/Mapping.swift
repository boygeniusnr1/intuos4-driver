import CoreGraphics
import Foundation

/// Maps tablet counts to global screen points.
public struct AreaMapping: Sendable {
    public let tablet: CGRect
    public let screen: CGRect
    public let rotated: Bool
    private let maxX: Double
    private let maxY: Double

    public init(model: TabletModel, screen: CGRect, keepAspectRatio: Bool, rotated: Bool) {
        maxX = Double(model.maxX)
        maxY = Double(model.maxY)
        var area = CGRect(x: 0, y: 0, width: maxX, height: maxY)
        if keepAspectRatio, screen.width > 0, screen.height > 0 {
            let ratio = screen.width / screen.height
            if area.width / area.height > ratio {
                let width = area.height * ratio
                area = CGRect(x: (area.width - width) / 2, y: 0, width: width, height: area.height)
            } else {
                let height = area.width / ratio
                area = CGRect(x: 0, y: (area.height - height) / 2, width: area.width, height: height)
            }
        }
        tablet = area
        self.screen = screen
        self.rotated = rotated
    }

    public func point(x: Int, y: Int) -> CGPoint {
        let tx = rotated ? maxX - Double(x) : Double(x)
        let ty = rotated ? maxY - Double(y) : Double(y)
        let u = min(max((tx - tablet.minX) / tablet.width, 0), 1)
        let v = min(max((ty - tablet.minY) / tablet.height, 0), 1)
        // Stay just inside the far edges: maxX/maxY belong to the next screen.
        return CGPoint(
            x: min(screen.minX + u * screen.width, screen.maxX - 0.01),
            y: min(screen.minY + v * screen.height, screen.maxY - 0.01))
    }
}

public struct PressureCurve: Sendable {
    public let threshold: Int
    public let gamma: Double

    /// `gamma` below 1 feels softer, above 1 firmer.
    public init(threshold: Int, gamma: Double) {
        self.threshold = min(max(threshold, 1), TabletModel.maxPressure - 1)
        self.gamma = min(max(gamma, 0.1), 10)
    }

    /// Releases slightly below the press threshold so a light stroke does not flicker.
    public func isTouching(_ raw: Int, wasTouching: Bool) -> Bool {
        raw > (wasTouching ? threshold / 2 : threshold)
    }

    public func apply(_ raw: Int) -> Double {
        let floor = threshold / 2
        let t = Double(raw - floor) / Double(TabletModel.maxPressure - floor)
        return pow(min(max(t, 0), 1), gamma)
    }
}

/// Converts absolute ring positions into detents. Positive is clockwise.
public struct RingTracker: Sendable {
    private var last: Int?
    private var remainder = 0
    private let unitsPerStep: Int

    public init(unitsPerStep: Int) { self.unitsPerStep = max(1, unitsPerStep) }

    public mutating func update(_ position: Int?) -> Int {
        guard let position else {
            last = nil
            remainder = 0
            return 0
        }
        defer { last = position }
        guard let last else { return 0 }
        let count = TabletModel.ringPositions
        var delta = position - last
        if delta > count / 2 { delta -= count }
        if delta < -count / 2 { delta += count }
        remainder += delta
        let steps = remainder / unitsPerStep
        remainder -= steps * unitsPerStep
        return steps
    }
}
