import Combine
import Foundation
import ServiceManagement

/// MaskPad preferences (UserDefaults). The passcode lives in the Keychain (`MaskPasscodeStore`).
@MainActor
final class MaskSettings: ObservableObject {
    static let shared = MaskSettings()

    /// Idle auto-engage choices in minutes; 0 = never. Mirrors the system screen saver delays.
    static let autoEngageOptions = [0, 1, 3, 5, 10, 20, 30, 60, 120, 180]

    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: AppLanguage.defaultsKey) }
    }

    /// While masked, hide the keypad and dim the screen after 20 seconds of no local activity.
    @Published var autoDim: Bool {
        didSet { defaults.set(autoDim, forKey: Self.autoDimKey) }
    }

    @Published var movesOverrideToMenuBar: Bool {
        didSet { defaults.set(movesOverrideToMenuBar, forKey: Self.movesOverrideToMenuBarKey) }
    }

    /// While the keypad shows, a finger on Touch ID also turns the mask off (`MaskTouchID`). Has no effect
    /// on a Mac without Touch ID.
    @Published var touchIDUnlock: Bool {
        didSet { defaults.set(touchIDUnlock, forKey: Self.touchIDUnlockKey) }
    }

    /// Show `message` on the mask before the keypad (`MaskMessage`).
    @Published var showsMessage: Bool {
        didSet { defaults.set(showsMessage, forKey: Self.showsMessageKey) }
    }

    /// System Now Playing metadata on the mask. Off also stops the helper process.
    ///
    /// On for new installs, off for people upgrading from a version without it: the card shows what is
    /// playing (a browser tab's video title, artwork) to anyone at the Mac, which the mask used to hide.
    /// Decided once and stored, so it doesn't change when a passcode is set later.
    @Published var showsNowPlaying: Bool {
        didSet { defaults.set(showsNowPlaying, forKey: Self.showsNowPlayingKey) }
    }

    /// Independent preference, retained when the Now Playing card is turned off.
    @Published var showsPlaybackControls: Bool {
        didSet { defaults.set(showsPlaybackControls, forKey: Self.showsPlaybackControlsKey) }
    }

    /// The mask message as typed, kept within `MaskMessage` limits.
    @Published var message: String {
        didSet {
            // Assigning here doesn't run didSet again.
            let limited = MaskMessage.limited(message)
            if limited != message { message = limited }
            defaults.set(message, forKey: Self.messageKey)
        }
    }

    /// The message the mask shows, or nil when it's off or empty.
    var maskMessage: String? {
        showsMessage ? MaskMessage.displayed(message) : nil
    }

    /// Minutes of idle time before auto-engaging; 0 = never. Always one of `autoEngageOptions`.
    @Published var autoEngageMinutes: Int {
        didSet { defaults.set(autoEngageMinutes, forKey: Self.autoEngageMinutesKey) }
    }

    /// Idle auto-engage waits while an app keeps the display awake for a person: video, calls,
    /// presentations, games, screen recording (`DisplaySleepBlockers`).
    @Published var autoEngageWaitsForMedia: Bool {
        didSet { defaults.set(autoEngageWaitsForMedia, forKey: Self.autoEngageWaitsForMediaKey) }
    }

    /// Login item status. The system is the source of truth; re-read after toggling and when settings comes to the front.
    enum LoginItemState: Equatable {
        case off
        case on
        /// Registered, but the user must approve it in System Settings > Login Items.
        case requiresApproval
    }

    @Published private(set) var loginItemState: LoginItemState = .off
    @Published private(set) var launchAtLoginChangeFailed = false

    /// Toggle value: on if registered, including pending approval.
    var launchAtLogin: Bool {
        get { loginItemState != .off }
        set { setLaunchAtLogin(newValue) }
    }

    private let defaults: UserDefaults
    private static let autoDimKey = "autoDim"
    private static let movesOverrideToMenuBarKey = "movesOverrideToMenuBar"
    private static let autoEngageMinutesKey = "autoEngageMinutes"
    private static let autoEngageWaitsForMediaKey = "autoEngageWaitsForMedia"
    private static let showsMessageKey = "showsMessage"
    private static let showsNowPlayingKey = "showsNowPlaying"
    private static let showsPlaybackControlsKey = "showsPlaybackControls"
    private static let touchIDUnlockKey = "touchIDUnlock"
    private static let messageKey = "message"
    /// Separate defaults domain for tests, cleared on each init so real user preferences are untouched.
    static let testSuiteName = "com.gicek.maskpad.tests"

    /// `isExistingInstall`: MaskPad was used before this version; a passcode is needed to use the mask, so
    /// one already being set means an earlier version was. Only read when the Now Playing choice isn't stored.
    init(
        defaults: UserDefaults = .standard,
        isExistingInstall: () -> Bool = { MaskPasscodeStore.shared.hasPasscode }
    ) {
        if TestEnvironment.isRunningInTests, defaults === UserDefaults.standard {
            UserDefaults.standard.removePersistentDomain(forName: Self.testSuiteName)
            self.defaults = UserDefaults(suiteName: Self.testSuiteName)!
        } else {
            self.defaults = defaults
        }
        language = AppLanguage(rawValue: self.defaults.string(forKey: AppLanguage.defaultsKey) ?? "") ?? .system
        autoDim = self.defaults.object(forKey: Self.autoDimKey) as? Bool ?? true
        movesOverrideToMenuBar = self.defaults.bool(forKey: Self.movesOverrideToMenuBarKey)
        // Values outside the options (old versions, manual edits) would show a blank picker; fall back to never.
        let minutes = self.defaults.integer(forKey: Self.autoEngageMinutesKey)
        autoEngageMinutes = Self.autoEngageOptions.contains(minutes) ? minutes : 0
        autoEngageWaitsForMedia = self.defaults.object(forKey: Self.autoEngageWaitsForMediaKey) as? Bool ?? true
        // On by default: the same fingers already unlock the Mac, and logging in removes the mask.
        touchIDUnlock = self.defaults.object(forKey: Self.touchIDUnlockKey) as? Bool ?? true
        showsMessage = self.defaults.bool(forKey: Self.showsMessageKey)
        let storedNowPlaying = self.defaults.object(forKey: Self.showsNowPlayingKey) as? Bool
        let nowPlaying = storedNowPlaying ?? (isExistingInstall() == false)
        if storedNowPlaying == nil {
            self.defaults.set(nowPlaying, forKey: Self.showsNowPlayingKey)
        }
        showsNowPlaying = nowPlaying
        showsPlaybackControls = self.defaults.object(forKey: Self.showsPlaybackControlsKey) as? Bool ?? true
        message = MaskMessage.limited(self.defaults.string(forKey: Self.messageKey) ?? "")
        if TestEnvironment.isRunningInTests == false {
            refreshLaunchAtLogin()
        }
    }

    func refreshLaunchAtLogin() {
        loginItemState = Self.readLoginItemState()
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != launchAtLogin else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginChangeFailed = false
        } catch {
            launchAtLoginChangeFailed = true
        }
        refreshLaunchAtLogin()
    }

    private static func readLoginItemState() -> LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .requiresApproval
        default: .off
        }
    }
}
