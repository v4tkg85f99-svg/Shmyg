import AppKit
import ShmygCore

/// Ход долгого дела поверх списка: что делаю, сколько процентов, сколько осталось ждать, и «Остановить».
/// Появляется, только если дело не закончилось сразу.
final class JobCard: NSView {
    private let title = NSTextField(labelWithString: ""), sub = NSTextField(labelWithString: "")
    let bar = RunBar()
    let halt: FlatButton
    private var turn = 0
    var stop: () -> Void = {}
    static let size = NSSize(width: 460, height: 84)

    init() {
        halt = FlatButton("stop.fill", tr("Остановить", "Stop"), tr("Прервать. Что уже сделано, останется сделанным", "Interrupt. What is already done stays done"), caption: tr("Остановить", "Stop"), target: nil, action: #selector(press))
        super.init(frame: .zero)
        isHidden = true
        halt.target = self
        halt.symbolSize = 10
        halt.tint = Kind.pdf.color
        title.font = .systemFont(ofSize: 14, weight: .semibold); title.textColor = Theme.text; title.lineBreakMode = .byTruncatingMiddle
        sub.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); sub.textColor = Theme.dim; sub.lineBreakMode = .byTruncatingMiddle
        for v in [title, sub] { v.setContentCompressionResistancePriority(.init(200), for: .horizontal) }
        for v in [title, sub, bar, halt] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        let width = widthAnchor.constraint(equalToConstant: JobCard.size.width); width.priority = .init(700)
        NSLayoutConstraint.activate([width, heightAnchor.constraint(equalToConstant: JobCard.size.height),
                                     title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), title.topAnchor.constraint(equalTo: topAnchor, constant: 13), title.trailingAnchor.constraint(lessThanOrEqualTo: halt.leadingAnchor, constant: -12),
                                     sub.leadingAnchor.constraint(equalTo: title.leadingAnchor), sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3), sub.trailingAnchor.constraint(lessThanOrEqualTo: halt.leadingAnchor, constant: -12),
                                     halt.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), halt.topAnchor.constraint(equalTo: topAnchor, constant: 14),
                                     bar.leadingAnchor.constraint(equalTo: title.leadingAnchor), bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18), bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14), bar.heightAnchor.constraint(equalToConstant: 8)])
        shadow = NSShadow()
        shadow?.shadowColor = .black.withAlphaComponent(0.35); shadow?.shadowBlurRadius = 18; shadow?.shadowOffset = NSSize(width: 0, height: -4)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ r: NSRect) {
        fillRound(bounds, 12, Theme.surface)
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        Theme.accent.withAlphaComponent(0.45).setStroke(); p.stroke()
    }
    // Щелчок по карточке не проваливается в список под ней.
    override func mouseDown(with e: NSEvent) {}

    /// Начать показ через мгновение: быстрое дело успеет кончиться, и ничего не мелькнёт.
    func begin(_ text: String, stop: @escaping () -> Void) {
        turn += 1
        let t = turn
        self.stop = stop
        title.stringValue = text; sub.stringValue = tr("Начинаю…", "Starting…")
        bar.done = nil
        halt.isEnabled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in if let self, self.turn == t { self.isHidden = false; self.bar.run(true) } }
    }
    /// done — доля от 0 до 1; nil — сколько всего, ещё неизвестно.
    func show(_ text: String, _ detail: String, done: Double?) {
        title.stringValue = done.map { text + " · \(Int($0 * 100))%" } ?? text
        if halt.isEnabled { sub.stringValue = detail }
        bar.done = done
    }
    func end() { turn += 1; isHidden = true; bar.run(false) }
    @objc private func press() { halt.isEnabled = false; sub.stringValue = tr("Останавливаю…", "Stopping…"); stop() }
    var words: String { title.stringValue + " | " + sub.stringValue }
}

/// Полоса хода: залитое сделано, по остальному бежит блик. Назад не едет.
final class RunBar: NSView {
    var done: Double? { didSet { if let d = done { goal = max(oldValue == nil ? 0 : goal, CGFloat(min(1, d))) } else { goal = 0; now = 0 }; needsDisplay = true } }
    private var goal: CGFloat = 0, now: CGFloat = 0, phase: CGFloat = 0, clock: Timer?
    func run(_ on: Bool) {
        clock?.invalidate(); clock = nil
        guard on else { return }
        let c = Timer(timeInterval: 1 / 40, repeats: true) { [weak self] t in
            guard let self, self.window != nil else { t.invalidate(); return }
            self.now += (self.goal - self.now) * 0.2
            self.phase += 0.014; if self.phase > 1.3 { self.phase = -0.3 }
            self.needsDisplay = true
        }
        RunLoop.main.add(c, forMode: .common)
        clock = c
    }
    override func draw(_ r: NSRect) {
        fillRound(bounds, bounds.height / 2, Theme.press)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).addClip()
        let clear = Theme.accent.faded(0)
        NSGradient(colors: [clear, Theme.accent.faded(0.55), clear])?.draw(in: NSRect(x: bounds.width * phase - 80, y: 0, width: 160, height: bounds.height), angle: 0)
        if now > 0 { Theme.accent.setFill(); NSRect(x: 0, y: 0, width: bounds.width * now, height: bounds.height).fill() }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// «осталось около 3 мин» по тому, сколько уже сделано.
func remaining(since began: Date, _ done: Double) -> String {
    let t = Date().timeIntervalSince(began)
    guard t > 2, done > 0.02 else { return "" }
    let s = t * (1 - done) / done
    if s < 10 { return tr("ещё несколько секунд", "a few seconds left") }
    if s < 60 { return tr("осталось около \(Int(s / 10) * 10) с", "about \(Int(s / 10) * 10) s left") }
    return s < 3600 ? tr("осталось около \(Int(s / 60) + 1) мин", "about \(Int(s / 60) + 1) min left") : tr("осталось около \(Int(s / 3600)) ч \(Int(s / 60) % 60) мин", "about \(Int(s / 3600)) h \(Int(s / 60) % 60) min left")
}

/// Последние удаления: сколько файлов, каким путём и на что ушло время. Имён файлов здесь нет.
enum Journal {
    static let file = NSHomeDirectory() + "/Library/Caches/local.shmyg.app/deletions.log"
    static func write(_ lines: [String]) {
        guard !quiet, !lines.isEmpty else { return }
        let old = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false).suffix(300)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? (old.joined(separator: "\n") + "\n" + f.string(from: Date()) + "\n  " + lines.joined(separator: "\n  ")).write(toFile: file, atomically: true, encoding: .utf8)
    }
}
