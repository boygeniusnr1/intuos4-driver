import Foundation
import IntuosCore
import Observation

/// The settings being edited. Changes reach the tablet and the file shortly after each edit.
@MainActor @Observable
final class SettingsModel {
    private(set) var config = Config.standard
    private(set) var problem: String?
    var selected = TabletModel.ptk840
    /// Names of the tablets the driver is running.
    var active: Set<String> = []

    @ObservationIgnored var onChange: ((Config) -> Void)?
    @ObservationIgnored var onTestDisplays: ((UInt8?) -> Void)?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var fileIsUnreadable = false
    @ObservationIgnored private let url: URL

    init(url: URL = Config.url) { self.url = url }

    /// The selected tablet's settings.
    var profile: Profile {
        get { config.profile(for: selected) }
        set {
            guard newValue != profile else { return }
            config.tablets[selected.name] = newValue
            pending?.cancel()
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { self?.flush() }
            }
        }
    }

    var ringModeCount: Int {
        get { profile.ringModes.count }
        set { profile.setRingModeCount(newValue, for: selected) }
    }

    func restoreDefaults() { profile = .standard(for: selected) }

    func load() {
        do {
            config = try Config.load(from: url)
            problem = config.problems().first
        } catch {
            fileIsUnreadable = true
            problem = "config.json could not be read, so the defaults are in use"
            NSLog("Intuos4Driver: %@", String(describing: error))
        }
    }

    /// Applies and saves an edit that is still waiting.
    func flush() {
        guard pending != nil else { return }
        pending?.cancel()
        pending = nil
        onChange?(config)
        do {
            if fileIsUnreadable {
                // Keep a hand-edited file with a mistake in it.
                let copy = url.deletingPathExtension().appendingPathExtension("unreadable.json")
                try? FileManager.default.removeItem(at: copy)
                try FileManager.default.copyItem(at: url, to: copy)
                fileIsUnreadable = false
            }
            try config.save(to: url)
            problem = config.problems().first
        } catch {
            problem = "The settings could not be saved"
            NSLog("Intuos4Driver: %@", String(describing: error))
        }
    }
}
