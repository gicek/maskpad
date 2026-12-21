import SwiftUI

struct InputPermissionDetails: View {
    @Environment(\.dismiss) private var dismiss
    var language: AppLanguage = .current
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 68, height: 68)
                    .accessibilityHidden(true)
                Text(L("Why MaskPad needs access", language: language))
                    .font(.title.bold()).multilineTextAlignment(.center)
            }
            HStack(spacing: 12) {
                Image(systemName: "keyboard.fill")
                    .font(.title2).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 10))
                Text(L("System & App Protection Override", language: language))
                    .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                Button(L("Open System Settings", language: language), action: openSettings)
                    .buttonStyle(.borderedProminent).controlSize(.large).fixedSize()
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator.opacity(0.5)))

            VStack(alignment: .leading, spacing: 16) {
                detail("hand.raised", L("MaskPad requests full control of your Mac so it can block local keyboard and mouse input across all apps while the mask is on.", language: language))
                detail("key", L("You can still enter your unlock code. If you forget it, you can ask MaskPad to lock your Mac.", language: language))
                detail("lock.shield", L("MaskPad doesn’t use this access to open your photos, messages, emails or files, view your browsing history, act on websites for you or log what you type.", language: language))
            }
            Divider()
            HStack(spacing: 16) {
                Text(L("You can revoke access in System Settings at any time.", language: language))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(L("Cancel", language: language), role: .cancel) { dismiss() }
                    .buttonStyle(.bordered).keyboardShortcut(.cancelAction)
            }
        }
        .padding(28)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
                .frame(width: 24).accessibilityHidden(true)
            Text(text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
