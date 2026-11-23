import AppKit
import CoreGraphics
import os
import QuartzCore

@MainActor
struct NotchDropGeometry {
    static let cardHeight: CGFloat = 90
    static let gapBelowNotch: CGFloat = 8
    private static let capsuleWidth: CGFloat = 312

    let hoverFrame: NSRect
    let approachFrame: NSRect
    let dropFrame: NSRect
    let topGuideWidth: CGFloat
    private let shelfTop: CGFloat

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
        let top = frame.maxY
        let center: CGFloat
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, left.maxX < right.minX {
            center = (left.maxX + right.minX) / 2
            topGuideWidth = right.minX - left.maxX
        } else {
            center = frame.midX
            topGuideWidth = 54
        }
        let topBand = max(screen.safeAreaInsets.top, 24)
        shelfTop = top - topBand - Self.gapBelowNotch
        hoverFrame = NSRect(x: center - 55, y: top - topBand - 6, width: 110, height: topBand + 7)
        dropFrame = NSRect(x: center - Self.capsuleWidth / 2, y: shelfTop - Self.cardHeight,
                          width: Self.capsuleWidth, height: top - shelfTop + Self.cardHeight)
        approachFrame = dropFrame.insetBy(dx: -46, dy: -38).intersection(frame)
    }

    func shelfFrame(showsFeedback: Bool) -> NSRect {
        let height: CGFloat = showsFeedback ? 78 : 58
        return NSRect(x: dropFrame.minX, y: shelfTop - height, width: dropFrame.width, height: height)
    }

    func keepsShelfOpen(at point: NSPoint) -> Bool {
        shelfFrame(showsFeedback: true).union(hoverFrame).insetBy(dx: -8, dy: -7).contains(point)
    }

    static func capsulePath(in bounds: NSRect) -> CGPath {
        let radius = bounds.height / 2
        return CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

@MainActor
final class NotchPanel: NSPanel {
    init(content: NSView, level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        hidesOnDeactivate = false
        isMovable = false
        hasShadow = false
        acceptsMouseMovedEvents = true
        isOpaque = false
        backgroundColor = .clear
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class NotchShelfView: NSView {
    private let glass = NSGlassEffectView()
    private let capsuleMask = CAShapeLayer()
    private let timerButton: NotchShelfButton
    private let feedback = NSTextField(labelWithString: "")
    private let onTray: () -> Void
    private let onTimer: () -> Void
    private let onSettings: () -> Void

    init(onTray: @escaping () -> Void, onTimer: @escaping () -> Void, onSettings: @escaping () -> Void) {
        self.onTray = onTray
        self.onTimer = onTimer
        self.onSettings = onSettings
        timerButton = NotchShelfButton(title: "5분 타이머", icon: "timer")
        super.init(frame: .zero)
        wantsLayer = true
        capsuleMask.fillColor = NSColor.black.cgColor
        layer?.mask = capsuleMask
        glass.style = .regular
        glass.effectIsInteractive = true
        glass.tintColor = .black
        glass.wantsLayer = true
        glass.layer?.backgroundColor = NSColor.black.cgColor
        glass.layer?.masksToBounds = true
        addSubview(glass)
        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.black.cgColor
        glass.contentView = content

        let tray = NotchShelfButton(title: "보관함", icon: "tray")
        let settings = NotchShelfButton(title: "설정", icon: "gearshape")
        tray.target = self
        tray.action = #selector(openTray)
        timerButton.target = self
        timerButton.action = #selector(toggleTimer)
        settings.target = self
        settings.action = #selector(openSettings)

        let controls = NSStackView(views: [tray, timerButton, settings])
        controls.spacing = 8
        controls.alignment = .centerY
        controls.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(controls)

        feedback.textColor = .secondaryLabelColor
        feedback.font = .preferredFont(forTextStyle: .caption1, options: [:])
        feedback.lineBreakMode = .byTruncatingTail
        feedback.maximumNumberOfLines = 1
        feedback.isHidden = true
        feedback.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(feedback)

        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
            controls.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            tray.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            timerButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            settings.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            feedback.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 5),
            feedback.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
            feedback.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
        updateAccessibilityAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.cornerRadius = bounds.height / 2
        glass.layer?.cornerRadius = glass.cornerRadius
        glass.contentView?.layer?.cornerRadius = glass.cornerRadius
        glass.contentView?.layer?.masksToBounds = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsuleMask.frame = bounds
        capsuleMask.path = NotchDropGeometry.capsulePath(in: bounds)
        CATransaction.commit()
    }

    @discardableResult
    func setExpanded(_ expanded: Bool, animated: Bool) -> TimeInterval {
        layoutSubtreeIfNeeded()
        guard let layer = glass.layer else { return 0 }
        return NotchExpansion.set(layer, expanded: expanded, animated: animated)
    }

    func updateAccessibilityAppearance() {
        let workspace = NSWorkspace.shared
        appearance = NSAppearance(named: workspace.accessibilityDisplayShouldIncreaseContrast
                                  ? .accessibilityHighContrastDarkAqua : .darkAqua)
    }

    func update(timerEnd: Date?, feedback message: String?) {
        if let timerEnd, timerEnd > .now {
            let seconds = Int(ceil(timerEnd.timeIntervalSinceNow))
            timerButton.title = String(format: "%d:%02d", seconds / 60, seconds % 60)
            timerButton.setAccessibilityLabel("타이머 취소. \(seconds / 60)분 \(seconds % 60)초 남음")
            timerButton.toolTip = "타이머 취소"
        } else {
            timerButton.title = "5분 타이머"
            timerButton.setAccessibilityLabel("5분 타이머 시작")
            timerButton.toolTip = "5분 타이머 시작"
        }
        feedback.stringValue = message ?? ""
        feedback.toolTip = message
        feedback.isHidden = message == nil
    }

    @objc private func openTray() { onTray() }
    @objc private func toggleTimer() { onTimer() }
    @objc private func openSettings() { onSettings() }
}

@MainActor
private final class NotchShelfButton: NSButton {
    init(title: String, icon: String) {
        super.init(frame: .zero)
        self.title = title
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        imagePosition = .imageLeading
        toolTip = title
        bezelStyle = .rounded
        controlSize = .small
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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
    private let subtitle = NSTextField(labelWithString: "⌥ 보관함에 담기")
    private let fileIcon = NSImageView()
    private let fileCountLabel = NSTextField(labelWithString: "")
    private let files = NSStackView()
    private let onDrop: ([URL], NSWindow, Bool) -> Bool
    private let onDragFinished: () -> Void
    private var showsStore = false
    private var highlighted = false
    private var draggingSequence: Int?
    private var inTopBand = false
    private var topGuideWidth: CGFloat = 54
    private var capsuleHitPath = CGPath(rect: .zero, transform: nil)
    private var cameraHitRect = NSRect.zero
    private var guideVisible = false
    private var summarizedBoard: (name: NSPasteboard.Name, changeCount: Int)?
    private var fileCount = 0

    init(onDrop: @escaping ([URL], NSWindow, Bool) -> Bool, onDragFinished: @escaping () -> Void) {
        self.onDrop = onDrop
        self.onDragFinished = onDragFinished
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hitBacking.frame = bounds
        hitBacking.path = capsuleHitPath
        cameraHitBacking.frame = bounds
        cameraHitBacking.path = CGPath(rect: camera, transform: nil)
        CATransaction.commit()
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
        fileCountLabel.stringValue = count > 0 ? "파일 \(count)개" : ""
        let symbol = count > 1 ? "doc.on.doc.fill" : "doc.fill"
        fileIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
    }

    func setGuideVisible(_ visible: Bool, animated: Bool = true) {
        guard visible != guideVisible || !animated, let layer = surface.layer else { return }
        let firstOpening = visible && !guideVisible && layer.opacity == 0 && layer.animation(forKey: "notchSize") == nil
        guideVisible = visible
        if firstOpening {
            NotchExpansion.set(layer, expanded: false, animated: false)
        }
        NotchExpansion.set(layer, expanded: visible, animated: animated)
    }

    func configure(stores: Bool) {
        guard stores != showsStore else { return }
        showsStore = stores
        updateAppearance()
    }

    func resetHighlight() {
        setHighlighted(false)
    }

    func updateAccessibilityAppearance() {
        let workspace = NSWorkspace.shared
        appearance = NSAppearance(named: workspace.accessibilityDisplayShouldIncreaseContrast
                                  ? .accessibilityHighContrastDarkAqua : .darkAqua)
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
        guard acceptsCopy(sender), let window,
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
        capsuleHitPath.contains(point) || cameraHitRect.contains(point)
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
            title.stringValue = highlighted ? "놓아서 보관함에 담기" : "보관함에 담기"
            subtitle.stringValue = "⌥ 없이 AirDrop"
        } else {
            title.stringValue = highlighted ? "놓아서 AirDrop 열기" : "AirDrop"
            subtitle.stringValue = "⌥ 보관함에 담기"
        }
        let symbol = showsStore ? "tray.and.arrow.down.fill" : "antenna.radiowaves.left.and.right"
        let fallback = showsStore ? "tray" : "arrow.up.right.circle"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
    }
}

@MainActor
private final class NotchDropSurface: NSView {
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
            layer?.backgroundColor = NSColor.black.cgColor
            outline.strokeColor = highContrast ? NSColor.labelColor.cgColor : nil
        }
    }
}

@MainActor
private enum NotchExpansion {
    @discardableResult
    static func set(_ layer: CALayer, expanded: Bool, animated: Bool) -> TimeInterval {
        let displayed = layer.presentation() ?? layer
        let oldTransform = displayed.transform
        let oldOpacity = displayed.opacity
        var collapsed = CATransform3DMakeScale(0.42, 0.24, 1)
        collapsed.m42 = (layer.bounds.maxY - layer.bounds.midY) * (1 - 0.24)
        let targetTransform = expanded ? CATransform3DIdentity : collapsed
        let targetOpacity: Float = expanded ? 1 : 0
        layer.removeAnimation(forKey: "notchSize")
        layer.removeAnimation(forKey: "notchOpacity")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = targetTransform
        layer.opacity = targetOpacity
        CATransaction.commit()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return 0 }

        let size = CASpringAnimation(keyPath: "transform")
        size.mass = 1
        size.stiffness = 580
        size.damping = 2 * sqrt(size.stiffness * size.mass)
        size.fromValue = NSValue(caTransform3D: oldTransform)
        size.toValue = NSValue(caTransform3D: targetTransform)
        size.duration = size.settlingDuration
        layer.add(size, forKey: "notchSize")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = oldOpacity
        fade.toValue = targetOpacity
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.duration = min(size.duration, expanded ? 0.16 : 0.20)
        layer.add(fade, forKey: "notchOpacity")
        return size.duration
    }
}
