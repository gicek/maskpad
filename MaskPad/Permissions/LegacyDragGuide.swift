// Drag-based onboarding for systems before macOS 27.3.
import AppKit
import SwiftUI

// MARK: - Drag strip

@MainActor
final class AccessibilityGuideModel: ObservableObject {
    enum Phase {
        case drag    // Prompt to drag into the list
        case toggle  // Added: prompt to turn on the switch
    }

    @Published var phase: Phase = .drag
}

struct AccessibilityGuideView: View {
    @ObservedObject var model: AccessibilityGuideModel
    let isStaticRender: Bool
    var onBack: () -> Void
    var onDraggableCreated: (DraggableAppIconNSView) -> Void

    static let contentSize = CGSize(width: 500, height: 130)
    static let cardCornerRadius: CGFloat = 22

    @State private var arrowScale: CGFloat
    @State private var arrowOffsetY: CGFloat
    @State private var arrowOpacity: CGFloat

    init(
        model: AccessibilityGuideModel,
        isStaticRender: Bool,
        onBack: @escaping () -> Void,
        onDraggableCreated: @escaping (DraggableAppIconNSView) -> Void
    ) {
        self.model = model
        self.isStaticRender = isStaticRender
        self.onBack = onBack
        self.onDraggableCreated = onDraggableCreated
        // Static snapshots use the final pose; live rendering springs in from the pre-entrance pose.
        _arrowScale = State(initialValue: isStaticRender ? 1.0 : 0.2)
        _arrowOffsetY = State(initialValue: isStaticRender ? 0 : 18)
        _arrowOpacity = State(initialValue: isStaticRender ? 1 : 0)
    }

    static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ProcessInfo.processInfo.processName
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.tint)
                        .shadow(color: Color.accentColor.opacity(0.45), radius: 6, y: 2)
                        .frame(width: 28, height: 28)
                        .scaleEffect(arrowScale)
                        .offset(y: arrowOffsetY)
                        .opacity(arrowOpacity)
                    Text(caption)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .opacity(arrowOpacity)
                    Spacer(minLength: 0)
                }
                draggableRow
                    .frame(height: 44)
            }
            .padding(.vertical, 14)
            .padding(.leading, 52)
            .padding(.trailing, 18)
            .frame(width: Self.contentSize.width, height: Self.contentSize.height, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            )

            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 10)
            .padding(.top, (Self.contentSize.height - 32) / 2)
        }
        .onAppear(perform: playEntranceAnimation)
    }

    private var caption: String {
        switch model.phase {
        case .drag: L("Drag \(Self.appName) into the list above to allow Accessibility")
        case .toggle: L("Turn on \(Self.appName) in the list above")
        }
    }

    // ImageRenderer can't render NSViewRepresentable; snapshots use a matching pure SwiftUI stand-in.
    @ViewBuilder
    private var draggableRow: some View {
        let pill = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if isStaticRender {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                Text(Self.appName)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(0.5), in: pill)
            .overlay(pill.strokeBorder(.separator.opacity(0.6)))
        } else {
            DraggableAppIconRepresentable(onCreated: onDraggableCreated)
                .background(.quaternary.opacity(0.5), in: pill)
                .overlay(pill.strokeBorder(.separator.opacity(0.6)))
        }
    }

    private func playEntranceAnimation() {
        guard !isStaticRender else { return }
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 200, damping: 11, initialVelocity: 18)) {
            arrowScale = 1.0
            arrowOffsetY = 0
            arrowOpacity = 1
        }
    }
}

// MARK: - Flight proxy window (crossfades banner snapshot into strip snapshot in flight)

@MainActor
final class FlightReplicantModel: ObservableObject {
    @Published var sourceImage: NSImage?
    @Published var targetImage: NSImage?
    @Published var progress: CGFloat = 0
    @Published var blurRadius: CGFloat = 0
    @Published var cornerRadius: CGFloat = 12
    @Published var shadowOpacity: CGFloat = 0
    @Published var contentSize: CGSize = .zero
}

struct FlightReplicantContentView: View {
    @ObservedObject var model: FlightReplicantModel

    var body: some View {
        ZStack {
            // Both snapshots stretch to fill the proxy rect so the banner size morphs smoothly into the strip size.
            if let source = model.sourceImage {
                Image(nsImage: source).resizable().interpolation(.high).opacity(1 - model.progress)
            }
            if let target = model.targetImage {
                Image(nsImage: target).resizable().interpolation(.high).opacity(model.progress)
            }
        }
        .frame(width: model.contentSize.width, height: model.contentSize.height)
        .clipShape(RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous))
        .compositingGroup()
        .blur(radius: model.blurRadius)
        .shadow(color: .black.opacity(0.18 * model.shadowOpacity), radius: 2)
        .shadow(color: .black.opacity(0.22 * model.shadowOpacity), radius: 15, y: -6)
        .shadow(color: .black.opacity(0.14 * model.shadowOpacity), radius: 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
final class FlightReplicantWindow: NSPanel {
    /// Padding around the content so shadows and blur aren't clipped by the window edge.
    static let chromeInset: CGFloat = 40

    let model = FlightReplicantModel()

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true

        let hostingView = NSHostingView(rootView: FlightReplicantContentView(model: model))
        hostingView.autoresizingMask = [.width, .height]
        contentView = hostingView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func apply(frame contentFrame: NSRect, cornerRadius: CGFloat, progress: CGFloat, shadowOpacity: CGFloat, blurRadius: CGFloat) {
        let inset = Self.chromeInset
        setFrame(contentFrame.insetBy(dx: -inset, dy: -inset), display: false)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            model.cornerRadius = cornerRadius
            model.progress = progress
            model.shadowOpacity = shadowOpacity
            model.blurRadius = blurRadius
            model.contentSize = contentFrame.size
        }
    }
}

// MARK: - Draggable app icon (real drag source; the system handles the drop)

@MainActor
final class DraggableAppIconNSView: NSView, NSDraggingSource {
    private let dragThreshold: CGFloat = 3
    private var mouseDownEvent: NSEvent?
    private var hasStartedDrag = false

    private let iconView = NSImageView()
    private let nameLabel: NSTextField

    var onDragEnded: ((NSDragOperation) -> Void)?

    override init(frame frameRect: NSRect) {
        nameLabel = NSTextField(labelWithString: AccessibilityGuideView.appName)
        super.init(frame: frameRect)

        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundleURL.path)
        icon.size = NSSize(width: 32, height: 32)
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        hasStartedDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, !hasStartedDrag else {
            super.mouseDragged(with: event)
            return
        }
        let distance = hypot(
            event.locationInWindow.x - down.locationInWindow.x,
            event.locationInWindow.y - down.locationInWindow.y
        )
        guard distance >= dragThreshold else { return }
        hasStartedDrag = true
        startDrag(with: down)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        hasStartedDrag = false
        super.mouseUp(with: event)
    }

    private func startDrag(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: rowSnapshot() ?? iconView.image)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    /// Drag preview is a snapshot of the whole row (icon + app name), matching the strip.
    private func rowSnapshot() -> NSImage? {
        guard bounds.width > 1, bounds.height > 1,
              let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Task { @MainActor in
            self.mouseDownEvent = nil
            self.hasStartedDrag = false
            self.onDragEnded?(operation)
        }
    }
}

struct DraggableAppIconRepresentable: NSViewRepresentable {
    let onCreated: (DraggableAppIconNSView) -> Void

    func makeNSView(context: Context) -> DraggableAppIconNSView {
        let view = DraggableAppIconNSView(frame: NSRect(x: 0, y: 0, width: 430, height: 44))
        DispatchQueue.main.async { onCreated(view) }
        return view
    }

    func updateNSView(_ nsView: DraggableAppIconNSView, context: Context) {}
}

// MARK: - Flight origin anchor

/// Transparent anchor view exposing the settings banner's position, for screen-rect conversion and snapshots.
@MainActor
final class GuideAnchor {
    weak var view: NSView?

    var screenRect: NSRect? {
        guard let view, let window = view.window, window.isVisible else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    /// Renders this region from the anchor's window (no screen capture, so no Screen Recording permission).
    func snapshot() -> NSImage? {
        guard let view, let contentView = view.window?.contentView else { return nil }
        let rect = contentView.convert(view.bounds, from: view)
        guard rect.width > 1, rect.height > 1,
              let rep = contentView.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        contentView.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
}

struct GuideAnchorReader: NSViewRepresentable {
    let anchor: GuideAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}
