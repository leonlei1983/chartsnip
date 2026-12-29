// 標註視窗：無框，圖在上、工具列在下；另有存檔、複製與辨識結果視窗。
import AppKit
import UniformTypeIdentifiers

final class Editor: NSWindowController, NSWindowDelegate {
    static var open: [Editor] = []
    let doc: Document, canvas: Canvas
    private let bar = BarView()
    private var tools: [Kind: NSButton] = [:]
    private let status = NSTextField(labelWithString: "")
    private var bUndo: NSButton!, bRedo: NSButton!, bDelete: NSButton!
    private var bUp: NSButton!, bDown: NSButton!, bMirror: NSButton!, bTimes: NSPopUpButton!, adamRow: NSStackView!
    private var adamGap: NSLayoutConstraint!        // 翻亞當選項出現時才讓提示文字縮短
    private var picks: [(x: CGFloat, y: Double, v: Double)]?
    private var notice: String?
    private var bTop: NSButton!
    private var swatches: [(hex: Int, b: NSButton, off: NSImage, on: NSImage)] = [], bWidth: NSPopUpButton!, bDash: NSPopUpButton!, styleRow: NSStackView!
    private static var onTop: Bool {
        get { UserDefaults.standard.object(forKey: "onTop") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onTop") }
    }

    static func show(_ d: Document, near r: CGRect? = nil) {
        if let e = open.first(where: { $0.doc.id == d.id }) { NSApp.activate(ignoringOtherApps: true); e.window?.makeKeyAndOrderFront(nil); return }
        let e = Editor(d, near: r); open.append(e)
        NSApp.activate(ignoringOtherApps: true); e.window?.makeKeyAndOrderFront(nil)
    }
    init(_ d: Document, near: CGRect?) {
        doc = d; canvas = Canvas(doc: d)
        let w = EditorWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "標註"; w.delegate = self; w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true
        w.collectionBehavior = [.fullScreenAuxiliary]       // 看盤軟體全螢幕時也能疊在上面
        build(near); applyTop(); w.makeFirstResponder(canvas)
        canvas.onZoom = { [weak self] d in self?.zoom(by: d) }
        canvas.onState = { [weak self] in self?.refresh() }
        doc.onChange = { [weak self] in self?.canvas.needsDisplay = true; self?.refresh() }
        if doc.axes.isEmpty { readAxis() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ t: String, _ a: Selector, toggle: Bool = false) -> NSButton {
        let b = NSButton(title: t, target: self, action: a)
        b.bezelStyle = .rounded
        if toggle { b.setButtonType(.pushOnPushOff) }
        b.refusesFirstResponder = true
        return b
    }
    private func key(_ b: NSButton, _ k: String, _ m: NSEvent.ModifierFlags = .command) -> NSButton { b.keyEquivalent = k; b.keyEquivalentModifierMask = m; return b }
    private func row(_ v: [NSView]) -> NSStackView { let s = NSStackView(views: v); s.spacing = 5; s.orientation = .horizontal; return s }
    private func gap() -> NSView { let v = NSView(); v.widthAnchor.constraint(equalToConstant: 8).isActive = true; return v }

    private func popup(_ items: [(String, Style)], _ tip: String) -> NSPopUpButton {
        let p = NSPopUpButton(); p.refusesFirstResponder = true; p.toolTip = tip; p.target = self; p.action = #selector(lineChanged(_:))
        for (t, st) in items {
            p.addItem(withTitle: t)
            let i = NSImage(size: NSSize(width: 44, height: 12), flipped: false) { r in
                let l = NSBezierPath(); l.move(to: CGPoint(x: 4, y: r.midY)); l.line(to: CGPoint(x: r.maxX - 4, y: r.midY))
                st.apply(l, 1); NSColor.black.setStroke(); l.stroke(); return true
            }
            i.isTemplate = true; p.lastItem?.image = i         // 樣板圖：反白、停用時由系統換色
        }
        return p
    }
    private static func swatch(_ hex: Int, on: Bool) -> NSImage {
        NSImage(size: NSSize(width: 24, height: 24), flipped: false) { r in
            NSColor(hex: hex).setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 5, dy: 5)).fill()
            let o = NSBezierPath(ovalIn: r.insetBy(dx: on ? 2 : 5, dy: on ? 2 : 5)); o.lineWidth = on ? 2 : 1
            (on ? NSColor.white : NSColor(white: 1, alpha: 0.35)).setStroke(); o.stroke(); return true
        }
    }

    private func build(_ near: CGRect?) {
        var r1: [NSView] = []
        for k in Kind.allCases {
            let b = button(k.title, #selector(pickTool(_:)), toggle: true)
            b.identifier = NSUserInterfaceItemIdentifier(k.rawValue); tools[k] = b
            if k == .rect { r1.append(gap()) }
            r1.append(b)
        }
        // 顏色與線條：改選取的圖形，沒有選取就改目前工具
        for c in Style.colors {
            let b = button(c.name, #selector(pickColor(_:)))
            b.isBordered = false; b.imagePosition = .imageOnly; b.toolTip = c.name; b.tag = c.hex
            b.widthAnchor.constraint(equalToConstant: 24).isActive = true; b.heightAnchor.constraint(equalToConstant: 24).isActive = true
            swatches.append((c.hex, b, Editor.swatch(c.hex, on: false), Editor.swatch(c.hex, on: true)))
        }
        bWidth = popup(Style.widths.map { (String(format: "%g", $0), Style(color: 0xFFFFFF, width: $0)) }, "粗細")
        bDash = popup(Dash.allCases.map { ($0.title, Style(color: 0xFFFFFF, width: 2, dash: $0)) }, "線條樣式")
        styleRow = row([NSTextField(labelWithString: "顏色")] + swatches.map { $0.b } + [gap(), NSTextField(labelWithString: "粗細"), bWidth, gap(), NSTextField(labelWithString: "樣式"), bDash])
        bUndo = key(button("復原", #selector(undo)), "z")
        bRedo = key(button("重做", #selector(redo)), "z", [.command, .shift])
        bDelete = button("刪除", #selector(remove))
        bTop = button("置頂", #selector(toggleTop), toggle: true); bTop.toolTip = "視窗保持在其他程式上面"
        let r2: [NSView] = [bUndo, bRedo, bDelete, gap(), button("重讀刻度", #selector(reread)), button("手動校正", #selector(calibrate)), gap(),
                            button("辨識文字", #selector(ocr)), bTop, button("釘住", #selector(pin)),
                            key(button("複製", #selector(copyImage)), "c"), key(button("存檔", #selector(saveImage)), "s"), key(button("關閉", #selector(closeEditor)), "w")]
        bUp = button("往上翻", #selector(adamChanged), toggle: true); bDown = button("往下翻", #selector(adamChanged), toggle: true)
        bMirror = button("走勢一起翻", #selector(adamChanged), toggle: true)
        bTimes = NSPopUpButton(); bTimes.addItems(withTitles: ["1 倍", "2 倍", "3 倍"]); bTimes.target = self; bTimes.action = #selector(adamChanged)
        adamRow = row([NSTextField(labelWithString: "翻亞當："), bUp, bDown, bTimes, bMirror])
        status.textColor = .secondaryLabelColor; status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 翻亞當選項與狀態放同一列高度，選取時畫布不會跳動
        let last = NSView()
        for v in [adamRow, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false; last.addSubview(v)
            v.centerYAnchor.constraint(equalTo: last.centerYAnchor).isActive = true
        }
        last.heightAnchor.constraint(equalToConstant: 26).isActive = true
        status.leadingAnchor.constraint(equalTo: last.leadingAnchor).isActive = true
        status.trailingAnchor.constraint(lessThanOrEqualTo: last.trailingAnchor).isActive = true
        adamGap = adamRow.leadingAnchor.constraint(greaterThanOrEqualTo: status.trailingAnchor, constant: 12)
        adamRow.trailingAnchor.constraint(equalTo: last.trailingAnchor).isActive = true

        let rows = NSStackView(views: [row(r1), styleRow, row(r2), last])
        rows.orientation = .vertical; rows.alignment = .leading; rows.spacing = 7
        rows.edgeInsets = NSEdgeInsets(top: 9, left: 12, bottom: 7, right: 12)
        last.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -24).isActive = true
        rows.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: bar.topAnchor), rows.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
        ])
        bar.toolTip = "拖曳空白處可移動"
        bar.setFrameSize(CGSize(width: max(720, r1.reduce(24) { $0 + $1.fittingSize.width + 5 }, r2.reduce(24) { $0 + $1.fittingSize.width + 5 }), height: rows.fittingSize.height))
        canvas.wantsLayer = true; canvas.layer?.borderWidth = 1; canvas.layer?.borderColor = NSColor.line.withAlphaComponent(0.7).cgColor
        let root = NSView(); root.addSubview(canvas); root.addSubview(bar)
        window?.contentView = root
        let scr = Editor.screen(near), img = imageSize
        var k = near.map { $0.width / img.width } ?? 1
        if abs(k - 1) < 0.02 { k = 1 }
        k = min(k, maxZoom(scr))
        let z = CGSize(width: img.width * k, height: img.height * k)
        let mid = CGPoint(x: scr.midX - z.width / 2, y: scr.midY - (z.height - bar.frame.height) / 2)
        place(CGRect(origin: near.map { CGPoint(x: $0.minX, y: $0.maxY - z.height) } ?? mid, size: z))
    }

    // ---- 版面：圖在上、工具列在下，中間透明。兩塊同一個視窗，一起移動 ----
    private static let gapY: CGFloat = 8
    private var imageSize: CGSize { CGSize(width: doc.size.width / doc.scale, height: doc.size.height / doc.scale) }
    /// 圖在螢幕上的位置。
    var imageFrame: CGRect { window.map { canvas.frame.offsetBy(dx: $0.frame.minX, dy: $0.frame.minY) } ?? .zero }
    private static func screen(_ r: CGRect?) -> CGRect {
        let mid = r.map { CGPoint(x: $0.midX, y: $0.midY) }
        return (NSScreen.screens.first { s in mid.map { s.frame.contains($0) } ?? false } ?? NSScreen.screens.first { $0.frame.intersects(r ?? .null) } ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
    /// 最多放大到工具列還放得進螢幕。
    private func maxZoom(_ scr: CGRect) -> CGFloat { min(5, scr.width / imageSize.width, (scr.height - bar.frame.height - Editor.gapY) / imageSize.height) }
    private func place(_ want: CGRect) {
        let scr = Editor.screen(want), b = bar.frame.size, under = b.height + Editor.gapY
        var r = want
        r.origin.x = max(scr.minX, min(r.minX, scr.maxX - r.width)); r.origin.y = min(max(r.minY, scr.minY + under), scr.maxY - r.height)
        let bx = max(scr.minX, min(r.minX, scr.maxX - b.width)), x = min(r.minX, bx)
        window?.setFrame(CGRect(x: x, y: r.minY - under, width: max(r.maxX, bx + b.width) - x, height: r.height + under), display: false)
        canvas.frame = CGRect(x: r.minX - x, y: under, width: r.width, height: r.height); bar.setFrameOrigin(CGPoint(x: bx - x, y: 0))
        canvas.needsDisplay = true; window?.displayIfNeeded(); window?.invalidateShadow()
    }
    /// 滾輪縮放，左上角不動。
    func zoom(by d: CGFloat) {
        let f = imageFrame, img = imageSize, top = maxZoom(Editor.screen(f)), low = min(top, 1, 80 / min(img.width, img.height))
        let k = max(low, min(top, f.width / img.width * (1 + d))), z = CGSize(width: img.width * k, height: img.height * k)
        place(CGRect(x: f.minX, y: f.maxY - z.height, width: z.width, height: z.height))
    }

    func refresh() {
        for (k, b) in tools { let on = k == canvas.tool; b.state = on ? .on : .off; b.bezelColor = on ? .controlAccentColor : nil }
        bUndo.isEnabled = doc.canUndo; bRedo.isEnabled = doc.canRedo; bDelete.isEnabled = canvas.selected != nil
        let k = canvas.styleKind, st = canvas.style
        for (hex, b, off, on) in swatches {          // 不看 b.state：點擊時系統會自己改它
            let want = k.hasColor && hex == st.color ? on : off
            if b.image !== want { b.image = want }
            b.isEnabled = k.hasColor
        }
        bWidth.isEnabled = k.hasLine; bDash.isEnabled = k.hasLine
        bWidth.selectItem(at: Style.widths.firstIndex(of: st.width) ?? 2); bDash.selectItem(at: Dash.allCases.firstIndex(of: st.dash) ?? 0)
        styleRow.toolTip = k.hasColor ? nil : "先選一個畫線工具，或點選圖上的線"
        let s = doc.shapes.first { $0.id == canvas.selected && $0.kind == .adam }
        adamRow.isHidden = s == nil; adamGap.isActive = s != nil
        if let s { bUp.state = s.up ? .on : .off; bDown.state = s.down ? .on : .off; bMirror.state = s.mirror ? .on : .off; bTimes.selectItem(at: s.times - 1) }
        if let n = notice { status.stringValue = n }
        else if canvas.poly != nil { status.stringValue = "點下一個轉折，按右鍵結束（⌫ 退一點、Esc 取消）" }
        else if canvas.tool == .arrow, canvas.selected == nil { status.stringValue = "箭頭：逐點點擊畫波浪，按右鍵結束；直接拖曳則畫單一箭頭" }
        else if doc.axes.count > 1 {
            status.stringValue = "已讀到 \(doc.axes.count) 個圖的刻度，各自計價" + (gapText(doc.shapes, doc.axes).map { "　　" + $0 } ?? "")
        }
        else if let a = doc.axes.first {
            let src = a.count == 2 ? "已手動校正" : "已讀到 \(a.count) 個刻度"
            status.stringValue = "\(src)：\(formatPrice(a.low))～\(formatPrice(a.high))\(a.log ? "（對數）" : "")" + (gapText(doc.shapes, doc.axes).map { "　　" + $0 } ?? "")
        } else { status.stringValue = "沒有讀到價格刻度。要顯示價格，請按「手動校正」點兩個已知價位" }
        status.toolTip = status.stringValue
    }
    private func say(_ t: String, seconds: Double = 2.5) {
        notice = t; refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if self?.notice == t { self?.notice = nil; self?.refresh() } }
    }
    private func readAxis() {
        notice = "正在讀取價格刻度…"
        let img = doc.image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let a = Reader.axes(img)
            DispatchQueue.main.async {
                guard let self = self, self.picks == nil else { return }
                self.notice = nil; self.doc.axes = a; self.canvas.needsDisplay = true; self.refresh()
            }
        }
    }

    @objc private func pickTool(_ b: NSButton) { if let k = b.identifier.flatMap({ Kind(rawValue: $0.rawValue) }) { canvas.tool = k } }
    @objc private func pickColor(_ b: NSButton) { canvas.setStyle { $0.color = b.tag }; refresh() }
    @objc private func lineChanged(_ p: NSPopUpButton) {
        let i = p.indexOfSelectedItem
        canvas.setStyle { if p === bWidth { $0.width = Style.widths[i] } else { $0.dash = Dash.allCases[i] } }
    }
    @objc private func undo() { canvas.commitText(); canvas.selected = nil; doc.undo() }
    @objc private func redo() { canvas.commitText(); canvas.selected = nil; doc.redo() }
    @objc private func remove() { canvas.deleteSelected() }
    @objc private func adamChanged() {
        if bUp.state == .off && bDown.state == .off { say("至少要選一個方向"); return }
        let (up, down, mirror, n) = (bUp.state == .on, bDown.state == .on, bMirror.state == .on, bTimes.indexOfSelectedItem + 1)
        canvas.edit { $0.up = up; $0.down = down; $0.mirror = mirror; $0.times = n }
    }
    @objc private func toggleTop() { Editor.onTop = bTop.state == .on; applyTop(); Editor.open.forEach { $0.applyTop() } }
    private func applyTop() { bTop.state = Editor.onTop ? .on : .off; window?.level = Editor.onTop ? .floating : .normal }
    @objc private func reread() { canvas.commitText(cancel: true); stopPicking(); readAxis(); refresh() }
    private func stopPicking() { picks = nil; canvas.onPick = nil; notice = nil }
    @objc private func calibrate() {
        canvas.commitText(cancel: true)
        if picks != nil { stopPicking(); refresh(); return }
        picks = []; notice = "校正：在圖上點第 1 個已知價位（再按一次「手動校正」取消）"; refresh()
        canvas.onPick = { [weak self] p in
            guard let self else { return false }
            self.canvas.askText(at: p, placeholder: "這個位置的價格") { [weak self] t in self?.picked(p, t) }
            return true
        }
    }
    private func picked(_ p: CGPoint, _ t: String) {
        guard picks != nil else { return }
        guard let v = parsePrice(t), v > 0 else { notice = "請輸入數字，例如 608.5。再點一次位置"; refresh(); return }
        picks?.append((p.x, Double(p.y), v))
        guard let k = picks, k.count == 2 else { notice = "校正：再點第 2 個價位，離第 1 個遠一點比較準"; refresh(); return }
        let old = doc.axis(at: k[0].x)
        stopPicking()
        if old != doc.axis(at: k[1].x) { say("校正失敗：兩個點要在同一個圖裡，請重來", seconds: 4) }
        else if var a = PriceAxis((k[0].y, k[0].v), (k[1].y, k[1].v), log: old?.log ?? false) {
            a.x0 = old?.x0; a.x1 = old?.x1
            if let i = doc.axes.firstIndex(where: { $0 == old }) { doc.axes[i] = a } else { doc.axes = [a] }
            canvas.needsDisplay = true; refresh() }
        else { say("校正失敗：上面的價格要比下面高，請重來", seconds: 4) }
    }
    @objc private func ocr() {
        say("辨識中…", seconds: 30)
        let img = doc.image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t = Reader.text(img)
            DispatchQueue.main.async { self?.notice = nil; self?.refresh(); TextPanel.show(t) }
        }
    }
    @objc private func pin() { canvas.commitText(); Store.save(doc); Pin.show(doc, at: imageFrame); window?.close() }
    @objc private func closeEditor() { window?.close() }
    @objc private func copyImage() { canvas.commitText(); Store.save(doc); say(copyToPasteboard(doc) ? "已複製" : "複製失敗") }
    @objc private func saveImage() { canvas.commitText(); Store.save(doc); exportPNG(doc, over: window) { [weak self] t in self?.say(t) } }

    func windowWillClose(_ n: Notification) {
        canvas.commitText()
        if !doc.shapes.isEmpty { Store.save(doc) }
        doc.onChange = nil
        Editor.open.removeAll { $0 === self }
    }
}

/// 無框視窗預設不能打字，要自己打開。
final class EditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
/// 工具列底板：圓角深色，拖曳空白處移動整個視窗。
final class BarView: NSView {
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor(white: 0.15, alpha: 1).setFill(); p.fill(); NSColor(white: 1, alpha: 0.14).setStroke(); p.stroke()
    }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p).map { $0 is NSButton ? $0 : self } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
}

func copyToPasteboard(_ d: Document) -> Bool {
    guard let i = Renderer(doc: d).flatten(), let p = pngData(i, scale: d.scale) else { return false }
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setData(p, forType: .png)
}
func exportPNG(_ d: Document, over w: NSWindow?, done: @escaping (String) -> Void) {
    let s = NSSavePanel(); s.allowedContentTypes = [.png]; s.nameFieldStringValue = "截圖 \(d.id.prefix(15)).png"
    let finish: (NSApplication.ModalResponse) -> Void = { r in
        guard r == .OK, let u = s.url else { return }
        guard let i = Renderer(doc: d).flatten(), let p = pngData(i, scale: d.scale) else { done("存檔失敗"); return }
        do { try p.write(to: u); done("已存檔") } catch { done("存檔失敗：\(error.localizedDescription)") }
    }
    if let w { s.beginSheetModal(for: w, completionHandler: finish) } else { NSApp.activate(ignoringOtherApps: true); s.begin(completionHandler: finish) }
}

/// 辨識結果視窗。
final class TextPanel: NSObject {
    static var shared: TextPanel?
    private let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let tv = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 260))
    static func show(_ t: String) {
        let p = shared ?? TextPanel(); shared = p
        p.tv.string = t.isEmpty ? "沒有辨識到文字。請框選大一點的範圍再試一次。" : t
        NSApp.activate(ignoringOtherApps: true); p.w.makeKeyAndOrderFront(nil)
    }
    override init() {
        super.init()
        w.title = "辨識結果"; w.level = .floating; w.isReleasedWhenClosed = false
        let s = NSScrollView(); s.hasVerticalScroller = true; s.documentView = tv
        tv.font = .systemFont(ofSize: 14); tv.autoresizingMask = .width; tv.isVerticallyResizable = true
        tv.maxSize = CGSize(width: 1e6, height: 1e6); tv.textContainerInset = NSSize(width: 8, height: 8)
        let b = NSButton(title: "複製文字", target: self, action: #selector(copyText)); b.bezelStyle = .rounded
        let v = NSView()
        for x in [s, b] as [NSView] { x.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(x) }
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: v.topAnchor), s.leadingAnchor.constraint(equalTo: v.leadingAnchor), s.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            b.topAnchor.constraint(equalTo: s.bottomAnchor, constant: 8), b.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12), b.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -10),
        ])
        w.contentView = v; w.setContentSize(CGSize(width: 420, height: 320)); w.center()
    }
    @objc private func copyText() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tv.string, forType: .string) }
}
