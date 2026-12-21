import AppKit
import SwiftUI

enum PermissionStep: Int, CaseIterable {
    case add, select, overrideProtection, review, authenticate

    var instruction: String {
        switch self {
        case .add: L("Click + below the app list.")
        case .select: L("Select MaskPad under Recently Requested, or click Choose App.")
        case .overrideProtection: L("Check that the dialog names MaskPad. To allow full control, click Override System Protections.")
        case .review: L("Review each warning. If you agree, click OK, then Allow System & App Protection Override.")
        case .authenticate: L("Confirm with Touch ID or your Mac password in System Settings.")
        }
    }
}

@MainActor
final class PermissionSteps: ObservableObject {
    @Published var current = PermissionStep.add
    private var progress = PermissionProgress()
    private var monitor: Any?
    private var frame = CGRect.zero
    private var settingsPID: pid_t = 0

    func start() {
        progress = PermissionProgress()
        current = .add
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == settingsPID else { return }
            progress.click(NSEvent.mouseLocation, in: frame)
            current = progress.step
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        settingsPID = 0
    }

    func select(_ step: PermissionStep) {
        progress.select(step)
        current = step
    }

    func update(_ snapshot: SettingsWindowSnapshot) -> Bool {
        frame = snapshot.frame
        settingsPID = snapshot.pid
        let front = NSWorkspace.shared.frontmostApplication
        let sheet = PermissionProgress.dialog(in: snapshot.windows, over: frame)
        let auth = progress.expectsAuthentication(over: sheet) && (
            snapshot.authenticationVisible ||
            ["com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent"].contains(front?.bundleIdentifier ?? "") ||
            PermissionProgress.hasAuthenticationPanel(snapshot.panels, over: frame, sheet: sheet)
        )
        guard auth || front?.processIdentifier == settingsPID else { return false }
        let menu = snapshot.windows.first {
            (100...380).contains($0.width) && $0.height >= 28 &&
            abs($0.minX - (frame.maxX - 485)) < 110 && $0.intersects(frame.insetBy(dx: -20, dy: -170))
        }
        progress.update(menu: menu, sheet: sheet, authenticating: auth)
        if current != progress.step {
            // The grant watcher owns dismissal, even if this sample wins the race.
            if current == .authenticate && InputPermission.isGranted { return true }
            current = progress.step
        }
        return true
    }
}

struct PermissionStepsView: View {
    static let panelSize = CGSize(width: 304, height: 420)
    @ObservedObject var model: PermissionSteps
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: back) {
                    Image(systemName: "chevron.left").fontWeight(.semibold)
                        .frame(width: 28, height: 28).background(.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(L("Back"))
                Text(L("Allow MaskPad")).font(.headline)
                Spacer()
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
            }.padding(12)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(PermissionStep.allCases, id: \.self) { step in
                            let active = model.current == step
                            Button { model.select(step) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(String(step.rawValue + 1)).font(.callout.bold())
                                        .foregroundStyle(active ? Color.white : .secondary)
                                        .frame(width: 24, height: 24)
                                        .background(active ? Color.accentColor : .primary.opacity(0.09), in: Circle())
                                    Text(step.instruction).fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                                }
                                .padding(10)
                                .background(Color.accentColor.opacity(active ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(step)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }.padding(10)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: model.current) { _, step in
                    withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo(step) }
                }
            }
        }
        .frame(width: Self.panelSize.width)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.13)))
    }
}
