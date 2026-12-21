import CoreGraphics

// Before trust is granted we can see window geometry, but not the controls inside a sheet.
// These hints only move the highlight. Only the AX check can complete the guide.
struct PermissionProgress {
    var step = PermissionStep.add
    var menu: CGRect?
    var sheet: CGRect?

    private var missingSheetSamples = 0
    private var pendingAuthentication = false
    private var dismissedAt: ContinuousClock.Instant?

    // A system authentication agent may also be serving an unrelated app.
    func expectsAuthentication(over reviewSheet: CGRect?) -> Bool {
        step == .review || step == .authenticate || (reviewSheet?.height ?? 0) >= 480
    }

    // Some authentication panels belong to Settings, others to a separate system process.
    static func hasAuthenticationPanel(_ panels: [CGRect], over frame: CGRect, sheet: CGRect?) -> Bool {
        guard let sheet, sheet.height >= 480 else { return false }
        return panels.contains {
            (235...375).contains($0.width) && (200...520).contains($0.height) &&
            abs($0.midX - frame.midX) < 30 && abs($0.midY - frame.midY) < 60
        }
    }

    static func dialog(in windows: [CGRect], over frame: CGRect) -> CGRect? {
        // The review sheet can extend below Settings when constrained by the menu bar.
        windows.first {
            (390...650).contains($0.width) && $0.height > 150 && $0.width < frame.width &&
            abs($0.midX - frame.midX) < 45 &&
            (abs($0.midY - frame.midY) < 90 ||
             ($0.height >= 480 && $0.intersection(frame).height >= frame.height * 0.6))
        }
    }

    mutating func update(menu newMenu: CGRect?, sheet newSheet: CGRect?, authenticating: Bool,
                         now: ContinuousClock.Instant = .now) {
        // Authentication closes before the permission change is published. Keep step 5
        // through that gap and through Touch ID → password transitions.
        if step == .authenticate && !authenticating && newMenu == nil &&
            (!pendingAuthentication || newSheet == nil) {
            let start = dismissedAt ?? now
            dismissedAt = start
            guard now - start >= .milliseconds(1500) else { return }
        } else {
            dismissedAt = nil
        }
        // During the sheet replacement, WindowServer can briefly report neither dialog.
        if newSheet == nil, sheet != nil, newMenu == nil, !authenticating, missingSheetSamples < 4 {
            missingSheetSamples += 1
            return
        }
        missingSheetSamples = 0
        defer { menu = newMenu; sheet = newSheet }

        if authenticating || newSheet == nil || newMenu != nil { pendingAuthentication = false }
        if authenticating || pendingAuthentication {
            step = .authenticate
        } else if newMenu != nil, menu == nil {
            step = .select
        } else if let newSheet {
            // Recover even if the click or the entire preceding sheet was missed.
            if newSheet.height >= 480 {
                step = .review
            } else if sheet == nil && (step == .select || step == .add) {
                step = .overrideProtection
            } else if let sheet, newSheet.height - sheet.height > 32 && step == .overrideProtection {
                step = .review
            }
        } else if (menu != nil && step == .select) || sheet != nil || step == .authenticate {
            step = .add
        }
    }

    mutating func select(_ selection: PermissionStep) {
        dismissedAt = nil
        pendingAuthentication = selection == .authenticate
        step = selection
    }

    mutating func click(_ point: CGPoint, in frame: CGRect) {
        // The review sheet may extend below the main window. Check its footer first.
        if let sheet, sheet.height >= 480, sheet.contains(point) {
            let allow = CGRect(x: sheet.minX + 16, y: sheet.minY + 16,
                               width: sheet.width * 0.51, height: 32)
            if step == .review && allow.contains(point) {
                dismissedAt = nil
                pendingAuthentication = true
                step = .authenticate
            } else if pendingAuthentication &&
                        (point.y < sheet.minY + 70 ||
                         (abs(point.x - frame.midX) < 115 && (-160 ... -118).contains(point.y - frame.midY))) {
                // Touch ID Cancel lies below Use Password. Some secure panels are absent from the window list.
                pendingAuthentication = false
                dismissedAt = .now
            }
            return
        }
        if let menu, menu.contains(point) {
            step = point.y < menu.maxY - 32 ? .overrideProtection : .select
            return
        }
        guard frame.contains(point) else { return }
        // The content pane is about 508 pt wide with the sidebar visible.
        let x = point.x - frame.midX
        let y = point.y - frame.midY
        if (400...530).contains(frame.maxX - point.x), point.y < frame.minY + 165, sheet == nil {
            step = .select
        } else if step == .overrideProtection, (-280 ... -50).contains(x), (-205 ... -85).contains(y) {
            step = .review
        } else if step == .overrideProtection, abs(x) < 80, (-205 ... -85).contains(y) {
            step = .add
        }
    }

    static func dock(_ size: CGSize, beside window: CGRect, visible: CGRect) -> CGRect {
        let bounds = visible.insetBy(dx: 8, dy: 8)
        let right = bounds.maxX - window.maxX - 8
        let left = window.minX - bounds.minX - 8
        let useRight = right >= size.width || (left < size.width && right > left)
        let x = useRight ? window.maxX + 8 : window.minX - size.width - 8
        let height = min(size.height, bounds.height)
        return CGRect(x: min(max(x, bounds.minX), bounds.maxX - size.width),
                      y: min(max(window.midY - height / 2, bounds.minY), bounds.maxY - height),
                      width: size.width, height: height)
    }
}
