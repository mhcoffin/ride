import AppKit
import SwiftUI

/// Computes screen-clamped placement for `NSColorPanel.shared` beside a Settings or editor window
/// instead of letting AppKit open it at its default bottom-left screen origin.
public enum ColorPanelPositioner {
    public enum HorizontalSide: Sendable {
        case leading
        case trailing
    }

    public static func targetOrigin(
        panelSize: CGSize,
        anchorFrame: CGRect,
        visibleFrame: CGRect,
        preferredSide: HorizontalSide = .leading,
        gap: CGFloat = 12
    ) -> CGPoint {
        let minX = visibleFrame.minX
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - panelSize.width)
        let leftX = anchorFrame.minX - gap - panelSize.width
        let rightX = anchorFrame.maxX + gap
        let fitsLeft = leftX >= visibleFrame.minX && leftX + panelSize.width <= visibleFrame.maxX
        let fitsRight = rightX >= visibleFrame.minX && rightX + panelSize.width <= visibleFrame.maxX

        let rawX: CGFloat
        switch preferredSide {
        case .leading:
            if fitsLeft {
                rawX = leftX
            } else if fitsRight {
                rawX = rightX
            } else {
                // When neither exterior edge has room, tuck near the trailing edge so left-column controls stay visible.
                rawX = anchorFrame.maxX - panelSize.width - gap
            }
        case .trailing:
            if fitsRight {
                rawX = rightX
            } else if fitsLeft {
                rawX = leftX
            } else {
                // When neither exterior edge has room, tuck near the leading edge so right-column controls stay visible.
                rawX = anchorFrame.minX + gap
            }
        }
        let clampedX = min(maxX, max(minX, rawX))

        let idealY = anchorFrame.midY - panelSize.height * 0.5
        let minY = visibleFrame.minY
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - panelSize.height)
        let clampedY = min(maxY, max(minY, idealY))

        return CGPoint(x: clampedX.rounded(), y: clampedY.rounded())
    }

    @MainActor
    public static func position(
        _ panel: NSColorPanel,
        near anchorWindow: NSWindow,
        preferredSide: HorizontalSide = .leading,
        gap: CGFloat = 12
    ) {
        guard let screen = anchorWindow.screen ?? NSScreen.main else { return }
        let origin = targetOrigin(
            panelSize: panel.frame.size,
            anchorFrame: anchorWindow.frame,
            visibleFrame: screen.visibleFrame,
            preferredSide: preferredSide,
            gap: gap
        )
        panel.setFrameOrigin(origin)
    }
}

/// Tracks which host window opened `NSColorPanel.shared` via an `AnchoredColorWell` so the floating panel
/// closes cleanly when that sheet dismisses — even if the user toggled the well inactive beforehand.
@MainActor
private final class ColorPanelOwnershipTracker {
    static let shared = ColorPanelOwnershipTracker()

    private weak var owningWindow: NSWindow?
    private var windowCloseObserver: NSObjectProtocol?
    private var mountedWellCounts: [ObjectIdentifier: Int] = [:]

    func registerWell(in window: NSWindow) {
        let key = ObjectIdentifier(window)
        mountedWellCounts[key, default: 0] += 1
    }

    func unregisterWell(in window: NSWindow) {
        let key = ObjectIdentifier(window)
        let remaining = (mountedWellCounts[key] ?? 1) - 1
        if remaining <= 0 {
            mountedWellCounts.removeValue(forKey: key)
            if owningWindow === window {
                closeOwnedPanel()
            }
        } else {
            mountedWellCounts[key] = remaining
        }
    }

    func claimPanel(for window: NSWindow) {
        if owningWindow !== window {
            clearObserver()
            owningWindow = window
            windowCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.closeOwnedPanel()
                }
            }
        }
    }

    func closeOwnedPanel() {
        clearObserver()
        owningWindow = nil
        if NSColorPanel.sharedColorPanelExists {
            NSColorPanel.shared.close()
        }
    }

    private func clearObserver() {
        if let obs = windowCloseObserver {
            NotificationCenter.default.removeObserver(obs)
            windowCloseObserver = nil
        }
    }
}

/// Native macOS `NSColorWell` wrapper that opens `NSColorPanel.shared` right beside its host window
/// instead of at the bottom-left corner of the display.
public struct PositionedColorWell: NSViewRepresentable {
    @Binding var selection: RiderColor
    var preferredSide: ColorPanelPositioner.HorizontalSide = .leading
    var accessibilityLabel: String
    var helpText: String

    public init(
        selection: Binding<RiderColor>,
        preferredSide: ColorPanelPositioner.HorizontalSide = .leading,
        accessibilityLabel: String,
        helpText: String
    ) {
        self._selection = selection
        self.preferredSide = preferredSide
        self.accessibilityLabel = accessibilityLabel
        self.helpText = helpText
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    public func makeNSView(context: Context) -> AnchoredColorWell {
        let well = Self.makeConfiguredWell(
            selection: selection,
            preferredSide: preferredSide,
            accessibilityLabel: accessibilityLabel,
            helpText: helpText
        )
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorDidChange(_:))
        return well
    }

    /// Instantiates a genuine `AnchoredColorWell` subclass (avoiding `NSColorWell(style:)`, which is an
    /// AppKit factory returning a base `NSColorWell` instance on macOS).
    @MainActor
    public static func makeConfiguredWell(
        selection: RiderColor,
        preferredSide: ColorPanelPositioner.HorizontalSide = .leading,
        accessibilityLabel: String = "Color",
        helpText: String = ""
    ) -> AnchoredColorWell {
        let well = AnchoredColorWell(frame: .zero)
        well.colorWellStyle = .default
        well.preferredSide = preferredSide
        well.supportsAlpha = false
        well.controlSize = .small
        well.color = makeNSColor(from: selection)
        well.toolTip = helpText
        well.setAccessibilityLabel(accessibilityLabel)
        return well
    }

    public func updateNSView(_ nsView: AnchoredColorWell, context: Context) {
        context.coordinator.selection = $selection
        nsView.preferredSide = preferredSide
        nsView.toolTip = helpText
        nsView.setAccessibilityLabel(accessibilityLabel)

        let current = Self.riderColor(from: nsView.color)
        if current == nil || !current!.isClose(to: selection, tolerance: 0.002) {
            nsView.color = Self.makeNSColor(from: selection)
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: AnchoredColorWell, context: Context) -> CGSize? {
        CGSize(width: 38, height: 22)
    }

    public static func dismantleNSView(_ nsView: AnchoredColorWell, coordinator: Coordinator) {
        nsView.target = nil
        nsView.action = nil
        nsView.teardownForRemoval()
    }

    private static func makeNSColor(from color: RiderColor) -> NSColor {
        let c = color.clamped()
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1.0)
    }

    private static func riderColor(from nsColor: NSColor) -> RiderColor? {
        guard let srgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        return RiderColor(
            red: Double(srgb.redComponent),
            green: Double(srgb.greenComponent),
            blue: Double(srgb.blueComponent)
        ).clamped()
    }

    @MainActor
    public final class Coordinator: NSObject {
        var selection: Binding<RiderColor>

        init(selection: Binding<RiderColor>) {
            self.selection = selection
        }

        @objc func colorDidChange(_ sender: NSColorWell) {
            guard let converted = PositionedColorWell.riderColor(from: sender.color) else { return }
            guard converted != selection.wrappedValue else { return }
            selection.wrappedValue = converted
        }
    }
}

public final class AnchoredColorWell: NSColorWell {
    public var preferredSide: ColorPanelPositioner.HorizontalSide = .leading
    private var activeObservation: NSKeyValueObservation?
    private weak var trackedWindow: NSWindow?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        observeActivation()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        observeActivation()
    }

    deinit {
        activeObservation?.invalidate()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let nextWindow = window
        guard trackedWindow !== nextWindow else { return }
        if let prev = trackedWindow {
            ColorPanelOwnershipTracker.shared.unregisterWell(in: prev)
        }
        trackedWindow = nextWindow
        if let next = nextWindow {
            ColorPanelOwnershipTracker.shared.registerWell(in: next)
        }
    }

    public func teardownForRemoval() {
        let wasActive = isActive
        if wasActive {
            deactivate()
        }
        if let win = trackedWindow {
            trackedWindow = nil
            ColorPanelOwnershipTracker.shared.unregisterWell(in: win)
        }
        if wasActive {
            ColorPanelOwnershipTracker.shared.closeOwnedPanel()
        }
    }

    private func observeActivation() {
        // Observe `isActive` via KVO rather than overriding `activate(_:)`: real mouse clicks and
        // `performClick` invoke AppKit's private `_setActive:` directly on modern macOS.
        activeObservation = observe(\.isActive, options: [.new]) { well, _ in
            MainActor.assumeIsolated {
                well.handleActivationChange()
            }
        }
    }

    @MainActor
    private func handleActivationChange() {
        guard isActive, let anchorWindow = window else { return }
        ColorPanelOwnershipTracker.shared.claimPanel(for: anchorWindow)
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        if !panel.isVisible {
            panel.layoutIfNeeded()
            ColorPanelPositioner.position(panel, near: anchorWindow, preferredSide: preferredSide)
        }
    }
}
