import AppKit
import IntuosCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @State var tab = SettingsTab.pen

    var body: some View {
        VStack(spacing: 0) {
            TabletHeader(model: model)
            TabView(selection: $tab) {
                PenSettings(model: model).tabItem { Text("Pen") }.tag(SettingsTab.pen)
                KeySettings(model: model).tabItem { Text("ExpressKeys") }.tag(SettingsTab.keys)
                RingSettings(model: model).tabItem { Text("Touch Ring") }.tag(SettingsTab.ring)
                AreaSettings(model: model).tabItem { Text("Screen & Mouse") }.tag(SettingsTab.area)
            }
            .padding([.horizontal, .bottom])
            // Fields must not carry an edit over to the other tablet.
            .id(model.selected.name)
        }
        .frame(width: 560, height: 620)
    }
}

enum SettingsTab: Hashable { case pen, keys, ring, area }

private struct TabletHeader: View {
    @Bindable var model: SettingsModel
    @State private var confirmsRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Tablet", selection: $model.selected) {
                    ForEach(TabletModel.all, id: \.productID) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text(model.active.contains(model.selected.name) ? "Active" : "Not active")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restore Defaults…") { confirmsRestore = true }
            }
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout)
            }
        }
        .padding()
        .confirmationDialog("Restore the default settings for the \(model.selected.name)?", isPresented: $confirmsRestore) {
            Button("Restore Defaults", role: .destructive) { model.restoreDefaults() }
        }
    }
}

private struct PenSettings: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section("Pressure") {
                // Logarithmic, so that the middle of the slider is the neutral curve.
                Slider(value: $model.profile.pressureGamma.logarithm, in: -1...1) {
                    Text("Feel")
                } minimumValueLabel: {
                    Text("Soft")
                } maximumValueLabel: {
                    Text("Firm")
                }
                Slider(value: $model.profile.tipThreshold.asDouble, in: 5...400) {
                    Text("Force needed to click")
                } minimumValueLabel: {
                    Text("Light")
                } maximumValueLabel: {
                    Text("Heavy")
                }
                PenTestPad().frame(height: 150)
            }
            Section("Pen buttons") {
                ActionPicker(title: "Upper button", action: $model.profile.upperPenButton)
                ActionPicker(title: "Lower button", action: $model.profile.lowerPenButton)
            }
        }
        .formStyle(.grouped)
    }
}

private struct KeySettings: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                // The keys are fixed positions, so their index is their identity.
                ForEach(0..<model.selected.expressKeyCount, id: \.self) { index in
                    HStack {
                        ActionPicker(title: "Key \(index + 1)", action: $model.profile[key: index].action)
                        if model.selected.hasKeyDisplays {
                            TextField("Label for key \(index + 1)", text: $model.profile[key: index].label.orEmpty,
                                      prompt: Text("Label"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 130)
                        }
                    }
                }
            } footer: {
                if model.selected.hasKeyDisplays {
                    Text("Labels appear on the tablet's displays. Long ones are shrunk to fit.")
                }
            }
            if model.selected.hasKeyDisplays {
                Section {
                    LabeledContent("Check displays") {
                        Button("All Black") { model.onTestDisplays?(0) }
                        Button("All White") { model.onTestDisplays?(255) }
                        Button("Show Labels") { model.onTestDisplays?(nil) }
                    }
                    .disabled(!model.active.contains(model.selected.name))
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct RingSettings: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Stepper("Modes: \(model.ringModeCount)", value: $model.ringModeCount, in: 1...4)
                Slider(value: $model.profile.ringUnitsPerStep.asDouble.negated, in: -12 ... -1) {
                    Text("Sensitivity")
                } minimumValueLabel: {
                    Text("Low")
                } maximumValueLabel: {
                    Text("High")
                }
            } footer: {
                Text("The button in the middle of the ring switches modes. The lights show which one is on.")
            }
            ForEach(0..<model.ringModeCount, id: \.self) { index in
                Section("Mode \(index + 1)") {
                    ActionPicker(title: "Clockwise", action: $model.profile[ring: index].clockwise)
                    ActionPicker(title: "Counterclockwise", action: $model.profile[ring: index].counterclockwise)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AreaSettings: View {
    @Bindable var model: SettingsModel
    @State private var screens: [ScreenChoice] = []

    var body: some View {
        Form {
            Section("Screen") {
                Picker("Tablet covers", selection: $model.profile.display) {
                    Text("Main screen").tag("main")
                    Text("All screens").tag("all")
                    ForEach(screens) { Text($0.name).tag($0.id) }
                    if !["main", "all"].contains(model.profile.display),
                       !screens.contains(where: { $0.id == model.profile.display }) {
                        Text("Screen \(model.profile.display) (not connected)").tag(model.profile.display)
                    }
                }
                Toggle("Match the screen's proportions", isOn: $model.profile.keepAspectRatio)
                Toggle("Left-handed (tablet turned around)", isOn: $model.profile.leftHanded)
            }
            Section("Intuos4 mouse") {
                Slider(value: $model.profile.mouseSpeed, in: 0.25...4) {
                    Text("Speed")
                } minimumValueLabel: {
                    Text("Slow")
                } maximumValueLabel: {
                    Text("Fast")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { screens = ScreenChoice.current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenChoice.current()
        }
    }
}

/// A screen, numbered the same way as TabletSession's mapping.
private struct ScreenChoice: Identifiable {
    let id: String
    let name: String

    static func current() -> [ScreenChoice] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return ids.enumerated().map { index, id in
            let screen = NSScreen.screens.first { $0.deviceDescription[key] as? CGDirectDisplayID == id }
            return ScreenChoice(id: "\(index + 1)", name: "\(index + 1): \(screen?.localizedName ?? "Screen")")
        }
    }
}

// MARK: Value conversions for controls

private extension Double {
    /// -1...1 for 1/3...3, with 0 for 1.
    var logarithm: Double {
        get { Foundation.log(self) / Foundation.log(3) }
        set { self = (pow(3, newValue) * 100).rounded() / 100 }
    }

    var negated: Double {
        get { -self }
        set { self = -newValue }
    }
}

private extension Int {
    var asDouble: Double {
        get { Double(self) }
        set { self = Int(newValue.rounded()) }
    }
}

private extension Optional where Wrapped == String {
    var orEmpty: String {
        get { self ?? "" }
        set { self = newValue.isEmpty ? nil : newValue }
    }
}
