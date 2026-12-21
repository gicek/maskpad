import AppKit

/// Window metadata in AppKit coordinates. No screenshots or AX access required.
struct SettingsWindowSnapshot {
    let pid: pid_t
    let frame: CGRect
    let windows: [CGRect]
    let panels: [CGRect]
    let authenticationVisible: Bool

    @MainActor
    static func capture(onScreenOnly: Bool = true) -> Self? {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly, .excludeDesktopElements] : [.excludeDesktopElements]
        guard let pid = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .first?.processIdentifier,
              let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]]
        else { return nil }

        // Prefer width because the review sheet can have more area than the main window.
        var windows: [CGRect] = []
        var panels: [CGRect] = []
        var authenticationVisible = false
        guard let primary = NSScreen.screens.first else { return nil }
        var best: CGRect?
        for info in infoList {
            if let owner = info[kCGWindowOwnerName] as? String,
               owner == "SecurityAgent" || owner == "LocalAuthenticationRemoteService",
               let bounds = info[kCGWindowBounds] as? [String: CGFloat],
               let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
               rect.width > 220, rect.height > 100 {
                authenticationVisible = true
            }
            guard let boundsDict = info[kCGWindowBounds] as? [String: CGFloat],
                  var frame = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            frame.origin.y = primary.frame.height - frame.maxY
            if (235...375).contains(frame.width), frame.height >= 200 { panels.append(frame) }
            guard let ownerPID = info[kCGWindowOwnerPID] as? pid_t, ownerPID == pid,
                  let layer = info[kCGWindowLayer] as? Int else { continue }
            windows.append(frame)
            guard layer == 0, frame.width >= 300, frame.height >= 200 else { continue }
            if let best, best.width > frame.width || (best.width == frame.width && best.height >= frame.height) {
                continue
            }
            best = frame
        }
        guard let best else { return nil }
        return Self(pid: pid, frame: best, windows: windows.filter { $0 != best },
                    panels: panels, authenticationVisible: authenticationVisible)
    }
}
