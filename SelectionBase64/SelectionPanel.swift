import AppKit

@MainActor
final class SelectionPanel: NSObject {
    private let shadowInset: CGFloat = 8
    private let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 140, height: 38),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let button = ActionButton(title: "", target: nil, action: nil)
    private var performAction: (() -> Void)?

    override init() {
        super.init()
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.title = "逗包派活"

        let content = NSView()
        panel.contentView = content
        button.isBordered = false
        button.focusRingType = .none
        button.target = self
        button.action = #selector(performConversion)
        button.wantsLayer = true
        button.layer?.shadowColor = NSColor.black.cgColor
        button.layer?.shadowOpacity = 0.19
        button.layer?.shadowRadius = 5
        button.layer?.shadowOffset = CGSize(width: 0, height: -2)
        content.addSubview(button)
    }

    func show(conversion: Conversion, bounds: CGRect?, dragStart: NSPoint?, pointer: NSPoint, perform: @escaping () -> Void) {
        let screens = NSScreen.screens
        let selection = bounds.flatMap { bounds in
            screens.first.map { primary in
                NSRect(x: bounds.minX, y: primary.frame.maxY - bounds.maxY,
                       width: bounds.width, height: bounds.height)
            }
        }
        var screen = screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
        if dragStart == nil, let selection, let selectionScreen = screens.first(where: {
            $0.frame.contains(NSPoint(x: selection.midX, y: selection.midY))
        }) ?? screens.first(where: { $0.frame.intersects(selection) }) {
            screen = selectionScreen
        }
        guard let screen else { return }
        let left = dragStart.flatMap { screen.frame.contains($0) ? min($0.x, pointer.x) : nil } ?? pointer.x
        let fallback = NSRect(origin: NSPoint(x: left, y: pointer.y), size: .zero)
        let visibleSelection = selection?.intersection(screen.frame)
        let anchor = visibleSelection.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        button.configure(for: conversion)
        let visibleFrame = screen.visibleFrame.insetBy(dx: shadowInset, dy: shadowInset)
        let frame = Self.placement(for: button.fittingSize, above: anchor, within: visibleFrame)
        performAction = perform
        panel.setFrame(frame.insetBy(dx: -shadowInset, dy: -shadowInset), display: true)
        if let content = panel.contentView {
            button.frame = content.bounds.insetBy(dx: shadowInset, dy: shadowInset)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        performAction = nil
        panel.orderOut(nil)
    }

    static func placement(for size: NSSize, above anchor: NSRect, within screen: NSRect) -> NSRect {
        let gap: CGFloat = 7
        let above = anchor.maxY + gap
        let preferredY = above + size.height <= screen.maxY ? above : anchor.minY - gap - size.height
        let x = max(screen.minX, min(anchor.minX, screen.maxX - size.width))
        let y = max(screen.minY, min(preferredY, screen.maxY - size.height))
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    @objc private func performConversion() {
        performAction?()
    }
}

private final class ActionButton: NSButton {
    private let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private let symbolSize: CGFloat = 14
    private let symbolSpacing: CGFloat = 7
    private let horizontalPadding: CGFloat = 13
    private var symbol: NSImage?
    private var hoverTracking: NSTrackingArea?
    private var isHovered = false

    override var fittingSize: NSSize {
        let width = ceil((title as NSString).size(withAttributes: [.font: titleFont]).width)
        let symbolWidth = symbol == nil ? 0 : symbolSize + symbolSpacing
        return NSSize(width: width + symbolWidth + horizontalPadding * 2, height: 34)
    }

    func configure(for conversion: Conversion) {
        title = conversion.title
        setAccessibilityLabel(title)
        let symbolName: String
        switch conversion {
        case .encode: symbolName = "chevron.left.forwardslash.chevron.right"
        case .decode: symbolName = "text.alignleft"
        }
        symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        isHovered = false
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let face = dark ? NSColor(srgbRed: 0.15, green: 0.17, blue: 0.21, alpha: 1) : .white
        let accent = dark
            ? NSColor(srgbRed: 0.69, green: 0.77, blue: 0.98, alpha: 1)
            : NSColor(srgbRed: 0.27, green: 0.37, blue: 0.60, alpha: 1)
        let border = dark ? NSColor.white.withAlphaComponent(0.17) : NSColor.black.withAlphaComponent(0.11)
        let radius = (bounds.height - 0.5) / 2
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
        face.setFill()
        outline.fill()
        if isHovered || isHighlighted {
            accent.withAlphaComponent(isHighlighted ? 0.17 : 0.09).setFill()
            outline.fill()
        }
        border.setStroke()
        outline.lineWidth = 0.5
        outline.stroke()

        var titleX = horizontalPadding
        if let icon = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [accent])) {
            let scale = min(1, symbolSize / max(icon.size.width, icon.size.height))
            let size = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
            icon.draw(in: NSRect(x: horizontalPadding + (symbolSize - size.width) / 2,
                                 y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            titleX += symbolSize + symbolSpacing
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: NSColor.labelColor]
        let titleHeight = (title as NSString).size(withAttributes: attributes).height
        (title as NSString).draw(at: NSPoint(x: titleX, y: (bounds.height - titleHeight) / 2), withAttributes: attributes)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        hoverTracking = tracking
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
