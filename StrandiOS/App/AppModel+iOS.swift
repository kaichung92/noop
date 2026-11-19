#if os(iOS)
import Foundation
import UIKit

/// What the "Sync Strap" shortcut observed when it asked for a sync. Each case names only what was seen.
enum StrapSyncShortcutOutcome {
    /// `syncNow` ran and a sync session is now in progress.
    case started
    /// A sync was already running when the shortcut arrived, so nothing new was requested.
    case alreadyRunning
    /// The link was not ready within the wait (NOOP was launched in the background by the shortcut and is
    /// still connecting). The request is parked and the connect handshake runs it once the link can serve.
    case willSyncWhenConnected
    /// No app model at all, so there was nowhere to park the request.
    case strapNotReady
    /// The link was ready and `syncNow` ran, but no session started. The strap log says why.
    case notStarted
}

/// What the "Buzz Strap" shortcut did. Each case names only what was seen.
enum StrapBuzzShortcutOutcome {
    /// The link could carry it, so the one-shot buzz was sent.
    case buzzed
    /// Another shortcut buzz went out (or is already waiting for the link) moments ago, so this one was
    /// folded into it. A busy group chat can post several notifications in a second.
    case coalesced
    /// The link was not ready within the wait (NOOP was launched in the background and is still
    /// connecting). NOOP stays alive briefly and sends the buzz the moment the link can carry it.
    case willBuzzWhenConnected
    /// No app model at all, so there was nothing to buzz through.
    case strapNotReady
}

extension AppModel {
    /// Execute any actions queued by App Intents while the app was suspended (mark moment, buzz,
    /// ask coach). Call when the app becomes active. The optional `router` lets the ask-coach
    /// intent navigate to the Coach tab after sending the question.
    func drainPendingIntents(router: NavRouter? = nil) {
        for item in PendingIntents.drain() {
            switch item.action {
            case .markMoment: markMoment(at: item.date ?? Date())
            // #921: the "Buzz Strap" Siri shortcut logged its write but a WHOOP 4.0 never vibrated.
            // The one-shot routine sends the confirmed pattern + RUN_ALARM sequence, acked, so a
            // busy just-foregrounded BLE link can't silently drop it.
            // The Buzz Strap intent now buzzes from the background (`buzzStrapFromShortcut`) and no
            // longer queues here; this case only drains entries left by older builds.
            case .buzz:       buzzStrapOnce()
            // K9: "Ask Coach" via Siri — send the queued question to the Coach engine and navigate
            // to the Coach tab so the user sees the response. The question is consumed from a
            // dedicated key (one at a time).
            case .askCoach:
                if let question = PendingIntents.consumeCoachQuestion() {
                    router?.openCoach()
                    Task { @MainActor in
                        await coach.send(question)
                    }
                }
            }
        }
    }

    /// Background entry point for the "Sync Strap" shortcut. When iOS launches NOOP in the background to run
    /// the intent, the strap link is still coming up: NOOP auto-connects to the remembered strap on launch,
    /// but a connect + bond + handshake takes longer than an App Intent can wait, and `BLEManager.syncNow`
    /// declines until it has run (`LiveState.historyReady`). So: wait briefly for a link that is already up
    /// (the app-in-background case, where the reply can say the sync started), otherwise park the request
    /// with `armPendingManualSync` so the connect handshake runs it the moment the link can serve.
    static func startStrapSyncFromShortcut(waitSeconds: Int = 8) async -> StrapSyncShortcutOutcome {
        // The Dynamic Island readout goes up first, from here, because only a LiveActivityIntent may start
        // one from the background; the controller carries it through the sync from there.
        var islandStarted = false
        if let model = shared {
            SyncLiveActivityController.shared.startFromShortcut(live: model.live)
            islandStarted = true
        }
        for _ in 0..<waitSeconds {
            // A cold launch can hand the intent its first tick before the model exists; start the island
            // on the first tick that has one rather than never.
            if !islandStarted, let model = shared {
                SyncLiveActivityController.shared.startFromShortcut(live: model.live)
                islandStarted = true
            }
            if let model = shared, model.live.historyReady { break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard let model = shared else {
            SyncLiveActivityController.shared.shortcutDidNotStart()
            return .strapNotReady
        }
        guard model.live.historyReady else {
            model.ble.armPendingManualSync()
            holdProcessAliveForPendingSync()
            return .willSyncWhenConnected
        }
        if model.live.backfilling { return .alreadyRunning }
        model.ble.syncNow()
        if model.live.backfilling { return .started }
        SyncLiveActivityController.shared.shortcutDidNotStart()
        return .notStarted
    }

    /// Once the intent has replied, nothing keeps the background-launched process running, and iOS may suspend
    /// it before the strap has even answered the connect. Hold a background-time assertion until the link is
    /// ready (the parked request then fires on its own) or `maxSeconds` pass, whichever is first. Ended on every
    /// path, including the expiry handler, so the assertion never just runs out. Same idiom as the scene
    /// delegate's standard-HR flush. If the handshake needs longer than this, CoreBluetooth's own wakes on each
    /// BLE callback and state restoration take over; the parked request is persisted for exactly that case.
    private static func holdProcessAliveForPendingSync(maxSeconds: Int = 25) {
        let application = UIApplication.shared
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = application.beginBackgroundTask(withName: "sync-strap-shortcut-connect") {
            application.endBackgroundTask(taskID)
            taskID = .invalid
        }
        Task { @MainActor in
            for _ in 0..<maxSeconds {
                if taskID == .invalid { return }
                if let model = shared, model.live.historyReady || model.live.backfilling { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if taskID != .invalid {
                application.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
    }

    // MARK: - Buzz Strap shortcut (background)

    /// Minimum gap between two shortcut buzzes. Without it, a burst of notifications (a busy group chat)
    /// would queue one acked pattern + RUN_ALARM pair per notification on the link.
    static let shortcutBuzzCooldown: TimeInterval = 5
    /// When the last shortcut buzz was sent.
    private static var lastShortcutBuzzAt: Date? = nil
    /// True while a shortcut buzz is waiting for the link (cold background launch), so further shortcut
    /// runs in that window fold into it instead of each firing once the link comes up.
    private static var shortcutBuzzPending = false

    /// The encrypted channel (buzz, alarm) only works on a genuine bond. On a 5/MG `bonded` alone can read
    /// true over the unbonded live-HR profile (#69), so gate on `encryptedBond`, as the Live pill does.
    private var canBuzzFromShortcut: Bool { live.connected && live.encryptedBond }

    /// Background entry point for the "Buzz Strap" shortcut. If NOOP is already running in the background
    /// with the strap linked, the buzz goes out at once. On a cold background launch the strap link is
    /// still coming up (NOOP auto-connects to the remembered strap on launch), so wait briefly for it, and
    /// if it is still not ready, keep the process alive a little longer and buzz the moment it is.
    static func buzzStrapFromShortcut(waitSeconds: Int = 8) async -> StrapBuzzShortcutOutcome {
        if shortcutBuzzPending {
            shared?.shortcutBuzzLog("folded into a buzz already waiting for the strap")
            return .coalesced
        }
        if let last = lastShortcutBuzzAt, Date().timeIntervalSince(last) < shortcutBuzzCooldown {
            shared?.shortcutBuzzLog("skipped, another buzz went out \(Int(Date().timeIntervalSince(last)))s ago")
            return .coalesced
        }
        shortcutBuzzPending = true
        for _ in 0..<waitSeconds {
            if let model = shared, model.canBuzzFromShortcut { break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard let model = shared else {
            shortcutBuzzPending = false
            return .strapNotReady
        }
        if model.canBuzzFromShortcut {
            fireShortcutBuzz(model)
            return .buzzed
        }
        model.shortcutBuzzLog("strap not ready yet, will buzz if it connects in the next 20s")
        holdProcessAliveForPendingBuzz()
        return .willBuzzWhenConnected
    }

    private static func fireShortcutBuzz(_ model: AppModel) {
        lastShortcutBuzzAt = Date()
        shortcutBuzzPending = false
        model.shortcutBuzzLog("sending buzz")
        model.buzzStrapOnce()
    }

    /// Same background-time idiom as `holdProcessAliveForPendingSync`: once the intent has replied, nothing
    /// keeps a background-launched NOOP running, so hold an assertion until the link can carry the buzz or
    /// `maxSeconds` pass. A buzz that can't be sent in that window is dropped, not queued: a wrist tap for
    /// a message is only useful when it lands close to the message.
    private static func holdProcessAliveForPendingBuzz(maxSeconds: Int = 20) {
        let application = UIApplication.shared
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = application.beginBackgroundTask(withName: "buzz-strap-shortcut-connect") {
            application.endBackgroundTask(taskID)
            taskID = .invalid
        }
        Task { @MainActor in
            for _ in 0..<maxSeconds {
                if taskID == .invalid { break }
                if let model = shared, model.canBuzzFromShortcut {
                    fireShortcutBuzz(model)
                    break
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if shortcutBuzzPending {
                shortcutBuzzPending = false
                shared?.shortcutBuzzLog("strap didn't connect in time, buzz dropped")
            }
            if taskID != .invalid {
                application.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
    }

    /// One line in the shared strap log, timestamped like `BLEManager.log()` (see `logTimeFormatter`).
    private func shortcutBuzzLog(_ line: String) {
        live.append(log: "[\(AppModel.logTimeFormatter.string(from: Date()))] Buzz Strap shortcut: \(line)")
    }
}
#endif
