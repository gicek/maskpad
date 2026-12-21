import Foundation
import Security
import Testing
@testable import MaskPad

struct AutoEngageRegressionTests {
    let now = Date(timeIntervalSince1970: 1000)

    @Test func failureReleasesStandbyUntilSuccess() {
        var state = AutoEngageState()
        #expect(state.shouldHold(armed: true, permitted: true, locked: false))
        state.recordFailure(true)
        for _ in 0..<3 {
            state.observeLock(false, at: now)
            #expect(!state.shouldHold(armed: true, permitted: true, locked: false))
        }
        #expect(state.eligible(token: state.generation, threshold: 60, idle: 61, now: now))
        state.recordFailure(false)
        #expect(state.shouldHold(armed: true, permitted: true, locked: false))
        #expect(!state.shouldHold(armed: true, permitted: false, locked: false))
        #expect(!state.shouldHold(armed: false, permitted: true, locked: false))
        #expect(!state.shouldHold(armed: true, permitted: true, locked: true))
    }

    @Test func activityDuringProbeRejectsResult() {
        var state = AutoEngageState()
        let token = state.generation
        #expect(state.eligible(token: token, threshold: 60, idle: 60, now: now))
        #expect(!state.eligible(token: token, threshold: 60, idle: 0, now: now))
        state.activity(at: now)
        #expect(!state.eligible(token: token, threshold: 60, idle: 600, now: now))
        #expect(!state.eligible(token: state.generation, threshold: 60, idle: 600, now: now))
    }

    @Test func disabledOrReconfiguredDuringProbe() {
        var state = AutoEngageState()
        let token = state.generation
        #expect(!state.eligible(token: token, threshold: 0, idle: 600, now: now))
        state.invalidate()
        #expect(!state.eligible(token: token, threshold: 60, idle: 600, now: now))
        #expect(state.eligible(token: state.generation, threshold: 60, idle: 600, now: now))
    }

    @Test func rapidLockUnlockRestartsIdleEvenWithoutHID() {
        var state = AutoEngageState()
        let token = state.generation
        state.observeLock(true, at: now)
        #expect(!state.eligible(token: state.generation, threshold: 60, idle: 600, now: now))
        state.observeLock(false, at: now)
        state.observeLock(false, at: now.addingTimeInterval(25))
        #expect(!state.eligible(token: state.generation, threshold: 60, idle: 600, now: now.addingTimeInterval(59)))
        #expect(state.eligible(token: state.generation, threshold: 60, idle: 600, now: now.addingTimeInterval(60)))
        #expect(!state.eligible(token: token, threshold: 60, idle: 600, now: now.addingTimeInterval(60)))
    }

    @Test func cooldownUsesElapsedTimeIncludingSleep() {
        var state = MaskUnlockState()
        for _ in 0..<30 { _ = state.appendDigit("0", now: now, verify: { _ in false }) }
        #expect(state.isThrottled(at: MaskClock.date(base: now, elapsed: .milliseconds(29999))))
        #expect(!state.isThrottled(at: MaskClock.date(base: now, elapsed: .seconds(30))))
    }
}

@MainActor
struct KeychainRegressionTests {
    @Test func deletionFailurePreservesCache() throws {
        let code = try #require(MaskPasscode.make(code: "123456"))
        let data = try JSONEncoder().encode(code)
        let store = MaskPasscodeStore(memoryOnly: false, read: { _ in (errSecSuccess, data) },
                                      delete: { _ in errSecInteractionNotAllowed })
        #expect(store.hasPasscode)
        #expect(!store.clear())
        #expect(store.availability == .available)
        #expect(store.hasPasscode)
    }

    @Test func alreadyDeletedIsSuccess() {
        let store = MaskPasscodeStore(memoryOnly: false, read: { _ in (errSecItemNotFound, nil) },
                                      delete: { _ in errSecItemNotFound })
        #expect(store.clear())
        #expect(store.availability == .missing)
    }

    @Test func transientFailureCanRecoverAfterCachedSuccess() throws {
        let data = try JSONEncoder().encode(try #require(MaskPasscode.make(code: "123456")))
        var reads = 0
        let store = MaskPasscodeStore(memoryOnly: false, read: { _ in
            reads += 1
            return reads == 2 ? (errSecInteractionNotAllowed, nil) : (errSecSuccess, data)
        })
        #expect(store.hasPasscode)
        #expect(store.load() == nil)
        #expect(store.availability == .unavailable(errSecInteractionNotAllowed))
        #expect(store.hasPasscode)
        #expect(reads == 3)
    }

    @Test func malformedItemIsNotMissing() throws {
        let invalid = MaskPasscode(salt: Data(), digest: Data())
        for bytes in [Data(), try JSONEncoder().encode(invalid)] {
            let store = MaskPasscodeStore(memoryOnly: false, read: { _ in (errSecSuccess, bytes) })
            #expect(!store.hasPasscode)
            #expect(store.availability == .corrupt)
        }
    }
}

struct ServiceRegressionTests {
    @Test func sharingSessionRequiresRecognizedOutput() {
        #expect(ScreenSharingRelock.classify(nil) == .unknown)
        #expect(ScreenSharingRelock.classify("unexpected") == .unknown)
        #expect(ScreenSharingRelock.classify("Proto Local Address Foreign Address") == .inactive)
        #expect(ScreenSharingRelock.classify("tcp4 0 0 127.0.0.1.5900 127.0.0.1.123 ESTABLISHED") == .active)
    }

    @Test func probeTimesOutAndCanRunAgain() {
        let start = ContinuousClock.now
        #expect(ScreenSharingRelock.run("/bin/sleep", ["5"], timeout: 0.05) == nil)
        #expect(start.duration(to: .now) < .seconds(3))
        #expect(ScreenSharingRelock.run("/usr/bin/printf", ["ok"]) == "ok")
        #expect(ScreenSharingRelock.run("/usr/bin/false", []) == nil)
    }

    @Test func largeProbeOutputDoesNotDeadlock() {
        let result = ScreenSharingRelock.run("/usr/bin/jot", ["50000"])
        #expect(result?.hasSuffix("50000\n") == true)
    }

    @Test func statusReportsLostInputProtection() {
        #expect(MaskCommandResult.status(engaged: true, inputUnavailable: true) == .inputUnavailable)
        #expect(MaskCommandResult.status(engaged: true, inputUnavailable: false) == .on)
        #expect(MaskCommandResult.status(engaged: false, inputUnavailable: false) == .off)
    }

    @Test func verifiesTapAfterRecovery() {
        var enabled = false
        #expect(!MaskInputBlocker.restore(enabled: { enabled }, enable: {}))
        #expect(MaskInputBlocker.restore(enabled: { enabled }, enable: { enabled = true }))
        #expect(MaskInputBlocker.restore(enabled: { enabled }, enable: { Issue.record("unexpected enable") }))
        #expect(!MaskInputBlocker().ensureEnabled())
    }

    @Test @MainActor func rejectsFailedCarbonHandler() {
        #expect(!GlobalHotKeyCenter.handlerReady(status: -1, installed: true))
        #expect(!GlobalHotKeyCenter.handlerReady(status: 0, installed: false))
        #expect(GlobalHotKeyCenter.handlerReady(status: 0, installed: true))
    }

    @Test @MainActor func reconnectedDisplayRestoresOnlyItsOwnBrightness() {
        var levels: [String: Float] = ["first": 0.65, "second": 0.9]
        var saved: [String: Float] = [:]
        let recovery = BrightnessRecovery(load: { [:] }, save: { saved = $0; return true },
            read: { levels[$0] }, write: { levels[$0] = $1; return true })
        recovery.dim("first")
        levels["first"] = nil
        recovery.restore()
        #expect(saved == ["first": 0.65])
        #expect(levels["second"] == 0.9)
        levels["first"] = 0
        recovery.restore()
        #expect(levels["first"] == 0.65)
        #expect(saved.isEmpty)
    }
}

@MainActor
struct AutoEngageIntegrationTests {
    @MainActor
    final class Fixture {
        var held = false
        var attempts = 0
        var warnings = 0
        var fail = false
        var idle: TimeInterval = 90
        var permitted = true
        var session = ScreenSharingRelock.Session.inactive
        var onProbe: (() -> Void)?

        func makeService() -> MaskAutoEngage {
            var services = MaskAutoEngage.Services()
            services.hasPasscode = { true }
            services.locked = { false }
            services.engaged = { false }
            services.permitted = { self.permitted }
            services.idle = { self.idle }
            services.setAssertion = { self.held = $0 }
            services.showFailure = { self.warnings += 1 }
            services.engage = {
                self.attempts += 1
                return self.fail ? .inputBlockerUnavailable : nil
            }
            services.probe = {
                await Task.yield()
                self.onProbe?()
                return self.session
            }
            let service = MaskAutoEngage(services: services)
            service.apply(minutes: 1)
            return service
        }
    }

    @Test func failedAttemptReleasesPowerAndRetriesSilently() async {
        let fixture = Fixture()
        let service = fixture.makeService()
        defer { service.apply(minutes: 0) }
        #expect(fixture.held)
        fixture.fail = true
        await service.tick()
        #expect(!fixture.held)
        await service.tick()
        #expect(!fixture.held)
        #expect(fixture.attempts == 2 && fixture.warnings == 1)
        fixture.fail = false
        await service.tick()
        fixture.idle = 0
        await service.tick()
        #expect(fixture.held)
    }

    @Test func disablingWhileProbeRunsInvalidatesResult() async {
        let fixture = Fixture()
        let service = fixture.makeService()
        fixture.onProbe = { [weak service] in service?.apply(minutes: 0) }
        await service.tick()
        #expect(!fixture.held)
        #expect(fixture.attempts == 0)
    }

    @Test func localInputDuringProbeCancelsAttempt() async {
        let fixture = Fixture()
        let service = fixture.makeService()
        defer { service.apply(minutes: 0) }
        fixture.onProbe = { [weak fixture] in fixture?.idle = 0 }
        await service.tick()
        #expect(fixture.attempts == 0)
    }

    @Test func unknownSharingStateDoesNotMaskOrKeepAwake() async {
        let fixture = Fixture()
        let service = fixture.makeService()
        defer { service.apply(minutes: 0) }
        fixture.session = .unknown
        await service.tick()
        #expect(fixture.attempts == 0 && !fixture.held)
        fixture.session = .inactive
        await service.tick()
        #expect(fixture.attempts == 1)
    }

    @Test func revokedPermissionDuringProbeReleasesAssertion() async {
        let fixture = Fixture()
        let service = fixture.makeService()
        defer { service.apply(minutes: 0) }
        fixture.onProbe = { [weak fixture] in fixture?.permitted = false }
        await service.tick()
        #expect(!fixture.held && fixture.attempts == 0 && fixture.warnings == 1)
    }
}
