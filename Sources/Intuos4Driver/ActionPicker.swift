import AppKit
import IntuosCore
import SwiftUI

extension Action {
    /// "⇧⌘Z", "Hold Shift", "Right click"…
    var title: String {
        switch self {
        case .none: return "Nothing"
        case .click(let button): return "\(button.rawValue.capitalized) click"
        case .doubleClick: return "Double-click"
        case .scroll(let lines): return lines > 0 ? "Scroll up" : "Scroll down"
        case .key(let key, let modifiers):
            guard let key else {
                let names: [(Modifiers, String)] = [
                    (.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command"),
                ]
                return "Hold " + names.filter { modifiers.contains($0.0) }.map(\.1).joined(separator: "-")
            }
            let symbols: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            let keys = ["left": "←", "right": "→", "up": "↑", "down": "↓", "forwarddelete": "Forward Delete",
                        "pageup": "Page Up", "pagedown": "Page Down"]
            return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined()
                + (keys[key] ?? (key.count == 1 ? key.uppercased() : key.capitalized))
        }
    }
}

/// A menu of common actions, plus recording any keyboard shortcut.
struct ActionPicker: View {
    let title: String
    @Binding var action: String
    @State private var isRecording = false

    private static let groups: [[Action]] = [
        [.none],
        [.click(.left), .click(.right), .click(.middle), .doubleClick],
        [.scroll(1), .scroll(-1)],
        [.key(nil, .shift), .key(nil, .option), .key(nil, .command), .key(nil, .control), .key("space", [])],
        [.key("z", .command), .key("z", [.command, .shift])],
    ]

    var body: some View {
        LabeledContent(title) {
            Menu(isRecording ? "Press keys…" : Action(action)?.title ?? "Unknown: \(action)") {
                ForEach(Self.groups, id: \.first?.text) { group in
                    Section {
                        ForEach(group, id: \.text) { choice in
                            Button(choice == .key("space", []) ? "Space (pan)" : choice.title) { action = choice.text }
                        }
                    }
                }
                Section {
                    Button("Record Shortcut…") { isRecording = true }
                }
            }
            .frame(width: 170, alignment: .trailing)
            .accessibilityLabel(title)
            .popover(isPresented: $isRecording, arrowEdge: .bottom) {
                ShortcutRecorder { recorded in
                    action = recorded.text
                    isRecording = false
                }
            }
        }
    }
}

private struct ShortcutRecorder: View {
    let onRecord: (Action) -> Void
    @State private var monitor: Any?

    var body: some View {
        VStack(spacing: 4) {
            Text("Press a key or shortcut").font(.headline)
            Text("Click outside to cancel").font(.callout).foregroundStyle(.secondary)
        }
        .padding()
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard !event.isARepeat, let name = KeyMap.name(for: event) else { return nil }
                var modifiers: Modifiers = []
                if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
                if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
                if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
                if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
                onRecord(.key(name, modifiers))
                return nil
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
