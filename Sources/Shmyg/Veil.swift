import AppKit
import CoreImage

/// Пелена поверх окна: всё под ней размыто и не нажимается, пока карточку не закроют.
/// Это не отдельное окно, поэтому отстать, уехать или уйти в фон она не может.
final class Veil: NSView {
    let card: NSView
    var closed: () -> Void = {}
    private let shade = Panel(Theme.pair(Theme.hex(0xDCE4EA, 0.28), Theme.hex(0x080B0E, 0.24)))
    private let blur = NSImageView(), holder = NSView()
    private var under = [(view: NSView, wasHidden: Bool)](), later: DispatchWorkItem?
    /// Обычный минимум окна, пока действует наш.
    private var floor: NSSize?
    /// Меньше этого карточка не читается: окну теснее придётся подрасти, и ужать его, пока она открыта, нельзя.
    private let least: NSSize

    init(_ card: NSView, least: NSSize, most: NSSize) {
        self.card = card
        self.least = least
        super.init(frame: .zero)
        wantsLayer = true
        blur.imageScaling = .scaleAxesIndependently
        blur.setContentHuggingPriority(.init(1), for: .horizontal); blur.setContentHuggingPriority(.init(1), for: .vertical)
        blur.setContentCompressionResistancePriority(.init(1), for: .horizontal); blur.setContentCompressionResistancePriority(.init(1), for: .vertical)
        holder.wantsLayer = true
        holder.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.45); s.shadowBlurRadius = 34; s.shadowOffset = NSSize(width: 0, height: -12); return s }()
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.masksToBounds = true
        for (p, v) in [(self, blur), (self, shade), (self, holder), (holder, card)] as [(NSView, NSView)] { v.translatesAutoresizingMaskIntoConstraints = false; p.addSubview(v) }
        var c = [NSLayoutConstraint]()
        for (p, v) in [(self, blur), (self, shade), (holder, card)] as [(NSView, NSView)] {
            c += [v.topAnchor.constraint(equalTo: p.topAnchor), v.bottomAnchor.constraint(equalTo: p.bottomAnchor), v.leadingAnchor.constraint(equalTo: p.leadingAnchor), v.trailingAnchor.constraint(equalTo: p.trailingAnchor)]
        }
        // Сверху оставлен край с кнопками окна: за него окно по-прежнему можно таскать.
        let wide = holder.widthAnchor.constraint(equalTo: widthAnchor, constant: -56), tall = holder.heightAnchor.constraint(equalTo: heightAnchor, constant: -84)
        // Слабее, чем желание окна сохранить свой размер (500): карточка тянется до краёв, сколько может, но окно к себе не стягивает.
        wide.priority = .init(480); tall.priority = .init(480)
        c += [holder.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -56), holder.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -84)]
        c += [holder.centerXAnchor.constraint(equalTo: centerXAnchor), holder.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 14), wide, tall,
              holder.widthAnchor.constraint(lessThanOrEqualToConstant: most.width), holder.heightAnchor.constraint(lessThanOrEqualToConstant: most.height)]
        NSLayoutConstraint.activate(c)
    }
    required init?(coder: NSCoder) { fatalError() }

    func cover(_ root: NSView, focus: NSView) {
        under = root.subviews.map { ($0, $0.isHidden) }
        if let w = root.window { stretch(w) }
        root.layoutSubtreeIfNeeded()
        blur.image = picture(root)
        // Настоящие кнопки и списки прячем: до них не добраться ни мышью, ни клавишей Tab, ни с голоса.
        under.forEach { $0.view.isHidden = true }
        translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(self)
        NSLayoutConstraint.activate([topAnchor.constraint(equalTo: root.topAnchor), bottomAnchor.constraint(equalTo: root.bottomAnchor), leadingAnchor.constraint(equalTo: root.leadingAnchor), trailingAnchor.constraint(equalTo: root.trailingAnchor)])
        root.layoutSubtreeIfNeeded()
        window?.layoutIfNeeded()
        window?.makeFirstResponder(focus)
        guard !quiet, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { a in a.duration = 0.18; animator().alphaValue = 1 }
        let grow = CABasicAnimation(keyPath: "transform")
        let f = holder.bounds
        grow.fromValue = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(f.width / 2, f.height / 2, 0), 0.97, 0.97, 1), -f.width / 2, -f.height / 2, 0)
        grow.duration = 0.2
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        holder.layer?.add(grow, forKey: "grow")
    }
    private func stretch(_ w: NSWindow) {
        floor = w.minSize
        // На маленьком экране больше экрана не просим.
        let room = quiet ? NSRect(x: w.frame.minX, y: -4000, width: 9000, height: 9000) : (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
        let need = NSSize(width: min(least.width + 56, room.width), height: min(least.height + 84, room.height))
        w.minSize = NSSize(width: max(w.minSize.width, need.width), height: max(w.minSize.height, need.height))
        let size = NSSize(width: max(w.frame.width, need.width), height: max(w.frame.height, need.height))
        guard size != w.frame.size, !w.styleMask.contains(.fullScreen) else { return }
        // Растём от верхнего левого угла и не вылезаем за экран.
        var f = NSRect(x: w.frame.minX, y: w.frame.maxY - size.height, width: size.width, height: size.height)
        if f.maxX > room.maxX { f.origin.x = max(room.minX, room.maxX - f.width) }
        if f.minY < room.minY { f.origin.y = min(room.minY, room.maxY - f.height) }
        w.setFrame(f, display: true, animate: !quiet && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    func lift() {
        later?.cancel()
        under.forEach { $0.view.isHidden = $0.wasHidden }
        under = []
        let w = window
        removeFromSuperview()
        // Размер оставляем, каким стал: окно, которое само прыгает туда-сюда, раздражает. Возвращаем только право его ужать.
        if let w, let floor { w.minSize = floor }
        closed()
    }

    /// Размытый снимок того, что под пеленой.
    private func picture(_ root: NSView) -> NSImage? {
        guard root.bounds.width > 10, root.bounds.height > 10, let whole = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(root.bounds.width), pixelsHigh: Int(root.bounds.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: whole)
        root.effectiveAppearance.performAsCurrentDrawingAppearance { Theme.surface.setFill(); NSRect(origin: .zero, size: root.bounds.size).fill() }
        for (v, hidden) in under where !hidden {
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: r)
            r.draw(in: v.frame)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = CIImage(bitmapImageRep: whole) else { return nil }
        let soft = image.clampedToExtent().applyingGaussianBlur(sigma: 11).cropped(to: image.extent)
        guard let cg = CIContext(options: nil).createCGImage(soft, from: image.extent) else { return nil }
        return NSImage(cgImage: cg, size: root.bounds.size)
    }
    /// Окно растянули — снимок устарел: берём новый, когда рука остановится.
    override func setFrameSize(_ s: NSSize) {
        let old = frame.size
        super.setFrameSize(s)
        guard !under.isEmpty, old.width > 0, old != s else { return }
        later?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.retake() }
        later = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); if !under.isEmpty { retake() } }
    private func retake() {
        guard let root = superview else { return }
        under.forEach { $0.view.isHidden = $0.wasHidden }
        isHidden = true
        root.layoutSubtreeIfNeeded()
        blur.image = picture(root)
        isHidden = false
        under.forEach { $0.view.isHidden = true }
    }

    // Щелчки мимо карточки никуда не проваливаются.
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func rightMouseDown(with e: NSEvent) {}
    override func otherMouseDown(with e: NSEvent) {}
    override func scrollWheel(with e: NSEvent) {}
}
