import Foundation

/// Toolbox (fork): adds the food, gym and body files to NOOP's full backup (More → Backup & sync) and
/// writes them back on restore. A full restore relaunches NOOP, so the stores read the files at launch.
enum TBBackupHook {
    private static let files: [(name: String, url: URL)] = [
        ("toolbox-calories.json", TBCalorieStore.fileURL),
        ("toolbox-gym.json", TBGymStore.fileURL),
        ("toolbox-body.json", TBBodyStore.fileURL),
    ]

    static func register() {
        BackupExtras.export = {
            var out: [String: Data] = [:]
            for f in files { if let d = try? Data(contentsOf: f.url) { out[f.name] = d } }
            return out
        }
        BackupExtras.restore = { extras in
            for f in files { if let d = extras[f.name] { try? d.write(to: f.url, options: .atomic) } }
        }
    }
}
