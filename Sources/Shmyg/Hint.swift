import AppKit
import ObjectiveC

extension NSView {
    /// Ставит слежение за мышью заново, не трогая чужое: раньше вместе со своим стирались и подсказки.
    func trackHover(_ extra: NSTrackingArea.Options = []) {
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        var o: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        o.formUnion(extra)
        addTrackingArea(NSTrackingArea(rect: .zero, options: o, owner: self))
    }
}

/// Подсказка: что делает кнопка, какой клавишей, а у серой кнопки — почему она не нажимается.
final class Hint: NSObject {
    var title: String, text: String
    let keys: String
    /// Почему кнопка сейчас не нажимается.
    var off: String
    private weak var view: NSView?
    private static var tag = 0
    private static var turn = 0
    private static var lastHidden = Date.distantPast
    static let panel = HintPanel()

    private init(_ v: NSView, _ title: String, _ text: String, _ keys: String, _ off: String) {
        view = v; self.title = title; self.text = text; self.keys = keys; self.off = off
    }

    static func attach(_ v: NSView, _ title: String, _ text: String, keys: String = "", off: String = "") {
        let h = Hint(v, title, text, keys, off)
        objc_setAssociatedObject(v, &tag, h, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        v.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: h))
        v.setAccessibilityHelp(text)
    }
    static func of(_ v: NSView) -> Hint? { objc_getAssociatedObject(v, &tag) as? Hint }

    // Имена ровно те, которыми зовёт система: без этого подсказка молчит.
    @objc(mouseEntered:) func mouseEntered(with e: NSEvent) { arm() }
    @objc(mouseExited:) func mouseExited(with e: NSEvent) { Hint.hide() }

    /// Первая ждёт треть секунды; дальше, пока мышь идёт по кнопкам, подсказки сменяются сразу.
    func arm() {
        Hint.turn += 1
        let t = Hint.turn
        let wait = Date().timeIntervalSince(Hint.lastHidden) < 0.4 ? 0.02 : 0.35
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, Hint.turn == t, let v = self.view, let w = v.window, w.isVisible, !v.isHiddenOrHasHiddenAncestor else { return }
            let sleeping = (v as? NSControl)?.isEnabled == false && !self.off.isEmpty
            Hint.panel.show(self.title, sleeping ? self.off : self.text, self.keys, under: v, in: w)
        }
    }
    static func hide() {
        turn += 1
        guard panel.isVisible else { return }
        lastHidden = Date()
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

final class HintPanel: NSPanel {
    let body = HintView()
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        contentView = body
    }
    override var canBecomeKey: Bool { false }

    func show(_ title: String, _ text: String, _ keys: String, under v: NSView, in w: NSWindow) {
        body.set(title, text, keys)
        let size = body.fit
        let r = w.convertToScreen(v.convert(v.bounds, to: nil))
        let screen = (w.screen ?? NSScreen.main)?.visibleFrame ?? r
        var o = NSPoint(x: r.midX - size.width / 2, y: r.minY - size.height - 7)
        if !quiet { o.x = min(max(o.x, screen.minX + 6), screen.maxX - size.width - 6) }
        if !quiet && o.y < screen.minY + 6 { o.y = r.maxY + 7 }
        appearance = w.effectiveAppearance
        setFrame(NSRect(origin: o, size: size), display: true)
        if parent !== w { parent?.removeChildWindow(self); w.addChildWindow(self, ordered: .above) }
        orderFront(nil)
        invalidateShadow()
    }
}

final class HintView: NSView {
    private(set) var title = "", text = "", keys = ""
    private var head: NSAttributedString { NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: Theme.hex(0xFFFFFF)]) }
    private var note: NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 1.5
        return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.hex(0xB9C6D2), .paragraphStyle: p])
    }
    private var cap: NSAttributedString { NSAttributedString(string: keys, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.hex(0xE3EAF0)]) }
    private var noteSize: NSSize { text.isEmpty ? .zero : note.boundingRect(with: NSSize(width: 236, height: 200), options: .usesLineFragmentOrigin).size }
    private var capWidth: CGFloat { keys.isEmpty ? 0 : ceil(cap.size().width) + 12 }

    func set(_ t: String, _ n: String, _ k: String) { title = t; text = n; keys = k; needsDisplay = true }
    var fit: NSSize {
        let top = ceil(head.size().width) + (keys.isEmpty ? 0 : capWidth + 14)
        return NSSize(width: ceil(max(top, noteSize.width)) + 25, height: 18 + 16 + (text.isEmpty ? 0 : ceil(noteSize.height) + 4))
    }
    /// Сколько высоты нужно тексту при такой ширине: проверка, что ничего не обрежется.
    func height(for w: CGFloat) -> CGFloat { text.isEmpty ? 0 : 29 + ceil(note.boundingRect(with: NSSize(width: w - 23, height: 400), options: .usesLineFragmentOrigin).height) + 8 }
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        fillRound(bounds, 8, Theme.toast)
        head.draw(at: NSPoint(x: 12, y: 9))
        if !keys.isEmpty {
            let k = NSRect(x: bounds.width - 12 - capWidth, y: 8, width: capWidth, height: 18)
            fillRound(k, 4.5, Theme.hex(0xFFFFFF, 0.14))
            let s = cap.size()
            cap.draw(at: NSPoint(x: k.midX - s.width / 2, y: k.midY - s.height / 2))
        }
        if !text.isEmpty { note.draw(with: NSRect(x: 12, y: 29, width: bounds.width - 23, height: 200), options: .usesLineFragmentOrigin) }
    }
}
