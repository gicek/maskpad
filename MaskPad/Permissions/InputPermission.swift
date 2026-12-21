@preconcurrency import ApplicationServices

@MainActor
enum InputPermission {
    /// Only called after the user chooses Open System Settings.
    @available(macOS 27.3, *)
    static func request() -> Bool {
        hasGlobalInputAccess(prompt: true)
    }

    /// Whether local input can be blocked, i.e. Accessibility is granted. Checked by every engage path.
    ///
    /// Read live, not cached: idle auto-engage happens when nobody's around, so a cache could be hours old.
    static var isGranted: Bool {
        if #available(macOS 27.3, *) {
            return hasGlobalInputAccess(prompt: false)
        }
        return AXIsProcessTrusted()
    }

    // CI can build with the 27.0 SDK. Resolve the two exported CFString constants
    // on the running OS and refuse to treat per-app trust as system-wide access.
    @available(macOS 27.3, *)
    static let globalTarget: (key: String, value: String)? = {
        guard let framework = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
        else { return nil }
        defer { dlclose(framework) }
        func constant(_ name: String) -> String? {
            guard let symbol = dlsym(framework, name) else { return nil }
            return symbol.load(as: Unmanaged<CFString>.self).takeUnretainedValue() as String
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let value = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (key, value)
    }()

    // On 27.3 AXIsProcessTrusted() can succeed for a single app. The HID tap is system-wide.
    @available(macOS 27.3, *)
    private static func hasGlobalInputAccess(prompt: Bool) -> Bool {
        guard let target = globalTarget else { return false }
        let options: [String: Any] = [
            target.key: target.value,
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}
