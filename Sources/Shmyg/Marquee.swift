import AppKit

/// Плавная подсветка: значение едет от 0 к 1 за восьмую секунды. Один таймер на всех, и только пока есть что двигать.
final class Fade {
    private(set) var value: CGFloat = 0
    private var goal: CGFloat = 0
    private weak var view: NSView?
    private static var moving = [ObjectIdentifier: Fade]()
    private static var timer: Timer?
    init(_ v: NSView) { view = v }

    func set(_ on: Bool, animated: Bool = true) {
        let g: CGFloat = on ? 1 : 0
        guard g != goal || (!animated && value != g) else { return }
        goal = g
        if !animated || view?.window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            value = g
            Fade.moving[ObjectIdentifier(self)] = nil
            view?.needsDisplay = true
            return
        }
        Fade.moving[ObjectIdentifier(self)] = self
        guard Fade.timer == nil else { return }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { _ in Fade.tick() }
        RunLoop.main.add(t, forMode: .common)
        Fade.timer = t
    }
    private static func tick() {
        for (id, f) in moving {
            let step: CGFloat = 1 / 7.5
            f.value = f.goal > f.value ? min(f.goal, f.value + step) : max(f.goal, f.value - step)
            f.view?.needsDisplay = true
            if f.value == f.goal || f.view == nil { moving[id] = nil }
        }
        if moving.isEmpty { timer?.invalidate(); timer = nil }
    }
}

/// Рамка выделения: тянется за мышью, файлы под ней загораются на ходу.
final class Marquee: NSView {
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        Theme.accent.withAlphaComponent(0.10).setFill(); p.fill()
        Theme.accent.withAlphaComponent(0.85).setStroke(); p.lineWidth = 1.25; p.stroke()
    }

    /// true — тянули рамку; false — это был обычный щелчок, им займётся сам список.
    static func track(in v: NSView, from e: NSEvent, browser b: Browser, hits: (NSRect) -> IndexSet) -> Bool {
        guard let w = v.window else { return false }
        let start = v.convert(e.locationInWindow, from: nil)
        let adds = !e.modifierFlags.intersection([.command, .shift]).isEmpty
        let base = adds ? b.picked : IndexSet()
        var box: Marquee?
        var place = e.locationInWindow
        NSEvent.startPeriodicEvents(afterDelay: 0.05, withPeriod: 0.03)
        defer { NSEvent.stopPeriodicEvents() }
        while let n = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            if n.type == .leftMouseUp {
                guard let box else { w.postEvent(n, atStart: true); return false }
                NSAnimationContext.runAnimationGroup({ c in c.duration = 0.16; box.animator().alphaValue = 0 }, completionHandler: { box.removeFromSuperview() })
                return true
            }
            if n.type == .leftMouseDragged { place = n.locationInWindow } else if box == nil { continue }
            let clip = v.enclosingScrollView?.contentView
            if box != nil, let clip {
                // У края список едет сам, и тем быстрее, чем дальше увели мышь.
                let p = clip.convert(place, from: nil), top = clip.bounds.minY + (clip.contentInsets.top), bottom = clip.bounds.maxY
                let push = p.y < top ? p.y - top : p.y > bottom ? p.y - bottom : 0
                if push != 0 {
                    let most = max(-clip.contentInsets.top, v.frame.height - clip.bounds.height)
                    let y = min(max(clip.bounds.minY + max(-24, min(24, push * 0.4)), -clip.contentInsets.top), most)
                    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
                    v.enclosingScrollView?.reflectScrolledClipView(clip)
                }
            }
            let now = v.convert(place, from: nil)
            if box == nil {
                guard hypot(now.x - start.x, now.y - start.y) > 3 else { continue }
                let m = Marquee()
                v.addSubview(m)
                box = m
                w.makeFirstResponder(v)
            }
            let r = NSRect(x: min(start.x, now.x), y: min(start.y, now.y), width: abs(now.x - start.x), height: abs(now.y - start.y))
            box!.frame = r.intersection(v.bounds.insetBy(dx: 1, dy: 0))
            box!.needsDisplay = true
            let set = adds ? base.symmetricDifference(hits(r)) : hits(r)
            if set != b.picked { b.picked = set }
        }
        box?.removeFromSuperview()
        return box != nil
    }
}

/// То, что едет за мышью при перетаскивании: значок и имя на плашке.
func dragChip(_ art: NSImage?, thumb: Bool, _ name: String) -> NSImage {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingMiddle
    let s = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: Theme.text, .paragraphStyle: style])
    let w = min(230, ceil(s.size().width)) + 50
    return NSImage(size: NSSize(width: w, height: 34), flipped: false) { r in
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        Theme.surface.setFill(); p.fill()
        Theme.accent.withAlphaComponent(0.7).setStroke(); p.stroke()
        if let art, art.size.width > 0 {
            let k = min(22 / art.size.width, 22 / art.size.height), a = NSSize(width: art.size.width * k, height: art.size.height * k)
            art.draw(in: NSRect(x: 20 - a.width / 2, y: 17 - a.height / 2, width: a.width, height: a.height))
        }
        s.draw(with: NSRect(x: 38, y: 9, width: r.width - 48, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return true
    }
}
