import Combine
import Foundation
import IOKit

/// Engages the mask automatically after the Mac has been idle for `MaskSettings.autoEngageMinutes`
/// (0 = never), like the screen saver's idle trigger.
///
/// There's no idle notification, so it polls `IOHIDSystem`'s `HIDIdleTime`. It engages when the
/// threshold is reached, a passcode is set, the mask is off, the screen isn't locked, no Screen
/// Sharing session is connected, and nobody is watching the screen.
///
/// **Someone watching counts as activity** (unless turned off in Settings): like the system's own idle
/// lock, it waits while an app keeps the display awake for video, a call, a presentation, a game or
/// screen recording (`DisplaySleepBlockers`). The idle time starts over when that ends.
///
/// **HID idle time doesn't see remote input** (Screen Sharing, Computer Use tools), so these also count as activity:
/// - the moment the mask is dismissed (a remote unlock doesn't reset HID idle);
/// - the moment the screen unlocks (Apple Watch / Touch ID don't go through HID);
/// - a Screen Sharing session, or someone watching, detected when the threshold is hit (restarts the timer).
/// Otherwise the mask would re-engage on the next poll after every remote unlock.
///
/// While auto-engage can actually happen (threshold set, passcode set, Accessibility granted, not locked),
/// a sleep assertion is held: a shorter system lock/display-sleep timeout would otherwise lock first and
/// auto-engage would never fire. See `updateSleepAssertion()`.
///
/// **Doesn't engage while the screen is locked**: the lock already protects privacy, and a mask hidden
/// under the lock screen would just greet the user with a second passcode prompt. The assertion is released too.
@MainActor
final class MaskAutoEngage {
    static let shared = MaskAutoEngage()

    /// Inject the external effects so a complete poll can run without touching the Mac.
    @MainActor
    struct Services {
        var locked = { MaskController.isSystemScreenLocked() }
        var engaged = { MaskController.shared.isEngaged }
        var hasPasscode = { MaskPasscodeStore.shared.hasPasscode }
        var permitted = { InputPermission.isGranted }
        var idle = { MaskAutoEngage.systemIdleSeconds() }
        var engage = { MaskController.shared.engage() }
        var showFailure = { SettingsWindowController.shared.show() }
        var probe: @MainActor () async -> ScreenSharingRelock.Session = {
            let waits = MaskSettings.shared.autoEngageWaitsForMedia
            return await Task.detached {
                if waits && DisplaySleepBlockers.isSomeoneWatching() {
                    return ScreenSharingRelock.Session.active
                }
                return ScreenSharingRelock.session()
            }.value
        }
        var setAssertion: (Bool) -> Void = {
            let assertion = SleepAssertion(name: "MaskPad auto mask armed")
            return { held in
                if held { assertion.hold() } else { assertion.release() }
            }
        }()
    }

    private let services: Services

    init(services: Services = Services()) {
        self.services = services
    }

    private var timer: Timer?
    private var thresholdSeconds: TimeInterval = 0
    private var observation: AnyCancellable?
    private var passcodeObserver: NSObjectProtocol?
    private var disengageObservation: AnyCancellable?

    private var state = AutoEngageState()
    private var mediaObservation: AnyCancellable?
    private var lockObservers: [NSObjectProtocol] = []
    private var presenceProbeInFlight = false

    /// A failure has already been reported. Auto-engage runs unattended, so reopening Settings every poll
    /// would be spam; reset by settings/passcode changes or a success.
    private var didReportFailure = false

    /// Called once at launch; reconfigures on settings, passcode, and mask state changes.
    func start() {
        mediaObservation = MaskSettings.shared.$autoEngageWaitsForMedia.removeDuplicates()
            .sink { [weak self] _ in self?.state.invalidate() }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            lockObservers.append(DistributedNotificationCenter.default().addObserver(
                forName: .init(name), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshLock() }
            })
        }
        observation = MaskSettings.shared.$autoEngageMinutes
            .removeDuplicates()
            .sink { [weak self] minutes in self?.apply(minutes: minutes) }
        passcodeObserver = NotificationCenter.default.addObserver(
            forName: MaskPasscodeStore.didChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconfigure() }
        }
        disengageObservation = MaskController.shared.$isEngaged
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] engaged in
                self?.state.activity(at: MaskClock.now())
                if engaged { self?.state.recordFailure(false) }
            }
    }

    func apply(minutes: Int) {
        thresholdSeconds = TimeInterval(max(0, minutes) * 60)
        reconfigure()
    }

    /// The only place the poll timer is started or stopped: it runs with a threshold,
    /// so transient Keychain failures can recover. Also refreshes the sleep assertion.
    private func reconfigure() {
        state.invalidate()
        timer?.invalidate()
        timer = nil
        didReportFailure = false
        updateSleepAssertion()
        guard thresholdSeconds > 0 else { return }
        // A quarter of the threshold, clamped to 5–30 s.
        let interval = min(30, max(5, thresholdSeconds / 4))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }

    private func refreshLock() {
        state.observeLock(services.locked(), at: MaskClock.now())
        updateSleepAssertion()
    }

    private func eligible(_ token: Int) -> Bool {
        state.eligible(token: token, threshold: thresholdSeconds, idle: services.idle(), now: MaskClock.now())
            && !services.engaged() && !services.locked() && services.hasPasscode()
    }

    func tick() async {
        refreshLock()
        let token = state.generation
        guard thresholdSeconds > 0, !presenceProbeInFlight, eligible(token) else { return }
        presenceProbeInFlight = true
        let result = await services.probe()
        presenceProbeInFlight = false
        guard eligible(token) else { return }
        switch result {
        case .active: state.activity(at: MaskClock.now())
        case .inactive: report(services.permitted() ? services.engage() : .inputBlockerUnavailable)
        case .unknown: suspendAssertion()
        }
    }

    func suspendAssertion() {
        state.recordFailure(true)
        services.setAssertion(false)
    }

    /// Reports the auto-engage result. Success is silent (the mask itself is the feedback). Failure opens
    /// Settings, whose banner explains what's missing, so the user doesn't assume they're protected. Reported once per state.
    private func report(_ error: MaskController.EngageError?) {
        guard error != nil else {
            state.recordFailure(false)
            didReportFailure = false
            return
        }
        suspendAssertion()
        guard didReportFailure == false else { return }
        didReportFailure = true
        services.showFailure()
    }

    /// Holds the assertion under exactly the conditions where auto-engage can happen. **Missing permission
    /// matters most**: otherwise the Mac could neither mask nor sleep/auto-lock, leaving the screen on unprotected.
    private func updateSleepAssertion() {
        let armed = thresholdSeconds > 0 && services.hasPasscode()
        services.setAssertion(state.shouldHold(armed: armed, permitted: armed && services.permitted(),
                                               locked: services.locked()))
    }

    /// Seconds since the last local HID input (`IOHIDSystem` `HIDIdleTime`, in ns). Returns 0 on failure,
    /// so it never engages by mistake.
    private static func systemIdleSeconds() -> TimeInterval {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }

        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let properties = unmanaged?.takeRetainedValue() as? [String: Any],
              let idleNanoseconds = (properties["HIDIdleTime"] as? NSNumber)?.doubleValue
        else { return 0 }
        return idleNanoseconds / 1_000_000_000
    }
}
