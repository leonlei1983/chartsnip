// 貼圖：釘在最上層的圖片。拖曳移動、滾輪縮放、⌥ 滾輪調透明度、雙擊關閉、右鍵選單。
import AppKit

final class Pin: NSPanel {
    static var all: [Pin] = []
    static var hidden = false
    let doc: Document
    private let base: CGSize
    private(set) var factor: CGFloat = 1

    static func show(_ d: Document, at f: CGRect? = nil) {
        guard let i = Renderer(doc: d).flatten() else { return }
        if hidden { toggleAll() }
        let p = Pin(d, i, f); all.append(p); p.orderFrontRegardless()
    }
    static func toggleAll() { hidden.toggle(); all.forEach { if hidden { $0.orderOut(nil) } else { $0.orderFrontRegardless() } } }
    static func closeAll() { all.forEach { $0.orderOut(nil) }; all = []; hidden = false }

    init(_ d: Document, _ i: CGImage, _ f: CGRect?) {
        doc = d; base = CGSize(width: d.size.width / d.scale, height: d.size.height / d.scale)
        let scr = (NSScreen.screens.first { $0.frame.intersects(f ?? .null) } ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bw = base.width, k = f.map { $0.width / bw } ?? min(1, scr.width * 0.8 / base.width, scr.height * 0.8 / base.height)     // 從標註視窗釘住時大小位置不變
        let s = CGSize(width: base.width * k, height: base.height * k)
        let o = f.map { CGPoint(x: $0.midX - s.width / 2, y: $0.maxY - s.height) } ?? CGPoint(x: scr.midX - s.width / 2, y: scr.midY - s.height / 2)
        super.init(contentRect: CGRect(origin: o, size: s), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        factor = k
        level = .floating; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hasShadow = true; backgroundColor = .black
        let v = PinView(); v.wantsLayer = true; v.layer?.contents = i; v.layer?.contentsGravity = .resize
        v.layer?.borderWidth = 1; v.layer?.borderColor = NSColor.line.withAlphaComponent(0.7).cgColor
        contentView = v
    }
    override var canBecomeKey: Bool { false }
    func scroll(_ e: NSEvent) {
        let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 200 : e.scrollingDeltaY / 20
        if e.modifierFlags.contains(.option) { alphaValue = max(0.2, min(1, alphaValue + d)); return }
        resize(to: factor * (1 + max(-0.3, min(0.3, d))), around: e.locationInWindow)
    }
    func resize(to k: CGFloat, around p: CGPoint) {
        let lo = min(1, max(0.1, 40 / min(base.width, base.height))), n = max(lo, min(5, k)), r = n / factor
        factor = n
        setFrame(CGRect(x: frame.minX + p.x * (1 - r), y: frame.minY + p.y * (1 - r), width: base.width * n, height: base.height * n), display: true)
    }
    func remove() { orderOut(nil); Pin.all.removeAll { $0 === self } }
    func menu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, _ tag: Int = 0) { let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; i.tag = tag; m.addItem(i) }
        add("繼續編輯", #selector(editDoc)); add("複製", #selector(copyDoc)); add("存檔…", #selector(saveDoc)); m.addItem(.separator())
        for t in [100, 70, 40] { add("透明度 \(t)%", #selector(setOpacity(_:)), t) }
        add("原始大小", #selector(reset)); m.addItem(.separator()); add("關閉", #selector(closeDoc))
        return m
    }
    @objc func editDoc() { let f = frame; remove(); Editor.show(doc, near: f) }
    @objc func copyDoc() { _ = copyToPasteboard(doc) }
    @objc func saveDoc() { exportPNG(doc, over: nil) { _ in } }
    @objc func setOpacity(_ i: NSMenuItem) { alphaValue = CGFloat(i.tag) / 100 }
    @objc func reset() { resize(to: 1, around: CGPoint(x: frame.width / 2, y: frame.height / 2)) }
    @objc func closeDoc() { remove() }
}
final class PinView: NSView {
    private var pin: Pin? { window as? Pin }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { pin?.remove() } else { window?.performDrag(with: e) } }
    override func scrollWheel(with e: NSEvent) { pin?.scroll(e) }
    override func menu(for e: NSEvent) -> NSMenu? { pin?.menu() }
}
