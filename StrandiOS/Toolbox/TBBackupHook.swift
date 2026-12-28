import Foundation

/// Toolbox (fork): adds the food, gym, gym heart rate, body and day type files to NOOP's full backup (More → Backup & sync) and
/// writes them back on restore, along with the Toolbox settings kept in UserDefaults (calorie target mode,
/// AI model, weekly session target, each day's session length and exercises moved past). A full restore
/// relaunches NOOP, so the stores read everything at launch. The Anthropic API key stays in the Keychain
/// and is not part of the backup.
enum TBBackupHook {
    private static let files: [(name: String, url: URL)] = [
        ("toolbox-calories.json", TBCalorieStore.fileURL),
        ("toolbox-gym.json", TBGymStore.fileURL),
        ("toolbox-body.json", TBBodyStore.fileURL),
        ("toolbox-gymhr.json", TBGymHRStore.fileURL),
        ("toolbox-daytypes.json", TBDayTypeStore.fileURL),
    ]
    private static let settingsName = "toolbox-settings.plist"
    /// The rest timer is a moment in time, not worth restoring.
    private static let transient: Set<String> = ["toolbox.gym.restStart", "toolbox.gym.restAfter"]

    static func register() {
        BackupExtras.export = {
            var out: [String: Data] = [:]
            for f in files { if let d = try? Data(contentsOf: f.url) { out[f.name] = d } }
            if let d = settingsData() { out[settingsName] = d }
            return out
        }
        BackupExtras.restore = { extras in
            for f in files { if let d = extras[f.name] { try? d.write(to: f.url, options: .atomic) } }
            if let d = extras[settingsName] { restoreSettings(d) }
        }
    }

    /// Every `toolbox.` UserDefaults value except the transient ones, as a property list.
    static func settingsData() -> Data? {
        let all = UserDefaults.standard.dictionaryRepresentation()
            .filter { $0.key.hasPrefix("toolbox.") && !transient.contains($0.key) }
        guard !all.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: all, format: .binary, options: 0)
    }

    static func restoreSettings(_ data: Data) {
        guard let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return }
        for (k, v) in dict where k.hasPrefix("toolbox.") && !transient.contains(k) {
            UserDefaults.standard.set(v, forKey: k)
        }
    }
}
