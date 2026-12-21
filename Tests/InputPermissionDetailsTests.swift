import SwiftUI
import Testing
@testable import MaskPad

@MainActor
struct InputPermissionDetailsTests {
    @Test func systemWideAccessConstantsResolveOnSupportedSystems() throws {
        guard #available(macOS 27.3, *) else { return }
        let target = try #require(InputPermission.globalTarget)
        #expect(!target.key.isEmpty)
        #expect(!target.value.isEmpty)
        #expect(target.key != target.value)
    }

    @Test func permissionButtonsHaveNoEllipses() {
        for language in AppLanguage.allCases where language != .system {
            let titles = [L("Allow", language: language), L("Open System Settings", language: language),
                          L("Cancel", language: language), L("Back", language: language)]
            for title in titles {
                #expect(!title.isEmpty)
                #expect(!title.contains("…") && !title.contains("...") && !title.contains("⋯"))
            }
        }
    }

    @Test func fitsSettingsWindowWithoutRequestingAccess() {
        for language in AppLanguage.allCases where language != .system {
            var requested = false
            let view = InputPermissionDetails(language: language) { requested = true }
            let host = NSHostingView(rootView: view)
            let size = host.fittingSize
            #expect(size.width <= SettingsMetrics.windowSize.width)
            #expect(size.height <= SettingsMetrics.windowSize.height, "Sheet too tall for \(language.rawValue): \(size)")
            #expect(!requested)
        }
    }
}
