// Both guides share a session, window tracking, and a live permission check.
// macOS 27.3+ uses a step panel. Earlier releases use a draggable app icon.

import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

@MainActor
final class AccessibilityGuide: NSObject, ObservableObject {
    static let shared = AccessibilityGuide()

    /// Covers opening Settings, tracking the panel and waiting for the grant.
    @Published private(set) var isActive = false

    private var guidePanel: NSPanel?
    private var replicant: FlightReplicantWindow?
    private var grantWatcher: Task<Void, Never>?
    private var guideFlow: Task<Void, Never>?
    private var settingsTracking: Task<Void, Never>?
    private let guideModel = AccessibilityGuideModel()

    /// Flight origin: the settings banner's screen rect and snapshot (rect is re-read for the return flight).
    private var sourceRect: () -> NSRect? = { nil }
    private var sourceSnapshot: NSImage?
    private var targetImage: NSImage?
    private var targetFrame: NSRect = .zero
    private var onGranted: () -> Void = {}
    /// Session number, incremented on finish. Async tasks compare it on wake and bail if stale,
    /// so a cancelled session can't tear down the next session's strip or polling.
    private var generation = 0

    private let steps = PermissionSteps()

    func start(anchor: GuideAnchor, onGranted: @escaping () -> Void) {
        if isActive {
            // The user returned to MaskPad while the panel was hidden behind another app.
            openSettingsPane()
            return
        }
        // A return flight still in progress (banner already clickable): tear it down and start over.
        if guideFlow != nil { finish(granted: false) }
        if InputPermission.isGranted {
            onGranted()
            return
        }
        // Register the request so MaskPad appears under Recently Requested.
        if #available(macOS 27.3, *), InputPermission.request() {
            onGranted()
            return
        }
        if #unavailable(macOS 27.3) {
            sourceRect = { anchor.screenRect }
            sourceSnapshot = anchor.snapshot()
        }
        isActive = true
        self.onGranted = onGranted
        let generation = self.generation
        startGrantWatcher(generation)
        guideFlow = Task { [weak self] in
            await self?.runGuideFlow(generation)
            if self?.generation == generation { self?.guideFlow = nil }
        }
    }

    /// Dismisses the guide without granting (e.g. settings window closed).
    func cancel() {
        guard isActive || guideFlow != nil else { return }
        finish(granted: false)
    }

    // MARK: Open System Settings and present the appropriate guide

    private func runGuideFlow(_ generation: Int) async {
        openSettingsPane()
        let settingsFrame = await waitForSettingsWindow()
        guard generation == self.generation else { return }
        guard let settingsFrame, !Task.isCancelled else {
            finish(granted: false)
            return
        }

        if #available(macOS 27.3, *) {
            steps.start()
            let guide = makeGuidePanel()
            guidePanel = guide
            guide.contentView = NSHostingView(rootView: PermissionStepsView(model: steps) { [weak self] in
                self?.cancel()
                SettingsWindowController.shared.show()
            })
            guide.setFrame(dockedFrame(near: settingsFrame), display: false)
            startSettingsTracking(generation)
            return
        }

        // System Settings is now frontmost; bring MaskPad back so the flight origin is visible.
        NSApp.activate(ignoringOtherApps: true)

        guideModel.phase = .drag
        let guide = guidePanel ?? makeGuidePanel()
        guidePanel = guide
        guide.contentView = NSHostingView(rootView: AccessibilityGuideView(
            model: guideModel,
            isStaticRender: false,
            onBack: { [weak self] in self?.returnFromGuide() },
            onDraggableCreated: { [weak self] view in
                view.onDragEnded = { operation in
                    Task { @MainActor [weak self] in
                        guard operation != [] else { return }
                        self?.guideModel.phase = .toggle
                    }
                }
            }
        ))
        guide.setContentSize(AccessibilityGuideView.contentSize)

        targetFrame = dockedFrame(near: settingsFrame)
        targetImage = renderGuideSnapshot(scale: NSScreen.best(for: targetFrame)?.backingScaleFactor ?? 2)
        let start = sourceRect() ?? targetFrame

        await runFlight(from: start, to: targetFrame, reversed: false)
        guard generation == self.generation, !Task.isCancelled else { return }

        guide.setFrame(targetFrame, display: true)
        guide.orderFrontRegardless()
        replicant?.orderOut(nil)

        // Hand focus back to System Settings for dropping; the strip is a non-activating floating panel and stays visible.
        activateSystemSettings()
        startSettingsTracking(generation)
    }

    /// The strip's back button: fly back to the settings banner, which is restored as the flight passes the apex.
    private func returnFromGuide() {
        guard settingsTracking != nil || guidePanel?.isVisible == true else { return }
        settingsTracking?.cancel()
        settingsTracking = nil
        grantWatcher?.cancel()
        grantWatcher = nil
        guidePanel?.orderOut(nil)
        let generation = self.generation
        guideFlow = Task { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            SettingsWindowController.shared.show()
            let end = self.sourceRect() ?? self.targetFrame
            await self.runFlight(from: end, to: self.targetFrame, reversed: true, deactivateAtApex: true)
            guard generation == self.generation else { return }
            self.finish(granted: false)
        }
    }

    // MARK: System Settings window detection and tracking

    private func openSettingsPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Waits until the window appears and is stable (two matching samples) to avoid docking mid-animation.
    private func waitForSettingsWindow() async -> CGRect? {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(6)
        let stabilizationBudget: Duration = .milliseconds(1200)
        var firstSeenAt: ContinuousClock.Instant?
        var lastFrame: CGRect?

        while clock.now < deadline, !Task.isCancelled {
            if let frame = SettingsWindowSnapshot.capture()?.frame {
                if let lastFrame, frame.integral == lastFrame.integral { return frame }
                if firstSeenAt == nil {
                    firstSeenAt = clock.now
                } else if let firstSeenAt, clock.now - firstSeenAt >= stabilizationBudget {
                    return frame
                }
                lastFrame = frame
            } else {
                firstSeenAt = nil
                lastFrame = nil
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        return lastFrame
    }

    /// Dock the steps beside Settings or the legacy drag strip inside it.
    private func dockedFrame(near settingsFrame: CGRect) -> NSRect {
        let size = AccessibilityGuideView.contentSize
        let visible = NSScreen.best(for: settingsFrame)?.visibleFrame ?? settingsFrame
        if #available(macOS 27.3, *) {
            return PermissionProgress.dock(PermissionStepsView.panelSize, beside: settingsFrame, visible: visible)
        }
        let inset: CGFloat = 16
        let x = min(max(settingsFrame.maxX - size.width - inset, visible.minX + 8), visible.maxX - size.width - 8)
        let y = min(max(settingsFrame.minY + inset, visible.minY + 8), visible.maxY - size.height - 8)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Follows the System Settings window: moves with it, hides while it's minimized or on another Space,
    /// and ends the guide only when the window is gone, so the settings banner can be retried.
    private func startSettingsTracking(_ generation: Int) {
        settingsTracking?.cancel()
        settingsTracking = Task { [weak self] in
            var missCount = 0
            var lastFrame: CGRect?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, generation == self.generation, !Task.isCancelled else { return }
                if let snapshot = SettingsWindowSnapshot.capture() {
                    let frame = snapshot.frame
                    missCount = 0
                    if #available(macOS 27.3, *), !steps.update(snapshot) {
                        self.guidePanel?.orderOut(nil)
                        continue
                    }
                    let docked = self.dockedFrame(near: frame)
                    if docked != lastFrame {
                        lastFrame = docked
                        self.targetFrame = docked
                        self.guidePanel?.setFrame(docked, display: true, animate: false)
                    }
                    if self.guidePanel?.isVisible == false { self.guidePanel?.orderFrontRegardless() }
                } else if SettingsWindowSnapshot.capture(onScreenOnly: false) != nil {
                    missCount = 0
                    lastFrame = nil
                    self.guidePanel?.orderOut(nil)
                } else {
                    missCount += 1
                    if missCount >= 4 {
                        self.finish(granted: false)
                        return
                    }
                }
            }
        }
    }

    private func activateSystemSettings() {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .first?
            .activate(from: .current, options: [])
    }

    // MARK: Flight animation (arc, apex crossfade, bell-curve blur)
    // These constants define the effect: 0.78s forward / 0.6s back, 160pt arc height,
    // 12→22 corner radius, crossfade window 0.35–0.65, peak blur 12, shadow layers 2/15/3.

    private func runFlight(from sourceFrame: NSRect, to targetFrame: NSRect, reversed: Bool, deactivateAtApex: Bool = false) async {
        let replicant = self.replicant ?? FlightReplicantWindow()
        self.replicant = replicant
        replicant.model.sourceImage = sourceSnapshot
        replicant.model.targetImage = targetImage

        let sourceCornerRadius: CGFloat = 8
        let cardCornerRadius = AccessibilityGuideView.cardCornerRadius
        let duration: TimeInterval = reversed ? 0.6 : 0.78
        let maxBlur: CGFloat = 12
        let arcHeight: CGFloat = 160
        var deactivated = false

        replicant.apply(
            frame: reversed ? targetFrame : sourceFrame,
            cornerRadius: reversed ? cardCornerRadius : sourceCornerRadius,
            progress: reversed ? 1 : 0,
            shadowOpacity: reversed ? 1 : 0,
            blurRadius: 0
        )
        replicant.orderFrontRegardless()

        let startTime = CACurrentMediaTime()
        while !Task.isCancelled {
            let t = min(max((CACurrentMediaTime() - startTime) / duration, 0), 1)
            let eased = easeInOutCubic(t)
            let progress = reversed ? 1 - eased : eased

            // On the return flight, restore the banner at the apex; the swap is hidden behind the flying proxy.
            if deactivateAtApex, !deactivated, t >= 0.5 {
                deactivated = true
                isActive = false
            }

            let center = parabolicPoint(
                t: progress,
                start: CGPoint(x: sourceFrame.midX, y: sourceFrame.midY),
                end: CGPoint(x: targetFrame.midX, y: targetFrame.midY),
                arcHeight: arcHeight
            )
            let width = sourceFrame.width + (targetFrame.width - sourceFrame.width) * progress
            let height = sourceFrame.height + (targetFrame.height - sourceFrame.height) * progress
            let crossfade = apexCrossfade(t)

            replicant.apply(
                frame: NSRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height),
                cornerRadius: sourceCornerRadius + (cardCornerRadius - sourceCornerRadius) * progress,
                progress: reversed ? 1 - crossfade : crossfade,
                shadowOpacity: progress,
                blurRadius: bellBlur(t) * maxBlur
            )
            if t >= 1 { break }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func parabolicPoint(t: CGFloat, start: CGPoint, end: CGPoint, arcHeight: CGFloat) -> CGPoint {
        let control = CGPoint(x: (start.x + end.x) / 2, y: max(start.y, end.y) + arcHeight)
        let u = 1 - t
        return CGPoint(
            x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
            y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
        )
    }

    /// Bell-curve blur: zero at both ends, peak at the apex.
    private func bellBlur(_ t: CGFloat) -> CGFloat { 4 * t * (1 - t) }

    /// Smooth crossfade around the apex: source for the first 35%, transition over the middle 30%, target for the last 35%.
    private func apexCrossfade(_ t: CGFloat) -> CGFloat {
        if t < 0.35 { return 0 }
        if t > 0.65 { return 1 }
        let local = (t - 0.35) / 0.3
        return local * local * (3 - 2 * local)
    }

    private func easeInOutCubic(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// Static snapshot of the strip (the flight's target image). ImageRenderer can't render
    /// NSViewRepresentable, so the drag row uses a same-size pure SwiftUI stand-in.
    private func renderGuideSnapshot(scale: CGFloat) -> NSImage? {
        let renderer = ImageRenderer(content: AccessibilityGuideView(
            model: guideModel, isStaticRender: true, onBack: {}, onDraggableCreated: { _ in }
        ))
        renderer.scale = scale
        renderer.isOpaque = false
        renderer.proposedSize = ProposedViewSize(AccessibilityGuideView.contentSize)
        return renderer.nsImage
    }

    // MARK: Permission polling

    private func startGrantWatcher(_ generation: Int) {
        grantWatcher?.cancel()
        grantWatcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, generation == self.generation, !Task.isCancelled else { return }
                if InputPermission.isGranted {
                    self.finish(granted: true)
                    return
                }
            }
        }
    }

    private func finish(granted: Bool) {
        steps.stop()
        generation += 1
        grantWatcher?.cancel()
        grantWatcher = nil
        guideFlow?.cancel()
        guideFlow = nil
        settingsTracking?.cancel()
        settingsTracking = nil
        replicant?.orderOut(nil)
        guidePanel?.orderOut(nil)
        guidePanel?.contentView = nil
        sourceSnapshot = nil
        targetImage = nil
        isActive = false
        if granted {
            // Return to MaskPad settings; the banner disappears.
            NSApp.activate(ignoringOtherApps: true)
            SettingsWindowController.shared.show()
            onGranted()
        }
        onGranted = {}
        sourceRect = { nil }
    }

    private func makeGuidePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: AccessibilityGuideView.contentSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}
