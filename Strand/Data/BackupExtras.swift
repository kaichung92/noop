import Foundation

/// Fork hook: extra files an app layer adds to the full `.noopbak` backup and gets back on restore.
/// Empty by default (macOS); the iOS Toolbox registers its food / gym / body files at launch.
/// Entries are stored as `extra-<name>`; a restore hands back whatever such entries the backup holds.
/// Thread-safe to call from the detached backup tasks: the closures are set once at launch.
enum BackupExtras {
    static let prefix = "extra-"
    /// Largest accepted extra entry when restoring (decompressed).
    static let maxEntryBytes: Int64 = 64 * 1_048_576

    /// name → contents to add to a backup.
    nonisolated(unsafe) static var export: () -> [String: Data] = { [:] }
    /// Called after a successful restore with the backup's extras (name → contents), before relaunch.
    nonisolated(unsafe) static var restore: ([String: Data]) -> Void = { _ in }
}
