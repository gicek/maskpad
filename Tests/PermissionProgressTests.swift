import CoreGraphics
import Testing
@testable import MaskPad

struct PermissionProgressTests {
    let panel = CGSize(width: 304, height: 420)
    let screen = CGRect(x: -1600, y: 40, width: 1600, height: 900)
    let window = CGRect(x: -1200, y: 100, width: 740, height: 680)

    @Test func prefersRightThenSwitchesLeft() {
        let right = PermissionProgress.dock(panel, beside: window, visible: screen)
        #expect(right.minX == window.maxX + 8)
        #expect(right.midY == window.midY)
        let moved = window.offsetBy(dx: 340, dy: 0)
        let left = PermissionProgress.dock(panel, beside: moved, visible: screen)
        #expect(left.maxX == moved.minX - 8)
    }

    @Test func crampedDisplay() {
        let small = CGRect(x: -1300, y: 200, width: 920, height: 400)
        let result = PermissionProgress.dock(panel, beside: window, visible: small)
        #expect(small.contains(result))
        #expect(result.minX == small.minX + 8)
    }

    @Test func cancelAndRetry() {
        var progress = PermissionProgress()
        let menu = CGRect(x: -940, y: 80, width: 160, height: 110)
        progress.update(menu: menu, sheet: nil, authenticating: false)
        #expect(progress.step == .select)
        progress.update(menu: nil, sheet: nil, authenticating: false)
        #expect(progress.step == .add)
        progress.click(CGPoint(x: -940, y: 170), in: window)
        #expect(progress.step == .select)
        progress.update(menu: menu, sheet: nil, authenticating: false)
        progress.click(CGPoint(x: -880, y: 100), in: window)
        #expect(progress.step == .overrideProtection)
        progress.click(CGPoint(x: window.midX - 160, y: window.midY - 135), in: window)
        #expect(progress.step == .review)
        progress.update(menu: nil, sheet: nil, authenticating: true)
        #expect(progress.step == .authenticate)
    }

    @Test func offsetReviewSheetSurvivesTransition() {
        // Retina screenshot converted to points, with AppKit's upward y axis.
        let settings = CGRect(x: 0, y: 181, width: 741, height: 685)
        let warning = CGRect(x: 101, y: 22, width: 540, height: 792)
        let dialog = PermissionProgress.dialog(in: [warning], over: settings)
        #expect(dialog == warning)
        var progress = PermissionProgress()
        progress.update(menu: nil, sheet: CGRect(x: 101, y: 354, width: 540, height: 338), authenticating: false)
        #expect(progress.step == .overrideProtection)
        progress.click(CGPoint(x: 180, y: 385), in: settings)
        #expect(progress.step == .review)
        for _ in 0..<3 {
            progress.update(menu: nil, sheet: nil, authenticating: false)
            #expect(progress.step == .review)
        }
        for _ in 0..<12 {
            progress.update(menu: nil, sheet: dialog, authenticating: false)
            #expect(progress.step == .review)
        }
        for _ in 0..<6 {
            progress.update(menu: nil, sheet: nil, authenticating: false)
        }
        #expect(progress.step == .add)
        progress.update(menu: nil, sheet: dialog, authenticating: false)
        #expect(progress.step == .review)
    }

    @Test func authenticationOverReview() {
        let settings = CGRect(x: 158, y: 229, width: 740, height: 684)
        let warning = CGRect(x: 258, y: 70, width: 540, height: 791)
        let touchID = CGRect(x: 398, y: 402, width: 260, height: 337)
        var progress = PermissionProgress()
        progress.update(menu: nil, sheet: warning, authenticating: false)
        progress.click(CGPoint(x: 745, y: 300), in: settings)
        #expect(progress.step == .review)
        progress.click(CGPoint(x: 400, y: 102), in: settings)
        for _ in 0..<12 {
            progress.update(menu: nil, sheet: warning, authenticating: false)
            #expect(progress.step == .authenticate)
        }
        progress.click(CGPoint(x: 528, y: 468), in: settings)
        #expect(progress.step == .authenticate)
        progress.click(CGPoint(x: 528, y: 432), in: settings)
        #expect(progress.step == .authenticate)
        progress.update(menu: nil, sheet: warning, authenticating: false, now: .now + .seconds(2))
        #expect(progress.step == .review)
        let visible = PermissionProgress.hasAuthenticationPanel([touchID], over: settings, sheet: warning)
        #expect(visible)
        #expect(!PermissionProgress.hasAuthenticationPanel([touchID.offsetBy(dx: 300, dy: 0)], over: settings, sheet: warning))
        progress.update(menu: nil, sheet: warning, authenticating: visible)
        #expect(progress.step == .authenticate)
        let start = ContinuousClock.now
        progress.update(menu: nil, sheet: warning, authenticating: false, now: start)
        #expect(progress.step == .authenticate)
        progress.update(menu: nil, sheet: warning, authenticating: false, now: start + .seconds(2))
        #expect(progress.step == .review)
    }

    @Test func unrelatedAuthenticationAndDismissedDialogs() {
        var progress = PermissionProgress()
        #expect(!progress.expectsAuthentication(over: nil))
        let warning = CGRect(x: 258, y: 70, width: 540, height: 791)
        #expect(progress.expectsAuthentication(over: warning))
        progress.update(menu: nil, sheet: warning, authenticating: false)
        #expect(progress.expectsAuthentication(over: nil))
        let start = ContinuousClock.now
        progress.update(menu: nil, sheet: nil, authenticating: true, now: start)
        progress.update(menu: nil, sheet: nil, authenticating: false, now: start + .milliseconds(100))
        #expect(progress.step == .authenticate)
        progress.update(menu: nil, sheet: nil, authenticating: false, now: start + .seconds(2))
        #expect(progress.step == .add)
        #expect(!progress.expectsAuthentication(over: nil))
    }

    @Test func finishingAuthenticationDoesNotFlashEarlierSteps() {
        var progress = PermissionProgress()
        let warning = CGRect(x: 258, y: 70, width: 540, height: 791)
        let start = ContinuousClock.now
        for tick in 0...14 {
            // Touch ID closes, password prompt opens, then both sheets close before AX updates.
            progress.update(menu: nil, sheet: tick < 9 ? warning : nil,
                            authenticating: tick == 0 || tick == 5,
                            now: start + .milliseconds(120 * tick))
            #expect(progress.step == .authenticate)
        }
    }
}
