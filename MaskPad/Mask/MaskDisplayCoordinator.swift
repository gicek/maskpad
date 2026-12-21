import Foundation

@MainActor
final class MaskDisplayCoordinator {
    private weak var unlockModel: MaskUnlockViewModel?
    /// Auto-dim: after `dimDelay` s without local activity, dims each display and covers it in black.
    /// Only while masked and enabled in settings; any move, click, scroll, or key wakes it.
    private let dimmer = MaskScreenDimmer()
    private var idleTimer: Timer?
    private var lastActivity = MaskClock.now()
    private var autoDimEnabled = false
    private static let dimDelay: TimeInterval = 20

    /// No auto-dim during Screen Sharing: its mouse input bypasses HID, so the tap never sees it and
    /// the remote user would be stuck with a black screen. Probing spawns a process, so it only runs
    /// when due to dim or already dimmed, rate-limited and in the background.
    private var screenSharingProbeInFlight = false
    /// Incremented on each engage so a stale probe from a previous session is ignored.
    private var engageGeneration = 0
    private var lastScreenSharingProbe = Date.distantPast
    private static let screenSharingProbeInterval: TimeInterval = 3

    /// Starts auto-dim if enabled: routes local activity to wake and starts a 1 s idle heartbeat.
    func start(blocker: MaskInputBlocker, model: MaskUnlockViewModel, enabled: Bool) {
        engageGeneration += 1
        unlockModel = model
        autoDimEnabled = enabled
        guard autoDimEnabled else { return }
        blocker.setLocalActivityHandler { [weak self] in
            // The tap callback runs on the main run loop, so main-actor isolation holds.
            MainActor.assumeIsolated { self?.handleLocalActivity() ?? false }
        }
        lastActivity = MaskClock.now()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoDimTick() }
        }
    }

    /// When idle, dims only if no Screen Sharing session is connected; while dimmed, wakes if one connects.
    /// Also retries unconfirmed brightness restores here rather than on every mouse event.
    private func autoDimTick() {
        guard autoDimEnabled else { return }
        dimmer.retryPendingRestore()
        let idle = MaskClock.now().timeIntervalSince(lastActivity) >= Self.dimDelay
        guard idle || dimmer.isDimmed,
              screenSharingProbeInFlight == false,
              MaskClock.now().timeIntervalSince(lastScreenSharingProbe) >= Self.screenSharingProbeInterval
        else { return }
        screenSharingProbeInFlight = true
        lastScreenSharingProbe = MaskClock.now()
        let generation = engageGeneration
        Task {
            let sharing = await Task.detached { ScreenSharingRelock.session() }.value
            guard generation == engageGeneration else { return }
            screenSharingProbeInFlight = false
            guard autoDimEnabled else { return }
            if sharing != .inactive {
                // Treat as local activity: wake and restart the timer, so it re-probes every 20 s while sharing.
                lastActivity = MaskClock.now()
                dimmer.wake()
            } else if MaskClock.now().timeIntervalSince(lastActivity) >= Self.dimDelay {
                // Wake to the first page (the message if set, else the keypad), never "Forgot passcode".
                unlockModel?.showStartPage()
                dimmer.dim()
            }
        }
    }

    /// Records local activity and wakes the display if dimmed. Returns whether it woke the display, so the
    /// tap swallows that event. Called for every local event; `dimmer.wake()` is a no-op when not dimmed.
    private func handleLocalActivity() -> Bool {
        guard autoDimEnabled else { return false }
        lastActivity = MaskClock.now()
        let wasDimmed = dimmer.isDimmed
        dimmer.wake()
        return wasDimmed
    }

    func wake() {
        lastActivity = MaskClock.now()
        dimmer.wake()
    }

    func stop() {
        engageGeneration += 1
        idleTimer?.invalidate()
        idleTimer = nil
        dimmer.wake()
        dimmer.retryPendingRestore()
        autoDimEnabled = false
        screenSharingProbeInFlight = false
        unlockModel = nil
    }
}
