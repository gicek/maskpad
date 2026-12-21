import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Screen mask: full-screen cover, local input blocking, and unlock by passcode or Touch ID. Hides the screen and
/// prevents local input without locking the system.
///
/// - **The mask window uses alpha 0.99 with isOpaque = false** so WindowServer doesn't treat covered
///   windows as occluded (Chromium-based apps stop rendering when occluded). Covered apps keep rendering,
///   so Computer Use tools that capture windows and post events per process keep working; full-screen
///   remote desktops (e.g. Screen Sharing) see the mask and can unlock via the keypad.
/// - **Mask state isn't persisted**: it disappears if MaskPad quits, crashes, or the Mac restarts, leaving
///   the login password in charge. For a forgotten passcode, the "Forgot passcode" button locks the Mac
///   and the mask is dismissed after login (see `SystemLockTracker`); ⌃⌘Q and the power key are blocked.
@MainActor
final class MaskController: ObservableObject {
    static let shared = MaskController()

    enum EngageError: Equatable {
        /// No passcode has been set.
        case passcodeMissing
        /// The input tap couldn't be created (no Accessibility permission). A screen mask that
        /// doesn't block the keyboard is worse than none, so engaging is refused.
        case inputBlockerUnavailable
    }

    @Published private(set) var inputStartFailed = false
    @Published private(set) var isEngaged = false

    /// Whether the session is locked (including fast user switching to the login window).
    /// `CGSSessionScreenIsLocked` has no public constant, so it's read by key name; if unavailable,
    /// assumes unlocked to avoid spurious engage/disengage. Shared by the mask and `MaskAutoEngage`.
    static func isSystemScreenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }

    private var windows: [NSWindow] = []
    private let blocker = MaskInputBlocker()
    private let nowPlaying = MaskNowPlaying()
    private let overrideActivity = MaskOverrideActivity()
    private var nowPlayingPreference: AnyCancellable?
    private var unlockModel: MaskUnlockViewModel?
    /// Touch ID while the keypad shows (`MaskTouchIDSession`); does nothing when off in Settings.
    private var touchID: MaskTouchIDSession?
    private var previousPresentationOptions: NSApplication.PresentationOptions?
    private var screenObserver: NSObjectProtocol?
    /// A mask window becoming key: Touch ID follows it (`MaskTouchIDSession.hostWindow`).
    private var keyWindowObserver: NSObjectProtocol?

    /// System lock observers (see `startSystemLockMonitoring()`), one list per notification center.
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    /// Decides real vs. grace-period locks (see `startSystemLockMonitoring()`).
    private var lockTracker = SystemLockTracker()
    private var lockCheckTimer: Timer?
    /// The system's password delay after sleep, read in the background on engage and each doze; nil if unknown.
    private var passwordDelay: TimeInterval?

    private let display = MaskDisplayCoordinator()
    private var inputMonitor: Timer?
    var inputUnavailable: Bool { unlockModel?.inputUnavailable == true }

    /// Frontmost-app changes: re-hide the cursor while dimmed (see `MaskCursorHider`).
    private var activationObserver: NSObjectProtocol?

    /// Prevents idle display sleep, system sleep, and screen-saver auto-lock while masked; the mask replaces the lock.
    private let sleepAssertion = SleepAssertion(name: "MaskPad screen mask")

    func engage() -> EngageError? {
        guard isEngaged == false else { return nil }
        guard let passcode = MaskPasscodeStore.shared.load() else { return .passcodeMissing }
        // The hotkey fires on key down, so its keys are still physically held. Let each held main key
        // (e.g. L in ⌃⌘L) pass one physical keyUp; if it's swallowed, the session thinks L stays down and
        // later presses are dropped as auto-repeat. A synthetic keyUp doesn't help because key state is
        // tracked per event source.
        blocker.releasePassThroughKeys = Self.heldMainKeys(
            isKeyDown: { CGEventSource.keyState(.combinedSessionState, key: $0) }
        )
        // Keep the pointer out of the screen corners so hot corners can't fire (see `HotCornerGuard`).
        blocker.hotCornerDisplays = HotCornerGuard.activeDisplayBounds()
        // Before the blocker: its event tap is what starts Override for MaskPad itself.
        updateOverrideActivity()
        inputStartFailed = !blocker.start()
        guard !inputStartFailed else {
            overrideActivity.stop()
            blocker.releasePassThroughKeys = []
            return .inputBlockerUnavailable
        }

        // Modifiers would also get stuck (the release flagsChanged is swallowed), giving other tools'
        // synthetic clicks phantom Cmd/Ctrl. Synthetic releases work here because global modifier state is combined.
        releaseHeldModifiers()

        sleepAssertion.hold()

        // Kiosk options: hide Dock and menu bar; disable Cmd-Tab, Force Quit, logout, and Cmd-H.
        // Mission Control gestures have no option; the tap swallows gesture events and the mask covers all Spaces.
        previousPresentationOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [
            .hideDock, .hideMenuBar, .disableProcessSwitching,
            .disableForceQuit, .disableSessionTermination, .disableHideApplication,
        ]

        let touchID = MaskTouchIDSession(isEnabled: MaskSettings.shared.touchIDUnlock) { [weak self] in
            Log.mask.notice("unlocked with Touch ID")
            self?.disengage()
        }
        self.touchID = touchID
        let model = MaskUnlockViewModel(
            message: MaskSettings.shared.maskMessage,
            onLockSystem: { [weak self] in self?.lockSystem() },
            verify: { passcode.matches($0) },
            onUnlock: { [weak self] in self?.disengage() },
            onKeypadShown: { shown in
                if shown { touchID.start() } else { touchID.stop() }
            }
        )
        unlockModel = model
        nowPlayingPreference = MaskSettings.shared.$showsNowPlaying.sink { [weak self] enabled in
            if enabled { self?.nowPlaying.start() } else { self?.nowPlaying.stop() }
        }
        buildWindows(model: model, touchID: touchID)

        // Rebuild windows when displays are added/removed or change resolution.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isEngaged, let model = self.unlockModel, let touchID = self.touchID
                else { return }
                self.blocker.hotCornerDisplays = HotCornerGuard.activeDisplayBounds()
                self.buildWindows(model: model, touchID: touchID)
                self.updateOverrideActivity()
                // Dim overlays were built for the old screen set; wake and restart the timer.
                // Connecting a display also implies someone is present.
                self.display.wake()
            }
        }

        // A click on another screen makes its mask window key; Touch ID only reads fingers there.
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, self.isEngaged, let window, self.windows.contains(window) else { return }
                self.touchID?.setHost(window)
            }
        }

        // Physical keyboard passcode entry: the tap forwards digits and Delete; the events are swallowed.
        blocker.setUnlockKeyHandler { [weak self] key in
            // The tap callback runs on the main run loop.
            MainActor.assumeIsolated {
                guard let model = self?.unlockModel else { return }
                switch key {
                case .digit(let digit): model.tap(digit: digit)
                case .delete: model.deleteDigit()
                }
            }
        }

        // The system re-shows the hidden cursor when another tool switches the frontmost app.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { MaskCursorHider.shared.reassert() }
        }

        NSApp.activate(ignoringOtherApps: true)
        isEngaged = true
        Log.mask.notice("engaged")
        display.start(blocker: blocker, model: model, enabled: MaskSettings.shared.autoDim)
        inputMonitor = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkInput() }
        }
        startSystemLockMonitoring()
        return nil
    }

    /// Posts tagged synthetic keyUps at `.cghidEventTap` for modifiers the system thinks are held,
    /// passing through the mask's tap to reset global modifier state. Called once after the tap starts.
    private func releaseHeldModifiers() {
        let keyCodes = Self.modifierKeysToRelease(heldFlags: CGEventSource.flagsState(.combinedSessionState))
        guard keyCodes.isEmpty == false else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for code in keyCodes {
            guard let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { continue }
            up.flags = []
            up.postTagged(tap: .cghidEventTap)
        }
    }

    /// Key codes for modifiers (left/right Command, Shift, Option, Control, Fn) and Caps Lock.
    private static let modifierKeyCodes: Set<CGKeyCode> = Set([
        kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption,
        kVK_Control, kVK_RightControl, kVK_Function, kVK_CapsLock,
    ].map(CGKeyCode.init))

    /// Non-modifier keys currently held (checks key codes 0–127).
    static func heldMainKeys(isKeyDown: (CGKeyCode) -> Bool) -> Set<Int64> {
        Set((0 ..< 128).map(CGKeyCode.init).filter {
            modifierKeyCodes.contains($0) == false && isKeyDown($0)
        }.map(Int64.init))
    }

    /// Modifier keys to release for the held flags (both sides). Caps Lock is a toggle and is left alone.
    static func modifierKeysToRelease(heldFlags: CGEventFlags) -> [CGKeyCode] {
        var keyCodes: [Int] = []
        if heldFlags.contains(.maskCommand) { keyCodes += [kVK_Command, kVK_RightCommand] }
        if heldFlags.contains(.maskControl) { keyCodes += [kVK_Control, kVK_RightControl] }
        if heldFlags.contains(.maskAlternate) { keyCodes += [kVK_Option, kVK_RightOption] }
        if heldFlags.contains(.maskShift) { keyCodes += [kVK_Shift, kVK_RightShift] }
        if heldFlags.contains(.maskSecondaryFn) { keyCodes += [kVK_Function] }
        return keyCodes.map(CGKeyCode.init)
    }

    // MARK: - Dismiss on system lock

    /// Dismisses the mask when the system is **really** locked (login password required): nobody can see
    /// the mask under the lock screen, and the login password is stronger. Mirrors auto-engage skipping when locked.
    ///
    /// **Real locks only**: lid close or display sleep locks immediately, but waking within the password
    /// grace period auto-unlocks, so trusting the lock bit would bypass the passcode. `SystemLockTracker`
    /// decides; this just feeds it events:
    /// - Doze start: `willSleep`, `screensDidSleep`, screen saver start. `willSleep` also restores brightness,
    ///   since input on the lock screen never reaches the mask's tap.
    /// - Doze end: `didWake`, `screensDidWake`, screen saver stop.
    /// - Lock/unlock: `com.apple.screenIsLocked` / `screenIsUnlocked`. Any process can post distributed
    ///   notifications, so the real CGS session lock bit is always re-checked.
    /// - While pending, re-checks every second: notifications may be lost during sleep, and "still locked after wake" is time-based.
    private func startSystemLockMonitoring() {
        lockTracker = SystemLockTracker()
        refreshPasswordDelay()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let distributedCenter = DistributedNotificationCenter.default()

        func onWorkspace(_ name: Notification.Name, _ handler: @escaping @MainActor (MaskController) -> Void) {
            workspaceObservers.append(workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if let self, self.isEngaged { handler(self) } }
            })
        }
        func onDistributed(_ name: String, _ handler: @escaping @MainActor (MaskController) -> Void) {
            distributedObservers.append(distributedCenter.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if let self, self.isEngaged { handler(self) } }
            })
        }

        onWorkspace(NSWorkspace.willSleepNotification) { mask in
            mask.display.wake()
            mask.dozeBegan()
        }
        onWorkspace(NSWorkspace.screensDidSleepNotification) { $0.dozeBegan() }
        onDistributed("com.apple.screensaver.didstart") { $0.dozeBegan() }
        onWorkspace(NSWorkspace.didWakeNotification) { $0.dozeEnded() }
        onWorkspace(NSWorkspace.screensDidWakeNotification) { $0.dozeEnded() }
        onDistributed("com.apple.screensaver.didstop") { $0.dozeEnded() }
        onDistributed("com.apple.screenIsLocked") { $0.checkSystemLock() }
        onDistributed("com.apple.screenIsUnlocked") { $0.checkSystemLock() }
    }

    private func stopSystemLockMonitoring() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers = []
        for observer in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        distributedObservers = []
        lockCheckTimer?.invalidate()
        lockCheckTimer = nil
    }

    private func dozeBegan() {
        // One doze sends several notifications; re-read the password delay (a subprocess) only once
        // per doze, since the user may have just changed it.
        if lockTracker.dozeBegan(at: MaskClock.now()) {
            refreshPasswordDelay()
        }
    }

    private func dozeEnded() {
        lockTracker.dozeEnded(at: MaskClock.now())
        checkSystemLock()
    }

    /// Feeds the real lock bit to `SystemLockTracker`; dismisses the mask on a real lock.
    private func checkSystemLock() {
        guard isEngaged else { return }
        let isRealLock = lockTracker.observe(
            isLocked: Self.isSystemScreenLocked(), at: MaskClock.now(), passwordDelay: passwordDelay
        )
        if isRealLock {
            Log.mask.notice("real system lock detected")
            disengage()
            return
        }
        updateLockCheckTimer()
    }

    private func updateLockCheckTimer() {
        guard lockTracker.lockPending else {
            lockCheckTimer?.invalidate()
            lockCheckTimer = nil
            return
        }
        guard lockCheckTimer == nil else { return }
        lockCheckTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSystemLock() }
        }
    }

    /// "Unlock with Mac Password". Records the request first so the resulting lock is trusted
    /// immediately and the mask is dismissed (see `SystemLockTracker`).
    private func lockSystem() {
        guard isEngaged else { return }
        lockTracker.explicitLockRequested(at: MaskClock.now())
        SystemLock.lockNow()
    }

    private func refreshPasswordDelay() {
        Task {
            let delay = await Task.detached { SystemLockTracker.readPasswordDelay() }.value
            passwordDelay = delay
        }
    }

    /// Recover silent invalidations too, even when auto-dimming is disabled.
    private func checkInput() {
        guard isEngaged, !Self.isSystemScreenLocked() else { return }
        if blocker.ensureEnabled() {
            if inputUnavailable {
                unlockModel?.inputUnavailable = false
                sleepAssertion.hold()
            }
            return
        }
        guard !inputUnavailable else { return }
        unlockModel?.inputUnavailable = true
        Log.mask.error("Input blocking unavailable, requesting system lock")
        display.wake()
        sleepAssertion.release()
        MaskAutoEngage.shared.suspendAssertion()
        lockSystem()
    }

    func disengage() {
        guard isEngaged else { return }
        isEngaged = false
        overrideActivity.stop()
        nowPlayingPreference = nil
        nowPlaying.stop()
        Log.mask.notice("disengaged")
        stopSystemLockMonitoring()
        inputMonitor?.invalidate()
        inputMonitor = nil
        display.stop()
        blocker.setLocalActivityHandler(nil)
        blocker.setUnlockKeyHandler(nil)
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
        sleepAssertion.release()
        blocker.stop()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        screenObserver = nil
        if let keyWindowObserver {
            NotificationCenter.default.removeObserver(keyWindowObserver)
        }
        keyWindowObserver = nil
        for window in windows {
            window.orderOut(nil)
        }
        windows = []
        // The run loop retains the model's timers; stop them explicitly or they outlive the model.
        unlockModel?.stopTimers()
        unlockModel = nil
        touchID?.stop()
        touchID = nil
        if let previousPresentationOptions {
            NSApp.presentationOptions = previousPresentationOptions
        }
        previousPresentationOptions = nil
    }

    private func updateOverrideActivity() {
        guard MaskSettings.shared.movesOverrideToMenuBar,
              #available(macOS 27.3, *),
              NSScreen.screens.contains(where: { screen in
                  screen.displayID.map { CGDisplayIsBuiltin($0) != 0 } == true && !screen.touchCapabilities.isEmpty
              })
        else {
            overrideActivity.stop()
            return
        }
        overrideActivity.start()
    }

    private func buildWindows(model: MaskUnlockViewModel, touchID: MaskTouchIDSession) {
        // The Touch ID view lives in one of the windows; a wait can't move to a new one. Stopped first,
        // so the new windows becoming key one after the other don't each start a wait.
        touchID.stop()
        for window in windows {
            window.orderOut(nil)
        }
        windows = NSScreen.screens.map { screen in
            let window = MaskWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            // Key requirement: non-opaque with alpha 0.99 so WindowServer doesn't treat covered windows as occluded.
            window.isOpaque = false
            window.backgroundColor = NSColor.black.withAlphaComponent(0.99)
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            // Shielding level covers everything (menu bar, Dock, notifications, full-screen apps),
            // on all Spaces and outside the window cycle.
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            window.collectionBehavior = [
                .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle,
            ]
            window.contentView = MaskHostingView(rootView: MaskUnlockView(
                model: model, touchID: touchID, window: ObjectIdentifier(window), media: nowPlaying
            ))
            // Exactly the screen, whatever the content asks for (see `MaskHostingView`).
            window.setFrame(screen.frame, display: false)
            window.makeKeyAndOrderFront(nil)
            return window
        }
        // An external display unplugged while dimmed won't restore its brightness on its own, so show a hint.
        model.showsExternalDisplayHint = MaskSettings.shared.autoDim && Self.hasExternalDisplay()
        // The last window made key is the key window, if MaskPad is the active app.
        touchID.setHost(windows.first(where: \.isKeyWindow) ?? windows.last)
        if model.page == .keypad {
            touchID.start()
        }
    }

    private static func hasExternalDisplay() -> Bool {
        NSScreen.screens.contains { screen in
            screen.displayID.map { CGDisplayIsBuiltin($0) == 0 } ?? false
        }
    }
}

/// The mask window's content view.
///
/// - Never sizes the window: by default an NSHostingView resizes its window to fit the SwiftUI content's
///   minimum size. A wrapping message once made the mask window much taller than the screen, pushing the
///   keypad down, and other content could as well shrink it and uncover part of the screen. The mask
///   window is always exactly its screen (`MaskController.buildWindows`).
/// - Takes the first click even when MaskPad isn't the active app. Other apps can come to the front while
///   masked (automation tools, a hot corner opening Quick Note); without this, the first click on the
///   keypad only activates MaskPad and its digit is lost, so a correct passcode fails once.
private final class MaskHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless windows can't become key by default, which breaks focus and button highlighting.
/// Close and minimize are ignored because remote keyboards (e.g. Screen Sharing) bypass the HID tap
/// and could still send ⌘W / ⌘M.
private final class MaskWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performClose(_ sender: Any?) {}
    override func performMiniaturize(_ sender: Any?) {}
}
