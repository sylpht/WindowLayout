import AppKit
import QuartzCore

/// A schematic, noninteractive example. Only the caller can confirm access (step 3).
final class AccessIllustration: NSView {
    private var step = 0
    private let pulse = CALayer()
    private let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
        ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
        wantsLayer = true
        pulse.opacity = 0
        pulse.borderWidth = 1.5
        layer?.addSublayer(pulse)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func display(step: Int, animated: Bool) {
        let previous = self.step
        self.step = (0...3).contains(step) ? step : 0
        needsLayout = true
        needsDisplay = true
        pulse.removeAllAnimations()
        layer?.removeAnimation(forKey: "step")
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        if self.step != previous {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.18
            layer?.add(fade, forKey: "step")
        }
        guard self.step != 3 else { return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 1.48
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.95
        opacity.toValue = 0
        let hint = CAAnimationGroup()
        hint.animations = [scale, opacity]
        hint.duration = 0.8
        hint.repeatCount = 2
        hint.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulse.add(hint, forKey: "hint")
    }

    private var card: NSRect {
        let width = min(356, max(0, bounds.width - 24))
        return NSRect(x: floor(bounds.midX - width / 2), y: floor(bounds.midY - 43), width: width, height: 86)
    }
    private var plus: NSRect { NSRect(x: card.minX + 8, y: card.minY + 6, width: 25, height: 22) }
    private var minus: NSRect { plus.offsetBy(dx: 30, dy: 0) }
    private var toggle: NSRect { NSRect(x: card.maxX - 49, y: card.minY + 51, width: 32, height: 18) }

    override func layout() {
        super.layout()
        let target = step == 2 ? toggle : (step == 1 ? plus : minus)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulse.frame = target.insetBy(dx: -3, dy: -3)
        pulse.cornerRadius = step == 2 ? 12 : 8
        pulse.borderColor = NSColor.systemBlue.cgColor
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = step == 3 ? NSColor.systemGreen : .systemBlue
        let background = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        NSGradient(starting: accent.withAlphaComponent(0.13), ending: accent.withAlphaComponent(0.035))?
            .draw(in: background, angle: -32)

        if step == 3 {
            let app = NSRect(x: card.midX - 34, y: card.midY - 34, width: 68, height: 68)
            icon?.draw(in: app)
            let badge = NSRect(x: app.maxX - 23, y: app.minY, width: 26, height: 26)
            fill(badge.insetBy(dx: -2, dy: -2), radius: 15, color: .controlBackgroundColor)
            fill(badge, radius: 13, color: accent)
            symbol("checkmark", in: badge, size: 14, color: .white)
            return
        }

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.15)
        shadow.set()
        fill(card, radius: 10, color: .controlBackgroundColor)
        NSGraphicsContext.restoreGraphicsState()

        let row = NSRect(x: card.minX + 6, y: toggle.midY - 20, width: card.width - 12, height: 40)
        if step == 0 { fill(row, radius: 6, color: accent.withAlphaComponent(0.13)) }
        icon?.draw(in: NSRect(x: card.minX + 14, y: row.midY - 15, width: 30, height: 30))
        let title = step == 1 ? "WindowLayout.app" : "WindowLayout"
        (title as NSString).draw(at: NSPoint(x: card.minX + 52, y: row.midY - 8),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                                  .foregroundColor: NSColor.labelColor])
        if step == 1 {
            symbol("folder", in: toggle, size: 16, color: .secondaryLabelColor)
        } else {
            if step == 2 {
                fill(toggle.insetBy(dx: -3, dy: -3), radius: 12, color: accent)
                fill(toggle.insetBy(dx: -1, dy: -1), radius: 10, color: .controlBackgroundColor)
            }
            fill(toggle, radius: 9, color: step == 0 ? accent : .systemGray)
            fill(NSRect(x: toggle.minX + (step == 0 ? 16 : 2), y: toggle.minY + 2, width: 14, height: 14),
                 radius: 7, color: .white)
        }

        NSColor.separatorColor.setFill()
        NSRect(x: card.minX, y: card.minY + 34, width: card.width, height: 1).fill()
        for (name, box, active) in [("plus", plus, step == 1), ("minus", minus, step == 0)] {
            if active { fill(box, radius: 5, color: accent) }
            symbol(name, in: box, size: 12, color: active ? .white : .secondaryLabelColor)
        }
        let label = L.s("Пример", "Example", "示例") as NSString
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                     .foregroundColor: NSColor.secondaryLabelColor]
        label.draw(at: NSPoint(x: card.maxX - 16 - label.size(withAttributes: style).width, y: plus.midY - 7),
                   withAttributes: style)
    }

    private func fill(_ rect: NSRect, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private func symbol(_ name: String, in rect: NSRect, size: CGFloat, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        image.draw(at: NSPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2),
                   from: .zero, operation: .sourceOver, fraction: 1)
    }
}
