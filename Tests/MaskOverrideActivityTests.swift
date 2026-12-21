import Foundation
import Testing
@testable import MaskPad

struct MaskOverrideActivityTests {
    @Test func includesRecentUsageSourcesAndExcludesTargets() throws {
        let state: [String: Any] = [
            "clients": [["client": ["identityKey": "bundle:ongoing"]]],
            "usage": [
                ["source": ["identityKey": "bundle:ongoing"], "target": ["identityKey": "bundle:target"]],
                ["source": ["identityKey": "path:/Applications/Recent.app"]],
                ["source": ["identityKey": "bundle:"]],
            ],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
        #expect(OverrideActivitySystem.reportedClients(in: data) == ["ongoing", "/Applications/Recent.app"])
    }

    private final class System {
        var clients: Set<String> = []
        var hidden: Set<String> = []
        var queued: Set<String> = []
        var rejectsWrites = false
        var rejectsReads = false
        var delaysHiding = false

        var backend: OverrideActivitySystem {
            OverrideActivitySystem(clients: { self.clients },
                                   hiddenClients: { self.rejectsReads ? nil : self.hidden },
                                   setHidden: { client, hidden in
                guard !self.rejectsWrites else { return false }
                if hidden && self.delaysHiding {
                    self.queued.insert(client)
                } else if hidden {
                    self.hidden.insert(client)
                } else {
                    self.hidden.remove(client)
                }
                return true
            })
        }
    }

    @Test func restoresAWriteThatArrivesAfterTheFirstUnlockReadback() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["late write", "already hidden"]
            system.hidden = ["already hidden"]
            system.delaysHiding = true
            let lease = Pipe()
            let watchdog = leaseWatchdog(lease)
            defer { watchdog.cancel() }
            var readsAfterUnlock = 0
            var backend = system.backend
            backend.hiddenClients = {
                let snapshot = system.hidden
                if !system.queued.isEmpty {
                    readsAfterUnlock += 1
                    if readsAfterUnlock == 2 {
                        system.hidden.formUnion(system.queued)
                        system.queued.removeAll()
                    }
                }
                return snapshot
            }
            backend.setHidden = { client, hidden in
                let submitted = system.backend.setHidden(client, hidden)
                if hidden { try? lease.fileHandleForWriting.close() }
                return submitted
            }

            let recovered = try OverrideActivityWorker.run(system: backend, journal: journal,
                                                           lease: lease.fileHandleForReading.fileDescriptor)
            #expect(recovered)
            #expect(readsAfterUnlock == 2)
            #expect(system.hidden == ["already hidden"])
            #expect(!FileManager.default.fileExists(atPath: journal.path))
        }
    }

    @Test func unreadableSettingsAreLeftForRecovery() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["initial"]
            var worker = try OverrideActivityWorker(system: system.backend, journal: journal)
            try worker.moveCurrentClients()

            system.rejectsReads = true
            system.clients.insert("late")
            try worker.moveCurrentClients()
            try worker.restore()
            #expect(worker.pending == ["initial"])
            #expect(system.hidden == ["initial"])

            system.rejectsReads = false
            try worker.restore()
            #expect(system.hidden.isEmpty)
        }
    }

    private func withJournal(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("restore.json"))
    }

    private func leaseWatchdog(_ lease: Pipe) -> DispatchWorkItem {
        let writer = lease.fileHandleForWriting
        let watchdog = DispatchWorkItem { try? writer.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(5), execute: watchdog)
        return watchdog
    }

    @Test func movesLateClientsAndRestoresOnlyItsOwnChanges() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["initial", "already hidden"]
            system.hidden = ["already hidden", "unrelated"]
            var worker = try OverrideActivityWorker(system: system.backend, journal: journal)
            try worker.moveCurrentClients()
            #expect(worker.pending == ["initial"])

            system.clients = ["late", "already hidden"]
            try worker.moveCurrentClients()
            #expect(system.hidden == ["initial", "late", "already hidden", "unrelated"])

            try worker.restore()
            #expect(system.hidden == ["already hidden", "unrelated"])
            #expect(!FileManager.default.fileExists(atPath: journal.path))
        }
    }

    @Test func failedRestoreKeepsJournalForNextLaunch() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["client"]
            var worker = try OverrideActivityWorker(system: system.backend, journal: journal)
            try worker.moveCurrentClients()

            system.rejectsWrites = true
            try worker.restore()
            #expect(worker.pending == ["client"])
            system.rejectsWrites = false
            #expect(try OverrideActivityWorker.run(system: system.backend, journal: journal, lease: nil))
            #expect(system.hidden.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: journal.path))
        }
    }

    @Test func retriesRejectedHideWhileMasked() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["client"]
            system.rejectsWrites = true
            var worker = try OverrideActivityWorker(system: system.backend, journal: journal)
            try worker.moveCurrentClients()
            #expect(worker.pending.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: journal.path))

            system.rejectsWrites = false
            try worker.moveCurrentClients()
            #expect(system.hidden == ["client"])
            #expect(worker.pending == ["client"])
        }
    }

    @Test func leavesSomeoneElsesChangeAloneAfterRejectedHide() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["client"]
            system.rejectsWrites = true
            var worker = try OverrideActivityWorker(system: system.backend, journal: journal)
            try worker.moveCurrentClients()

            system.rejectsWrites = false
            system.hidden.insert("client")
            try worker.moveCurrentClients()
            try worker.restore()
            #expect(worker.pending.isEmpty)
            #expect(system.hidden == ["client"])
        }
    }

    @Test func startsWatchingAfterAnOldJournalRecoversOnRetry() throws {
        try withJournal { journal in
            let system = System()
            system.clients = ["old"]
            var previous = try OverrideActivityWorker(system: system.backend, journal: journal)
            try previous.moveCurrentClients()

            system.clients = ["new"]
            let lease = Pipe()
            let watchdog = leaseWatchdog(lease)
            defer { watchdog.cancel() }
            var firstRead = true
            var hidNewClient = false
            var backend = system.backend
            backend.hiddenClients = {
                if firstRead {
                    firstRead = false
                    return nil
                }
                return system.hidden
            }
            backend.setHidden = { client, hidden in
                let submitted = system.backend.setHidden(client, hidden)
                if client == "new" && hidden {
                    hidNewClient = true
                    try? lease.fileHandleForWriting.close()
                }
                return submitted
            }
            let recovered = try OverrideActivityWorker.run(system: backend, journal: journal,
                                                           lease: lease.fileHandleForReading.fileDescriptor)
            #expect(recovered)
            #expect(hidNewClient)
            #expect(system.hidden.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: journal.path))
        }
    }

    @MainActor
    @Test func settingDefaultsOffAndPersistsOptIn() throws {
        let suite = "com.gicek.maskpad.tests.override.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MaskSettings(defaults: defaults, isExistingInstall: { true })
        #expect(!settings.movesOverrideToMenuBar)
        settings.movesOverrideToMenuBar = true
        let reloaded = MaskSettings(defaults: defaults, isExistingInstall: { false })
        #expect(reloaded.movesOverrideToMenuBar)
    }
}
