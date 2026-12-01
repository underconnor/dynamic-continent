import AppKit
import CoreGraphics
import os
import QuartzCore
import SwiftUI

func localizedNotchFileCount(_ count: Int) -> String {
    if count == 1 { return DCText("파일 1개") }
    return DCText("파일 %@개", count.formatted(.number.locale(DCLanguage.current.locale)))
}

enum ShelfHoverPlacement: String, CaseIterable {
    case notch, wideIsland, belowMenuBar, manual
    static let defaultsKey = "shelfHoverPlacement"
    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .notch
    }
}

struct ShelfSessionAvailability {
    var screensAwake = true
    var systemAwake = true
    var sessionActive = true

    var allowsInteraction: Bool { screensAwake && systemAwake && sessionActive }
}

enum ShelfSystemSurface: Equatable {
    case clear
    case indicator
    case priority
}

struct ShelfSystemPriority {
    private var nextCheck: TimeInterval = 0
    private var surface = ShelfSystemSurface.clear

    mutating func current(at now: TimeInterval, recheck: Bool, tracking: Bool,
                          scan: () -> ShelfSystemSurface) -> ShelfSystemSurface {
        if recheck || now >= nextCheck {
            surface = scan()
            // Pointer sampling and the reveal stay responsive. Window-server scans
            // can run less often; explicit openings and drops still force a scan.
            nextCheck = now + (tracking ? 1.0 / 15 : 0.15)
        }
        return surface
    }
}

@MainActor
struct NotchDropGeometry {
    static let cardHeight: CGFloat = 90
    nonisolated static let gapBelowNotch: CGFloat = 8
    private static let capsuleWidth: CGFloat = 312

    let hoverFrame: NSRect
    private let notchApproachFrame: NSRect
    let approachFrame: NSRect
    let dropFrame: NSRect
    let topGuideWidth: CGFloat
    let shelfTop: CGFloat
    private let screenTop: CGFloat
    private let hasPhysicalIsland: Bool
    private let visibleFrame: NSRect
    let displayID: CGDirectDisplayID
    let systemAnchor: CGPoint // Window Server display coordinates, measured from the top left.
    let systemBandHeight: CGFloat

    static func current() -> Self? {
        let screens = NSScreen.screens
        let builtIn = screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        guard let screen = builtIn ?? screens.first else { return nil }
        return Self(screen: screen)
    }

    private init(screen: NSScreen) {
        let frame = screen.frame
        visibleFrame = screen.visibleFrame
        let top = frame.maxY
        screenTop = top
        let center: CGFloat
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, left.maxX < right.minX {
            center = (left.maxX + right.minX) / 2
            topGuideWidth = right.minX - left.maxX
            hasPhysicalIsland = true
        } else {
            center = frame.midX
            topGuideWidth = 54
            hasPhysicalIsland = false
        }
        let safeTop = screen.safeAreaInsets.top
        let topBand = max(safeTop, NSStatusBar.system.thickness)
        displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let display = CGDisplayBounds(displayID)
        systemAnchor = CGPoint(x: display.minX + center - frame.minX, y: display.minY)
        systemBandHeight = topBand
        shelfTop = top - topBand - Self.gapBelowNotch
        let notch = NSRect(x: center - topGuideWidth / 2, y: top - topBand - 6,
                           width: topGuideWidth, height: topBand + 7)
        notchApproachFrame = notch
        if hasPhysicalIsland {
            let height = safeTop > 0 ? safeTop : topBand
            hoverFrame = NSRect(x: notch.minX, y: top - height, width: notch.width, height: height)
        } else {
            let sideInset = min(8, floor(topGuideWidth / 8))
            hoverFrame = NSRect(x: notch.minX + sideInset, y: notch.minY + 4,
                                width: notch.width - 2 * sideInset, height: notch.height - 4)
        }
        dropFrame = NSRect(x: center - Self.capsuleWidth / 2, y: shelfTop - Self.cardHeight,
                          width: Self.capsuleWidth, height: top - shelfTop + Self.cardHeight)
        approachFrame = dropFrame.insetBy(dx: -46, dy: -38).intersection(frame)
    }

    var belowMenuBarHoverFrame: NSRect { belowMenuBarHoverFrame(continuing: false) }

    private func belowMenuBarHoverFrame(continuing: Bool) -> NSRect {
        if continuing { return NSRect(x: hoverFrame.midX - 55, y: shelfTop - 10, width: 110, height: 18) }
        return NSRect(x: hoverFrame.midX - 47, y: shelfTop - 6, width: 94, height: 12)
    }

    func allowsIslandClick(at point: NSPoint, placement: ShelfHoverPlacement = .notch) -> Bool {
        hasPhysicalIsland && containsPrimaryHoverPoint(point, placement: placement)
    }

    func allowsHover(at point: NSPoint, placement: ShelfHoverPlacement, continuing: Bool = false) -> Bool {
        let primary = containsPrimaryHoverPoint(point, placement: placement)
        let inIsland = primary || (continuing && notchApproachFrame.contains(point))
        switch placement {
        case .notch, .wideIsland: return inIsland
        case .belowMenuBar:
            return inIsland || belowMenuBarHoverFrame(continuing: continuing).contains(point)
        case .manual: return false
        }
    }

    private func containsPrimaryHoverPoint(_ point: NSPoint, placement: ShelfHoverPlacement) -> Bool {
        guard hasPhysicalIsland else { return hoverFrame.contains(point) }
        // Approximate the wider activity capsule while preserving the physical notch height and anchor.
        let extraWidth = placement == .wideIsland ? max(0, 117 - hoverFrame.width) : 0
        let frame = hoverFrame.insetBy(dx: -extraWidth / 2, dy: 0)
        // The topmost screen row belongs to the notch. The first row below its safe area does not.
        return point.x >= frame.minX && point.x < frame.maxX
            && point.y > frame.minY && point.y <= frame.maxY
    }

    // Expanded system surfaces can extend below the menu bar. Inspect bounds and
    // owner only. A compact activity confined to the system band leaves room below.
    func isExpandedSystemSurface(_ bounds: CGRect, level: Int, alpha: Double, extensionBelowBand: CGFloat = Self.gapBelowNotch) -> Bool {
        let top = bounds.minY - systemAnchor.y
        return alpha > 0.04 && level >= 0 && bounds.width >= 64 && bounds.width < 900
            && top >= -12 && top <= systemBandHeight + Self.gapBelowNotch
            && bounds.minX < systemAnchor.x + 16 && bounds.maxX > systemAnchor.x - 16
            && bounds.maxY > systemAnchor.y + systemBandHeight + extensionBelowBand
    }

    func systemSurface() -> ShelfSystemSurface {
        var indicator = false
        for window in systemWindowsNearIsland() {
            if isExpandedSystemSurface(window.bounds, level: window.level, alpha: window.alpha, extensionBelowBand: 0),
               isTransientSystemSurface(window.bounds, owner: window.owner) {
                indicator = true
            } else if isExpandedSystemSurface(window.bounds, level: window.level, alpha: window.alpha) {
                return .priority
            }
        }
        return indicator ? .indicator : .clear
    }

    func nativeIslandControlContains(_ point: NSPoint) -> Bool {
        let windowPoint = CGPoint(x: systemAnchor.x + point.x - hoverFrame.midX,
                                  y: systemAnchor.y + screenTop - point.y)
        return systemWindowsNearIsland().contains { window in
            window.bounds.minY <= systemAnchor.y + systemBandHeight && window.bounds.contains(windowPoint)
        }
    }

    private func systemWindowsNearIsland() -> [(bounds: CGRect, level: Int, alpha: Double, owner: String?)] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let dict = row[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = dict["X"], let y = dict["Y"], let width = dict["Width"], let height = dict["Height"],
                  let level = row[kCGWindowLayer as String] as? Int else { return nil }
            let bounds = CGRect(x: x, y: y, width: width, height: height)
            let alpha = row[kCGWindowAlpha as String] as? Double ?? 1
            let top = bounds.minY - systemAnchor.y
            guard alpha > 0.04, level >= 0, width >= 24, width < 900,
                  top >= -12, top <= systemBandHeight + Self.gapBelowNotch,
                  bounds.minX < systemAnchor.x + topGuideWidth / 2,
                  bounds.maxX > systemAnchor.x - topGuideWidth / 2,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let owner = NSRunningApplication(processIdentifier: pid),
                  owner.bundleURL?.path.hasPrefix("/System/Library/") == true,
                  owner.activationPolicy != .regular else { return nil }
            return (bounds, level, alpha, owner.bundleIdentifier)
        }
    }

    func isTransientSystemSurface(_ bounds: CGRect, owner: String?) -> Bool {
        // Shallow indicators and larger interactive surfaces both take priority.
        guard abs(bounds.midX - systemAnchor.x) <= 8, bounds.width <= 420 else { return false }
        switch owner {
        case "com.apple.controlcenter":
            return bounds.height <= systemBandHeight + 60
        case "com.apple.OSDUIHelper":
            return bounds.height <= systemBandHeight + 100
        default:
            return false
        }
    }

    static let shelfFeedbackHeight: CGFloat = 36

    func shelfFrame(showsFeedback: Bool, size: NSSize = NSSize(width: 340, height: 136)) -> NSRect {
        let height = size.height + (showsFeedback ? Self.shelfFeedbackHeight : 0)
        return NSRect(x: dropFrame.midX - size.width / 2, y: shelfTop - height,
                      width: size.width, height: height)
    }

    func fitsShelf(_ frame: NSRect) -> Bool {
        frame.minY >= visibleFrame.minY && frame.minX >= visibleFrame.minX && frame.maxX <= visibleFrame.maxX
    }

    func inlineDetailSize(_ requested: NSSize) -> NSSize? {
        guard requested.width.isFinite, requested.height.isFinite,
              requested.width >= 180, requested.height >= 96 else { return nil }
        let halfWidth = min(dropFrame.midX - visibleFrame.minX, visibleFrame.maxX - dropFrame.midX)
        let size = NSSize(width: min(requested.width, max(0, halfWidth * 2 - 16)),
                          height: min(requested.height, max(0, shelfTop - visibleFrame.minY - 8)))
        return size.width >= 180 && size.height >= 96 ? size : nil
    }

    func keepsShelfOpen(at point: NSPoint, size: NSSize, showsFeedback: Bool) -> Bool {
        let shelf = shelfFrame(showsFeedback: showsFeedback, size: size)
        let approach = notchApproachFrame.union(NSRect(x: notchApproachFrame.minX, y: shelf.maxY - 10,
                                                        width: notchApproachFrame.width, height: 10))
        return approach.contains(point) || shelf.insetBy(dx: -8, dy: -7).contains(point)
    }

    static func capsulePath(in bounds: NSRect) -> CGPath {
        let radius = bounds.height / 2
        return CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    static func shelfOutline(in rect: NSRect) -> CGPath {
        guard !rect.isEmpty else { return CGPath(rect: .zero, transform: nil) }
        let radius = min(34, min(rect.width, rect.height) / 2)
        return Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath
    }
}

@MainActor
final class NotchPanel: NSPanel {
    let acceptsKeyboard: Bool
    private let onBacktab: (() -> Bool)?
    private let onEscape: (() -> Bool)?
    private(set) var keyboardFocusVisible = false

    init(content: NSView, level: NSWindow.Level, acceptsKeyboard: Bool = false,
         onBacktab: (() -> Bool)? = nil,
         onEscape: (() -> Bool)? = nil) {
        self.acceptsKeyboard = acceptsKeyboard
        self.onBacktab = onBacktab
        self.onEscape = onEscape
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        hasShadow = false
        acceptsMouseMovedEvents = true
        isOpaque = false
        backgroundColor = .clear
        contentView = content
    }

    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }

    func setKeyboardFocusVisible(_ visible: Bool) {
        guard keyboardFocusVisible != visible else { return }
        keyboardFocusVisible = visible
        invalidateFocusIndicator()
    }

    override func becomeKey() {
        super.becomeKey()
        invalidateFocusIndicator()
    }

    override func resignKey() {
        super.resignKey()
        invalidateFocusIndicator()
    }

    private func invalidateFocusIndicator() {
        (firstResponder as? ShelfControl)?.needsDisplay = true
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            setKeyboardFocusVisible(true)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            setKeyboardFocusVisible(false)
        default:
            break
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.type == .keyDown, event.keyCode == 48, modifiers == .shift, onBacktab?() == true { return }
        if event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1B}",
           modifiers.isEmpty, (firstResponder as? NSTextView)?.hasMarkedText() != true,
           onEscape?() == true { return }
        if event.type == .keyDown, performTextEditingCommand(event, modifiers: modifiers) { return }
        super.sendEvent(event)
    }

    private func performTextEditingCommand(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        // Nonactivating panels can receive key events without application menu dispatch.
        guard modifiers == .command || modifiers == [.command, .shift],
              isKeyWindow, let editor = firstResponder as? NSTextView, editor.window === self,
              editor.isEditable, !editor.isHiddenOrHasHiddenAncestor,
              let key = event.characters?.lowercased() else { return false }
        if key == "z", let undo = editor.undoManager {
            if modifiers == .command, undo.canUndo {
                undo.undo()
                return true
            }
            if modifiers == [.command, .shift], undo.canRedo {
                undo.redo()
                return true
            }
            return false
        }
        guard modifiers == .command else { return false }
        let action: Selector
        switch key {
        case "a": action = #selector(NSText.selectAll(_:))
        case "c": action = #selector(NSText.copy(_:))
        case "v": action = #selector(NSText.paste(_:))
        case "x": action = #selector(NSText.cut(_:))
        default: return false
        }
        return NSApp.sendAction(action, to: editor, from: self)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class NotchShelfPanelRoot: NSView {
    var acceptsShelfClicks = true
    weak var activeDetailSurface: NSView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsShelfClicks else { return nil }
        let hit = super.hitTest(point)
        if let activeDetailSurface {
            guard let hit, hit === activeDetailSurface || hit.isDescendant(of: activeDetailSurface) else { return nil }
        }
        return hit === self ? nil : hit
    }
}

@MainActor
final class NotchInlineBackControl: ShelfControl {
    init() {
        super.init(icon: "chevron.left", label: DCText("뒤로"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func keyDown(with event: NSEvent) {
        let character = event.charactersIgnoringModifiers
        if (character == "\r" || character == "\u{3}" || character == " "),
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if !event.isARepeat { performClick(nil) }
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class NotchInlineDetailView: NSView {
    static let defaultContentInsets = NSEdgeInsets(top: 42, left: 12, bottom: 12, right: 12)

    private let material = NSVisualEffectView()
    private let mask = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let divider = NSView()
    private let back = NotchInlineBackControl()
    private let icon = NSImageView()
    private let heading = NSTextField(labelWithString: "")
    private let content = NSView()
    private(set) var detail: NSView?
    private var destinationSize: NSSize?
    private var contentInsets = defaultContentInsets
    private var theme = NotchShelfTheme.current()
    private var showsSurface = true

    init(onBack: @escaping () -> Void) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        mask.fillColor = NSColor.black.cgColor
        layer?.mask = mask
        outline.fillColor = NSColor.clear.cgColor
        outline.lineWidth = 2
        outline.zPosition = 1
        layer?.addSublayer(outline)

        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.setAccessibilityElement(false)
        addSubview(material)
        addSubview(content)

        back.handler = onBack
        addSubview(back)

        icon.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)
        addSubview(icon)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.setAccessibilityRole(.staticText)
        addSubview(heading)
        divider.wantsLayer = true
        divider.setAccessibilityElement(false)
        addSubview(divider)
        applyTheme(theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func display(_ view: NSView, title: String, symbol: String) {
        detachDetail()
        heading.stringValue = title
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        back.isEnabled = true
        layoutSubtreeIfNeeded()
        view.frame = content.bounds
        content.addSubview(view)
        detail = view
        needsLayout = true
    }

    func detachDetail() {
        detail?.removeFromSuperview()
        detail = nil
        content.alphaValue = 1
        back.isEnabled = false
    }

    func setDetailOpacity(_ opacity: CGFloat) { content.alphaValue = opacity }

    func setDestinationSize(_ size: NSSize, contentInsets: NSEdgeInsets? = nil) {
        destinationSize = size
        if let contentInsets { self.contentInsets = contentInsets }
        needsLayout = true
    }

    func setSurfaceVisible(_ visible: Bool) {
        guard showsSurface != visible else { return }
        showsSurface = visible
        updatePalette()
    }

    func focusDetail(prefersInput: Bool, restoring previous: NSView? = nil) {
        guard let window, let detail else { return }
        if let previous, (previous === back || previous === detail || previous.isDescendant(of: detail)),
           !previous.isHiddenOrHasHiddenAncestor, window.makeFirstResponder(previous) { return }
        if prefersInput {
            for input in editableControls(in: detail) where window.makeFirstResponder(input) { return }
            if detail.acceptsFirstResponder && window.makeFirstResponder(detail) { return }
        }
        window.makeFirstResponder(back)
    }

    func focusBackFromFirstDetailControl() -> Bool {
        // SwiftUI can wrap reverse Tab within the hosting view before AppKit reaches the header.
        guard let window, let detail, back.isEnabled, !isHiddenOrHasHiddenAncestor,
              let focused = window.firstResponder as? NSView,
              focused === back.nextValidKeyView,
              focused === detail || focused.isDescendant(of: detail) else { return false }
        return window.makeFirstResponder(back)
    }

    private func editableControls(in view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        if let field = view as? NSTextField, field.isEnabled, field.isEditable { return [field] }
        if let text = view as? NSTextView, text.isEditable { return [text] }
        return view.subviews.flatMap { editableControls(in: $0) }
    }

    func applyTheme(_ theme: NotchShelfTheme) {
        self.theme = theme
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dark = theme == .dark || theme == .island
        let name: NSAppearance.Name = switch (dark, contrast) {
        case (true, true): .accessibilityHighContrastDarkAqua
        case (true, false): .darkAqua
        case (false, true): .accessibilityHighContrastAqua
        case (false, false): .aqua
        }
        appearance = theme == .system ? nil : NSAppearance(named: name)
        updatePalette()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePalette()
    }

    private func updatePalette() {
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        material.isHidden = !showsSurface || theme == .island || contrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let surface: NSColor = theme == .island ? .black : .windowBackgroundColor
            layer?.backgroundColor = showsSurface ? surface.cgColor : nil
            outline.isHidden = !showsSurface
            outline.strokeColor = NSColor.labelColor.withAlphaComponent(contrast ? 0.68 : 0.12).cgColor
            divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
            back.applyPalette(accent: .controlAccentColor, dark: dark)
            CATransaction.commit()
        }
    }

    override func layout() {
        super.layout()
        material.frame = bounds
        let headerInset: CGFloat = 18
        back.frame = NSRect(x: headerInset, y: bounds.maxY - 39, width: 32, height: 32)
        icon.frame = NSRect(x: back.frame.maxX + 9, y: bounds.maxY - 31, width: 16, height: 16)
        let titleX = icon.frame.maxX + 6
        heading.frame = NSRect(x: titleX, y: bounds.maxY - 33, width: max(0, bounds.width - titleX - headerInset), height: 19)
        divider.frame = NSRect(x: headerInset, y: bounds.maxY - 41, width: max(0, bounds.width - 2 * headerInset), height: 1)
        // Lay the destination out once at its reading width. Animating the mask
        // reveals it without switching Calendar between stacked and split layouts.
        let size = destinationSize ?? bounds.size
        content.frame = NSRect(x: bounds.midX - size.width / 2 + contentInsets.left,
                               y: bounds.maxY - size.height + contentInsets.bottom,
                               width: max(0, size.width - contentInsets.left - contentInsets.right),
                               height: max(0, size.height - contentInsets.top - contentInsets.bottom))
        detail?.frame = content.bounds
        let path = NotchDropGeometry.shelfOutline(in: convertToLayer(bounds))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = layer?.bounds ?? .zero
        mask.path = path
        outline.frame = layer?.bounds ?? .zero
        outline.path = path
        CATransaction.commit()
    }

    func containsPresentedPoint(_ point: NSPoint) -> Bool {
        NotchDropGeometry.shelfOutline(in: bounds).contains(point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard containsPresentedPoint(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
}

@MainActor
final class NotchFileDropView: NSView {
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kr.flyjung.DynamicContinent", category: "NotchDrop")
    private let hitBacking = CAShapeLayer()
    private let cameraHitBacking = CAShapeLayer()
    private let surface = NotchDropSurface()
    private let card = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "AirDrop")
    private let subtitle = NSTextField(labelWithString: DCText("⌥ 보관함에 담기"))
    private let fileIcon = NSImageView()
    private let fileCountLabel = NSTextField(labelWithString: "")
    private let files = NSStackView()
    private let onDrop: ([URL], NSWindow, Bool) -> Bool
    private let onDragFinished: () -> Void
    private let canCommitAt: (NSPoint) -> Bool
    private var showsStore = false
    private var highlighted = false
    private var draggingSequence: Int?
    private var inTopBand = false
    private var topGuideWidth: CGFloat = 54
    private var capsuleHitPath = CGPath(rect: .zero, transform: nil)
    private var cameraHitRect = NSRect.zero
    private var pickerOcclusions: [NSRect] = []
    private(set) var guideVisible = false
    private var summarizedBoard: (name: NSPasteboard.Name, changeCount: Int)?
    private var fileCount = 0

    init(onDrop: @escaping ([URL], NSWindow, Bool) -> Bool, onDragFinished: @escaping () -> Void,
         canCommitAt: @escaping (NSPoint) -> Bool = { _ in true }) {
        self.onDrop = onDrop
        self.onDragFinished = onDragFinished
        self.canCommitAt = canCommitAt
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])

        // Both nonvisual destinations stay fixed through the animation.
        // The space between the camera and the capsule is left unpainted.
        hitBacking.fillColor = NSColor.black.withAlphaComponent(0.04).cgColor
        hitBacking.isHidden = true
        layer?.addSublayer(hitBacking)
        cameraHitBacking.fillColor = NSColor.black.withAlphaComponent(0.025).cgColor
        cameraHitBacking.isHidden = true
        layer?.addSublayer(cameraHitBacking)
        surface.layer?.opacity = 0
        addSubview(surface)

        card.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(card)

        icon.imageScaling = .scaleProportionallyDown
        icon.symbolConfiguration = .init(pointSize: 23, weight: .semibold)
        icon.contentTintColor = .systemBlue
        title.font = .preferredFont(forTextStyle: .headline, options: [:])
        title.textColor = .labelColor
        subtitle.font = .preferredFont(forTextStyle: .caption1, options: [:])
        subtitle.textColor = .secondaryLabelColor

        let text = NSStackView(views: [icon, title, subtitle])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        text.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(text)

        fileIcon.imageScaling = .scaleProportionallyDown
        fileIcon.symbolConfiguration = .init(pointSize: 34, weight: .regular)
        fileIcon.contentTintColor = .labelColor
        fileCountLabel.font = .preferredFont(forTextStyle: .caption1, options: [:])
        fileCountLabel.textColor = .secondaryLabelColor
        files.orientation = .vertical
        files.alignment = .centerX
        files.spacing = 6
        files.translatesAutoresizingMaskIntoConstraints = false
        files.addArrangedSubview(fileIcon)
        files.addArrangedSubview(fileCountLabel)
        files.isHidden = true
        card.addSubview(files)

        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            card.heightAnchor.constraint(equalToConstant: NotchDropGeometry.cardHeight),
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
            text.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 28),
            text.trailingAnchor.constraint(lessThanOrEqualTo: files.leadingAnchor, constant: -16),
            text.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            files.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -28),
            files.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            files.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
            fileIcon.widthAnchor.constraint(equalToConstant: 42),
            fileIcon.heightAnchor.constraint(equalToConstant: 38),
        ])
        updateAccessibilityAppearance()
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        surface.frame = NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
                               height: NotchDropGeometry.cardHeight)
        capsuleHitPath = NotchDropGeometry.capsulePath(in: surface.frame)
        surface.setShape(NotchDropGeometry.capsulePath(in: surface.bounds))
        let cameraBottom = surface.frame.maxY + NotchDropGeometry.gapBelowNotch
        let camera = NSRect(x: bounds.midX - topGuideWidth / 2, y: cameraBottom, width: topGuideWidth,
                            height: max(0, bounds.maxY - cameraBottom))
        cameraHitRect = camera.insetBy(dx: -9, dy: 0)
        updateHitBackings()
    }

    func setPickerOcclusions(_ frames: [NSRect]) {
        guard let window else { return }
        let localFrames = frames.map { convert(window.convertFromScreen($0), from: nil) }.filter { $0.intersects(bounds) }
        guard localFrames != pickerOcclusions else { return }
        pickerOcclusions = localFrames
        updateHitBackings()
        if guideConflictsWithPicker {
            setGuideVisible(false, animated: false)
        }
    }

    private func updateHitBackings() {
        let masked = pickerOcclusions.map { CGPath(rect: $0, transform: nil) }
        let camera = CGPath(rect: cameraHitRect.insetBy(dx: 9, dy: 0), transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hitBacking.frame = bounds
        hitBacking.path = masked.reduce(capsuleHitPath) { $0.subtracting($1) }
        cameraHitBacking.frame = bounds
        cameraHitBacking.path = masked.reduce(camera) { $0.subtracting($1) }
        CATransaction.commit()
    }

    private var guideConflictsWithPicker: Bool {
        pickerOcclusions.contains { capsuleHitPath.intersects(CGPath(rect: $0, transform: nil)) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The card and its labels are visual only. Use the registered view
        // throughout the card and guide so they share one drop destination.
        let location = convert(point, from: superview)
        return !isHiddenOrHasHiddenAncestor && containsDropPoint(location) ? self : nil
    }

    func setGuideWidth(_ width: CGFloat) {
        guard width != topGuideWidth else { return }
        topGuideWidth = width
        needsLayout = true
    }

    func setDestinationActive(_ active: Bool) {
        guard hitBacking.isHidden == active else { return }
        hitBacking.isHidden = !active
        cameraHitBacking.isHidden = !active
        if !active {
            summarizedBoard = nil
            setFileCount(0)
            setGuideVisible(false, animated: false)
        }
    }

    func updateFileSummary(from pasteboard: NSPasteboard) {
        let revision = (name: pasteboard.name, changeCount: pasteboard.changeCount)
        if let summarizedBoard, summarizedBoard == revision, fileCount > 0 { return }
        // Read only the declared representations. Finder URLs are read separately,
        // in performDragOperation, after the user has released a drop.
        let count = pasteboard.pasteboardItems?.lazy.filter { $0.types.contains(.fileURL) }.count ?? 0
        summarizedBoard = revision
        setFileCount(count)
    }

    private func setFileCount(_ count: Int) {
        guard count != fileCount else { return }
        fileCount = count
        files.isHidden = count == 0
        fileCountLabel.stringValue = count > 0 ? localizedNotchFileCount(count) : ""
        let symbol = count > 1 ? "doc.on.doc.fill" : "doc.fill"
        fileIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
    }

    func setGuideVisible(_ requested: Bool, animated: Bool = true) {
        let visible = requested && !guideConflictsWithPicker
        guard visible != guideVisible || !animated, let layer = surface.layer else { return }
        guideVisible = visible
        let topCenter = surface.convertToLayer(NSPoint(x: surface.bounds.midX, y: surface.bounds.maxY))
        NotchExpansion.set(layer, topCenter: topCenter, expanded: visible, animated: animated)
    }

    func configure(stores: Bool) {
        guard stores != showsStore else { return }
        showsStore = stores
        updateAppearance()
    }

    func resetHighlight() {
        setHighlighted(false)
    }

    private var prefersDark: Bool? = true

    func applyTheme(prefersDark: Bool?, islandBlack: Bool) {
        self.prefersDark = prefersDark
        surface.islandBlack = islandBlack
        updateAccessibilityAppearance()
    }

    func updateAccessibilityAppearance() {
        let workspace = NSWorkspace.shared
        if let prefersDark {
            let highContrast = workspace.accessibilityDisplayShouldIncreaseContrast
            let name: NSAppearance.Name = prefersDark
                ? (highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
                : (highContrast ? .accessibilityHighContrastAqua : .aqua)
            appearance = NSAppearance(named: name)
        } else {
            appearance = nil
        }
        surface.updateMaterial()
        if workspace.accessibilityDisplayShouldReduceMotion {
            setGuideVisible(guideVisible, animated: false)
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingSequence = sender.draggingSequenceNumber
        reportDragLocation("Entered", sender: sender)
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if NSEvent.pressedMouseButtons & 1 != 0 {
            configure(stores: NSEvent.modifierFlags.contains(.option))
        }
        let reachedTop = cameraHitRect.contains(convert(sender.draggingLocation, from: nil))
        if reachedTop != inTopBand {
            inTopBand = reachedTop
            reportDragLocation("Updated across top-band boundary", sender: sender)
        }
        let accepts = acceptsCopy(sender)
        if accepts {
            updateFileSummary(from: sender.draggingPasteboard)
            setGuideVisible(true)
        }
        setHighlighted(accepts)
        return accepts ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if let sender { reportDragLocation("Exited", sender: sender) }
        inTopBand = false
        resetHighlight()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        guard draggingSequence == sender.draggingSequenceNumber else { return }
        draggingSequence = nil
        inTopBand = false
        onDragFinished()
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        acceptsCopy(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        reportDragLocation("Dropped", sender: sender)
        let pasteboard = sender.draggingPasteboard
        guard acceptsCopy(sender), let window, canCommitAt(window.convertPoint(toScreen: sender.draggingLocation)),
              let urls = pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
              ) as? [URL], !urls.isEmpty, urls.count == pasteboard.pasteboardItems?.count,
              urls.allSatisfy(Self.isLocalFileURL) else { return false }
        return onDrop(urls, window, showsStore)
    }

    private func reportDragLocation(_ event: String, sender: any NSDraggingInfo) {
        guard let window else { return }
        let point = window.convertPoint(toScreen: sender.draggingLocation)
        log.debug("\(event, privacy: .public): x=\(point.x, privacy: .public) y=\(point.y, privacy: .public)")
    }

    private func acceptsCopy(_ sender: any NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        return containsDropPoint(point)
            && sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.availableType(from: [.fileURL]) != nil
    }

    private func containsDropPoint(_ point: NSPoint) -> Bool {
        (capsuleHitPath.contains(point) || cameraHitRect.contains(point)) && !pickerOcclusions.contains { $0.contains(point) }
    }

    nonisolated private static func isLocalFileURL(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        let host = url.host ?? ""
        return host.isEmpty || host.caseInsensitiveCompare("localhost") == .orderedSame
    }

    private func setHighlighted(_ value: Bool) {
        guard value != highlighted else { return }
        highlighted = value
        updateAppearance()
    }

    private func updateAppearance() {
        if showsStore {
            title.stringValue = highlighted ? DCText("놓아서 보관함에 담기") : DCText("보관함에 담기")
            subtitle.stringValue = DCText("⌥ 없이 AirDrop")
        } else {
            title.stringValue = highlighted ? DCText("놓아서 AirDrop 열기") : "AirDrop"
            subtitle.stringValue = DCText("⌥ 보관함에 담기")
        }
        let symbol = showsStore ? "tray.and.arrow.down.fill" : "antenna.radiowaves.left.and.right"
        let fallback = showsStore ? "tray" : "arrow.up.right.circle"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
    }
}

@MainActor
private final class NotchDropSurface: NSView {
    var islandBlack = true
    private let mask = CAShapeLayer()
    private let outline = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        mask.fillColor = NSColor.black.cgColor
        layer?.mask = mask
        outline.fillColor = NSColor.clear.cgColor
        outline.lineWidth = 2
        outline.zPosition = 1
        layer?.addSublayer(outline)
        updateMaterial()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateMaterial()
    }

    func setShape(_ path: CGPath) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        mask.path = path
        outline.frame = bounds
        outline.path = path
        CATransaction.commit()
    }

    func updateMaterial() {
        let workspace = NSWorkspace.shared
        let highContrast = workspace.accessibilityDisplayShouldIncreaseContrast
            || effectiveAppearance.name == .accessibilityHighContrastAqua
            || effectiveAppearance.name == .accessibilityHighContrastDarkAqua
        updateColors(highContrast: highContrast)
    }

    private func updateColors(highContrast: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // Only the detached, lower capsule uses an opaque fill.
            layer?.backgroundColor = (islandBlack ? NSColor.black : .windowBackgroundColor).cgColor
            outline.strokeColor = highContrast ? NSColor.labelColor.cgColor : nil
        }
    }
}

@MainActor
private enum NotchExpansion {
    static func set(_ layer: CALayer, topCenter: CGPoint, expanded: Bool, animated: Bool) {
        let displayed = layer.presentation() ?? layer
        let hasHiddenEndpoint = layer.opacity == 0
            && layer.animation(forKey: "notchSize") == nil
            && layer.animation(forKey: "notchOpacity") == nil
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let horizontalScale: CGFloat = 0.28
        let verticalScale: CGFloat = 0.012
        let bounds = layer.bounds
        let anchor = CGPoint(x: bounds.minX + bounds.width * layer.anchorPoint.x,
                             y: bounds.minY + bounds.height * layer.anchorPoint.y)
        var collapsed = CATransform3DMakeScale(horizontalScale, verticalScale, 1)
        // AppKit configures the backing layer's anchor. Compensate in layer coordinates
        // so the top center stays fixed while every other point scales around it.
        collapsed.m41 = (topCenter.x - anchor.x) * (1 - horizontalScale)
        collapsed.m42 = (topCenter.y - anchor.y) * (1 - verticalScale)

        // A newly armed destination may be ordered while its guide is still hidden.
        // Use the collapsed endpoint until the compositor has a visible state to preserve.
        let oldTransform = hasHiddenEndpoint ? collapsed : displayed.transform
        let oldOpacity = hasHiddenEndpoint ? 0 : displayed.opacity
        let targetTransform = expanded || reduceMotion ? CATransform3DIdentity : collapsed
        let targetOpacity: Float = expanded ? 1 : 0
        layer.removeAnimation(forKey: "notchSize")
        layer.removeAnimation(forKey: "notchOpacity")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = targetTransform
        layer.opacity = targetOpacity
        CATransaction.commit()
        guard animated else { return }

        if reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = oldOpacity
            fade.toValue = targetOpacity
            fade.duration = 0.12 * Double(abs(oldOpacity - targetOpacity))
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "notchOpacity")
            return
        }

        let size = CASpringAnimation(keyPath: "transform")
        size.mass = 1
        size.stiffness = 580
        size.damping = 2 * sqrt(size.stiffness * size.mass)
        size.fromValue = NSValue(caTransform3D: oldTransform)
        size.toValue = NSValue(caTransform3D: targetTransform)
        size.duration = size.settlingDuration
        layer.add(size, forKey: "notchSize")

        if !expanded {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [oldOpacity, oldOpacity, targetOpacity]
            fade.keyTimes = [0, 0.80, 1]
            fade.duration = size.duration
            layer.add(fade, forKey: "notchOpacity")
        }
    }
}
