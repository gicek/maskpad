import AppKit
import Darwin
import Foundation
import OSLog

/// The worker owns the system changes. Its stdin closes on unlock or if the GUI process is killed.
/// Release and Debug share one journal and lock because the system preferences are per user.
final class MaskOverrideActivity {
    private static let watchArgument = "--maskpad-watch-override"
    private static let restoreArgument = "--maskpad-restore-override"
    private static let bookmarkKey = "overrideActivitySettingsBookmark"
    private static var settingsFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.universalaccess.plist")
    }

    private var lease: FileHandle?

    @MainActor func start() {
        guard lease == nil else { return }
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETFD, FD_CLOEXEC) != -1 else { return }
        if Self.launch(Self.watchArgument, input: pipe) { lease = writer }
    }

    @MainActor func stop() {
        try? lease?.close()
        lease = nil
    }

    enum SettingsAccessResult {
        case granted, cancelled, failed
    }

    @MainActor static func requestSettingsAccess(from window: NSWindow?) async -> SettingsAccessResult {
        if let scope = settingsScope(), scope.startAccessingSecurityScopedResource() {
            scope.stopAccessingSecurityScopedResource()
            return .granted
        }
        let target = settingsFile.standardizedFileURL
        let directory = target.deletingLastPathComponent()
        let delegate = SettingsFilePanelDelegate(target: target)
        let panel = NSOpenPanel()
        panel.delegate = delegate
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.prompt = L("Allow")
        panel.message = L("Select com.apple.universalaccess.plist to allow MaskPad to change Live Activity settings during masking.")
        func fileNumber() -> NSNumber? {
            (try? FileManager.default.attributesOfItem(atPath: target.path)[.systemFileNumber]) as? NSNumber
        }
        let initialFileNumber = fileNumber()
        // A file URL opens its containing directory and selects the requested file.
        panel.directoryURL = target
        let refresh = Task { @MainActor in
            var previous = initialFileNumber
            while (try? await Task.sleep(for: .milliseconds(250))) != nil {
                let current = fileNumber()
                guard current != previous else { continue }
                previous = current
                // cfprefsd replaces the plist atomically. The panel can retain the old file reference.
                let shownPath = panel.directoryURL?.standardizedFileURL.path
                if shownPath == directory.path || shownPath == target.path {
                    // Leave the directory so the panel drops the old file reference, then select the
                    // replacement. Going directory -> target keeps the stale reference and Allow fails.
                    panel.directoryURL = directory.deletingLastPathComponent()
                    panel.directoryURL = target
                }
            }
        }
        defer { refresh.cancel() }
        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = await panel.begin()
        }
        withExtendedLifetime(delegate) {}
        guard response == .OK else { return .cancelled }
        guard let url = panel.url, url.standardizedFileURL == target,
              let bookmark = try? url.bookmarkData(options: .withSecurityScope)
        else { return .failed }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        return .granted
    }

    private final class SettingsFilePanelDelegate: NSObject, NSOpenSavePanelDelegate {
        let target: URL

        init(target: URL) { self.target = target }

        func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
            url.standardizedFileURL == target || url.hasDirectoryPath
        }
    }

    static func recoverOnLaunch() {
        guard #available(macOS 27.3, *),
              let journal = try? journalURL(),
              FileManager.default.fileExists(atPath: journal.path)
        else { return }
        _ = launch(restoreArgument, input: FileHandle.nullDevice)
    }

    private static func launch(_ argument: String, input: Any) -> Bool {
        guard let executable = Bundle.main.executableURL else { return false }
        let process = Process()
        process.executableURL = executable
        process.arguments = [argument]
        process.standardInput = input
        do {
            try process.run()
            return true
        } catch {
            Log.mask.error("Could not start Override worker: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static func runWorker(arguments: [String]) -> Int32? {
        guard arguments.count == 2,
              let argument = arguments.last,
              argument == watchArgument || argument == restoreArgument
        else { return nil }
        guard #available(macOS 27.3, *), let system = OverrideActivitySystem.macOS()
        else { return 1 }
        let scope = settingsScope()
        let accessed = scope?.startAccessingSecurityScopedResource() == true
        defer { if accessed { scope?.stopAccessingSecurityScopedResource() } }
        do {
            let journal = try journalURL()
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let restored = try OverrideActivityWorker.run(
                system: system, journal: journal,
                lease: argument == watchArgument ? STDIN_FILENO : nil
            )
            if !restored { Log.mask.error("Override settings could not be restored; recovery is pending") }
            return restored ? 0 : 1
        } catch {
            Log.mask.error("Override worker failed: \(error.localizedDescription, privacy: .public)")
            return 1
        }
    }

    private static func settingsScope() -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                 bookmarkDataIsStale: &stale),
              url.standardizedFileURL == settingsFile.standardizedFileURL
        else { return nil }
        if stale, let refreshed = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
        }
        return url
    }

    private static func journalURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return support.appendingPathComponent("com.gicek.maskpad.override", isDirectory: true)
            .appendingPathComponent("restore.json")
    }
}

struct OverrideActivitySystem {
    var clients: () -> Set<String>
    var hiddenClients: () -> Set<String>?
    /// False means the setter rejected the change. A submitted change still needs readback.
    var setHidden: (String, Bool) -> Bool

    private static let domain = "com.apple.universalaccess"

    static func macOS() -> Self? {
        typealias Write = @convention(c) (CFString, Bool) -> Bool
        // Used only by the short-lived worker. Keep the library open for the lifetime of these closures.
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY) else { return nil }
        guard let writeSymbol = dlsym(library, "_AXAPIUsageSetLiveActivityHiddenForClient") else {
            dlclose(library)
            return nil
        }
        let write = unsafeBitCast(writeSymbol, to: Write.self)
        // MaskPad's own input blocking starts Override before macOS reports it, so hide it up front.
        let own = Set([Bundle.main.bundleIdentifier].compactMap { $0 })
        return Self(clients: { reportedClients().union(own) }, hiddenClients: savedHiddenClients, setHidden: { client, hidden in
            guard write(client as CFString, hidden) else { return false }
            _ = CFPreferencesAppSynchronize(domain as CFString)
            return true
        })
    }

    private static func savedHiddenClients() -> Set<String>? {
        // A separate process reads cfprefsd's current values without the setter's local cache or
        // the lag of reading the preferences file directly.
        let command = Process()
        let output = Pipe()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        command.arguments = ["export", domain, "-"]
        command.standardInput = FileHandle.nullDevice
        command.standardOutput = output
        command.standardError = FileHandle.nullDevice
        do { try command.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        guard command.terminationStatus == 0,
              let settings = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        guard let value = settings["APIUsageLiveActivityHiddenClients"] else { return [] }
        return (value as? [String]).map(Set.init)
    }

    private static func reportedClients() -> Set<String> {
        CFPreferencesAppSynchronize(domain as CFString)
        guard let data = CFPreferencesCopyValue("DisplayInUseState" as CFString, domain as CFString,
                                                kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data
        else { return [] }
        return reportedClients(in: data)
    }

    static func reportedClients(in data: Data) -> Set<String> {
        guard let state = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        let ongoing = state["clients"] as? [[String: Any]] ?? []
        let recentUsage = state["usage"] as? [[String: Any]] ?? []
        // macOS also keeps the activity alive for the sources in its recent usage list.
        // Targets are the apps that were accessed and have no Override setting to change.
        return Set(ongoing.compactMap { identity(in: $0["client"]) })
            .union(recentUsage.compactMap { identity(in: $0["source"]) })
    }

    private static func identity(in value: Any?) -> String? {
        guard let client = value as? [String: Any],
              let key = client["identityKey"] as? String,
              let prefix = ["bundle:", "path:"].first(where: { key.hasPrefix($0) }),
              key.count > prefix.count
        else { return nil }
        return String(key.dropFirst(prefix.count))
    }
}

struct OverrideActivityWorker {
    let system: OverrideActivitySystem
    let journal: URL
    private(set) var pending: Set<String>

    init(system: OverrideActivitySystem, journal: URL) throws {
        self.system = system
        self.journal = journal
        do {
            pending = try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: journal))
        } catch CocoaError.fileReadNoSuchFile {
            pending = []
        }
    }

    /// The inactive helper only replays a journal. The active one waits for a previous worker if
    /// the mask is re-engaged before its cleanup finishes.
    static func run(system: OverrideActivitySystem, journal: URL, lease: Int32?) throws -> Bool {
        let lockURL = journal.deletingLastPathComponent().appendingPathComponent("restore.lock")
        var lock = try SingleInstanceLock.acquire(at: lockURL)
        while lock == nil {
            guard let lease, leaseIsOpen(lease, timeout: 200) else { return lease == nil }
            lock = try SingleInstanceLock.acquire(at: lockURL)
        }
        return try withExtendedLifetime(lock) {
            var worker = try Self(system: system, journal: journal)
            guard try worker.reconcile() else { return false }
            guard let lease else { return true }
            do {
                while leaseIsOpen(lease, timeout: 0) {
                    try worker.moveCurrentClients(whileActive: { leaseIsOpen(lease, timeout: 0) })
                    if !leaseIsOpen(lease, timeout: 1_000) { break }
                }
            } catch {
                _ = try? worker.reconcile()
                throw error
            }
            return try worker.reconcile()
        }
    }

    mutating func moveCurrentClients(whileActive: () -> Bool = { true }) throws {
        let candidates = system.clients().subtracting(pending)
        guard !candidates.isEmpty, let hidden = system.hiddenClients() else { return }
        for client in candidates.subtracting(hidden).sorted() {
            guard whileActive() else { return }
            // Journal before submitting. Keep accepted writes through recovery even if they
            // become visible late. A rejected write is eligible for another sweep.
            try save(pending.union([client]))
            if !system.setHidden(client, true) { try save(pending.subtracting([client])) }
        }
    }

    mutating func restore(discardUnobserved: Bool = false) throws {
        guard !pending.isEmpty, let hidden = system.hiddenClients() else { return }
        let observed = pending.intersection(hidden)
        for client in observed.sorted() { _ = system.setHidden(client, false) }
        guard let after = system.hiddenClients() else { return }
        let restored = (discardUnobserved ? pending : observed).subtracting(after)
        let remaining = pending.subtracting(restored)
        if remaining != pending { try save(remaining) }
    }

    /// Give submitted writes a second to appear after the lease closes. A write that is already
    /// visible and then confirmed restored can be cleared immediately.
    private mutating func reconcile() throws -> Bool {
        for _ in 0..<4 {
            try restore()
            if pending.isEmpty { return true }
            usleep(250_000)
        }
        try restore(discardUnobserved: true)
        return pending.isEmpty
    }

    private mutating func save(_ clients: Set<String>) throws {
        if clients.isEmpty {
            try FileManager.default.removeItem(at: journal)
        } else {
            try JSONEncoder().encode(clients.sorted()).write(to: journal, options: .atomic)
        }
        pending = clients
    }

    private static func leaseIsOpen(_ descriptor: Int32, timeout: Int32) -> Bool {
        var watch = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        var ready: Int32
        repeat {
            ready = poll(&watch, 1, timeout)
        } while ready < 0 && errno == EINTR
        return ready == 0
    }
}
