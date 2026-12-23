import AppKit
import QuickLookThumbnailing
import ShmygCore

/// Миниатюры готовит система в своём процессе; окно их не ждёт.
enum Thumbs {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 1500; return c }()

    static func suits(_ e: Entry, path: String, small: Bool) -> Bool {
        guard !e.isDir, e.size > 0 else { return false }
        let k = Kind.of(e)
        if small { return k == .image && !isNetworkPath(path) }
        // С сетевого диска файл читается целиком, поэтому крупное там не трогаем.
        if isNetworkPath(path) { return [.image, .pdf].contains(k) && e.size < 30_000_000 }
        return [.image, .video, .pdf, .sheet, .slides, .text].contains(k)
    }

    /// Возвращает готовую сразу, иначе запрос, который можно отменить.
    static func get(_ e: Entry, path: String, side: CGFloat, done: @escaping (NSImage) -> Void) -> (NSImage?, QLThumbnailGenerator.Request?) {
        let key = "\(Int(side))|\(e.mtime)|\(path)" as NSString
        if let i = cache.object(forKey: key) { return (i, nil) }
        let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { t, _ in
            guard let i = t?.nsImage else { return }
            onMain { cache.setObject(i, forKey: key); done(i) }
        }
        return (nil, r)
    }
}

/// Картинка вписана целиком, со скруглением и тонкой рамкой у миниатюр.
final class ArtView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var isThumb = false { didSet { needsDisplay = true } }
    var isFaded = false { didSet { alphaValue = isFaded ? 0.5 : 1 } }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ r: NSRect) {
        guard let i = image, i.size.width > 0, i.size.height > 0 else { return }
        NSGraphicsContext.current?.imageInterpolation = .high
        let k = min(bounds.width / i.size.width, bounds.height / i.size.height)
        let w = i.size.width * k, h = i.size.height * k
        let f = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        guard isThumb else { i.draw(in: f); return }
        let radius = min(6, bounds.height * 0.12)
        let p = NSBezierPath(roundedRect: f, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        i.draw(in: f)
        NSGraphicsContext.restoreGraphicsState()
        Theme.line.setStroke(); p.lineWidth = 1; p.stroke()
    }
}
