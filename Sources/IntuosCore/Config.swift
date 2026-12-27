import Foundation

public enum MouseButton: String, Sendable { case left, right, middle }

public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1)
    public static let shift = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let control = Modifiers(rawValue: 8)

    static let names: [String: Modifiers] = [
        "cmd": .command, "command": .command, "shift": .shift,
        "opt": .option, "option": .option, "alt": .option,
        "ctrl": .control, "control": .control,
    ]
}

/// What a button or ring direction does. Written as a string in the config file:
/// "none", "click:right", "doubleclick", "scroll:up", "key:cmd+z", "key:shift".
public enum Action: Equatable, Sendable {
    case none
    case click(MouseButton)
    case doubleClick
    /// Lines; positive scrolls up.
    case scroll(Int)
    /// `key` is nil when only modifiers are held.
    case key(String?, Modifiers)

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text == "none" || text.isEmpty { self = .none; return }
        if text == "doubleclick" { self = .doubleClick; return }
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let argument = String(text[text.index(after: colon)...])
        switch text[..<colon] {
        case "click":
            guard let button = MouseButton(rawValue: argument) else { return nil }
            self = .click(button)
        case "scroll":
            guard argument == "up" || argument == "down" else { return nil }
            self = .scroll(argument == "up" ? 1 : -1)
        case "key":
            // "cmd++" means Command and the plus key.
            var parts = argument.components(separatedBy: "+")
            if argument == "+" || argument.hasSuffix("++") {
                parts.removeLast(2)
                parts.append("+")
            }
            var modifiers: Modifiers = []
            var key: String?
            for part in parts {
                if let modifier = Modifiers.names[part] {
                    modifiers.insert(modifier)
                } else {
                    guard key == nil, !part.isEmpty else { return nil }
                    key = part
                }
            }
            self = .key(key, modifiers)
        default: return nil
        }
    }

    /// The form used in the config file; `Action(text)` reads it back.
    public var text: String {
        switch self {
        case .none: return "none"
        case .click(let button): return "click:\(button.rawValue)"
        case .doubleClick: return "doubleclick"
        case .scroll(let lines): return lines > 0 ? "scroll:up" : "scroll:down"
        case .key(let key, let modifiers):
            let names: [(Modifiers, String)] = [(.control, "ctrl"), (.option, "option"), (.shift, "shift"), (.command, "cmd")]
            return "key:" + (names.filter { modifiers.contains($0.0) }.map(\.1) + [key].compactMap { $0 })
                .joined(separator: "+")
        }
    }
}

public struct ExpressKey: Codable, Equatable, Sendable {
    public var action: String
    /// Shown on the display next to the key (PTK-840). Use "\n" for a second line.
    public var label: String?

    public init(action: String, label: String?) {
        self.action = action
        self.label = label
    }
}

public struct RingMode: Codable, Equatable, Sendable {
    public var clockwise: String
    public var counterclockwise: String
}

public struct Profile: Codable, Equatable, Sendable {
    /// "main", "all", or a display number starting at 1.
    public var display: String
    public var keepAspectRatio: Bool
    /// Tablet turned 180°, with the ExpressKeys on the right.
    public var leftHanded: Bool
    /// Raw pressure (0-2047) at which the tip counts as touching.
    public var tipThreshold: Int
    /// Below 1 is softer, above 1 is firmer.
    public var pressureGamma: Double
    public var lowerPenButton: String
    public var upperPenButton: String
    public var expressKeys: [ExpressKey]
    public var ringModes: [RingMode]
    /// Ring travel per step; a full turn is 72.
    public var ringUnitsPerStep: Int
    /// Pointer speed of the Intuos4 mouse.
    public var mouseSpeed: Double

    public static func standard(for model: TabletModel) -> Profile {
        let keys = [
            ("key:shift", "Shift"), ("key:option", "Option"), ("key:cmd", "Command"), ("key:space", "Pan"),
            ("key:cmd+z", "Undo"), ("key:cmd+shift+z", "Redo"), ("key:tab", "Tab"), ("key:escape", "Esc"),
        ].map { ExpressKey(action: $0, label: model.hasKeyDisplays ? $1 : nil) }
        return Profile(
            display: "main", keepAspectRatio: false, leftHanded: false,
            tipThreshold: 20, pressureGamma: 1.0,
            lowerPenButton: "click:right", upperPenButton: "doubleclick",
            expressKeys: Array(keys.prefix(model.expressKeyCount)),
            ringModes: [
                RingMode(clockwise: "scroll:down", counterclockwise: "scroll:up"),
                RingMode(clockwise: "key:cmd+=", counterclockwise: "key:cmd+-"),
                RingMode(clockwise: "key:]", counterclockwise: "key:["),
                RingMode(clockwise: "key:cmd+shift+z", counterclockwise: "key:cmd+z"),
            ],
            ringUnitsPerStep: 4, mouseSpeed: 1.0)
    }
}

extension Profile {
    /// Reads and writes past the end safely: a hand-edited file may list fewer
    /// keys, and the settings window switches between 6 and 8 of them.
    public subscript(key index: Int) -> ExpressKey {
        get { expressKeys.indices.contains(index) ? expressKeys[index] : ExpressKey(action: "none", label: nil) }
        set {
            while expressKeys.count <= index { expressKeys.append(ExpressKey(action: "none", label: nil)) }
            expressKeys[index] = newValue
        }
    }

    public subscript(ring index: Int) -> RingMode {
        get { ringModes.indices.contains(index) ? ringModes[index] : RingMode(clockwise: "none", counterclockwise: "none") }
        set { if ringModes.indices.contains(index) { ringModes[index] = newValue } }
    }

    /// Adding a mode brings back the standard one for that position.
    public mutating func setRingModeCount(_ count: Int, for model: TabletModel) {
        let count = min(max(count, 1), 4)
        while ringModes.count < count { ringModes.append(Profile.standard(for: model).ringModes[ringModes.count]) }
        ringModes.removeLast(ringModes.count - count)
    }
}

public struct Config: Codable, Equatable, Sendable {
    /// Keyed by model name, for example "PTK-840".
    public var tablets: [String: Profile]

    public static var standard: Config {
        Config(tablets: Dictionary(uniqueKeysWithValues: TabletModel.all.map { ($0.name, .standard(for: $0)) }))
    }

    public func profile(for model: TabletModel) -> Profile {
        tablets[model.name] ?? .standard(for: model)
    }

    /// Human-readable problems, so a typo is reported instead of silently ignored.
    public func problems() -> [String] {
        var result: [String] = []
        for (name, profile) in tablets.sorted(by: { $0.key < $1.key }) {
            if !TabletModel.all.contains(where: { $0.name == name }) {
                result.append("\(name): unknown tablet")
            }
            let actions = [profile.lowerPenButton, profile.upperPenButton] + profile.expressKeys.map(\.action)
                + profile.ringModes.flatMap { [$0.clockwise, $0.counterclockwise] }
            for text in actions where Action(text) == nil {
                result.append("\(name): unknown action \"\(text)\"")
            }
            if !["main", "all"].contains(profile.display), (Int(profile.display) ?? 0) < 1 {
                result.append("\(name): unknown display \"\(profile.display)\"")
            }
            if profile.ringModes.count > 4 { result.append("\(name): the ring has only 4 modes") }
        }
        return result
    }

    public static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Intuos4Driver/config.json")

    /// Loads the file, writing the defaults first if there is none.
    public static func load(from url: URL = url) throws -> Config {
        if !FileManager.default.fileExists(atPath: url.path) {
            try standard.save(to: url)
        }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL = url) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
